import Foundation

public struct DictSourceEntry: Identifiable {
    public let id: String
    public let title: String
    public let fileURL: URL
    public let reader: MdxReader
    public let mddReaders: [MdxReader]
}

public struct DictArticleSection: Identifiable {
    public let id: String
    public let dictId: String
    public let dictTitle: String
    public let headword: String
    public let html: String
}

/// 离线词典管理器：扫描应用 Documents/dict/ 下的 .mdx 与同目录同名分卷 .mdd 文件。
public final class DictController {
    public let dictDir: URL
    public private(set) var sources: [DictSourceEntry] = []

    public init(dictDir: URL) {
        self.dictDir = dictDir
        try? FileManager.default.createDirectory(at: dictDir, withIntermediateDirectories: true)
    }

    public func reloadCatalog() {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dictDir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            sources = []
            return
        }
        var mdxFiles: [URL] = []
        var mddByDir: [URL: [URL]] = [:]
        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "mdx" {
                mdxFiles.append(fileURL)
            } else if ext == "mdd" {
                mddByDir[fileURL.deletingLastPathComponent(), default: []].append(fileURL)
            }
        }
        mdxFiles.sort { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        var loaded: [DictSourceEntry] = []
        for mdxURL in mdxFiles {
            guard let reader = try? MdxReader.open(fileURL: mdxURL, isMdd: false) else { continue }
            let stem = mdxURL.deletingPathExtension().lastPathComponent.lowercased()
            let dir = mdxURL.deletingLastPathComponent()
            let matchingMdd = (mddByDir[dir] ?? [])
                .filter { url in
                    let mStem = url.deletingPathExtension().lastPathComponent.lowercased()
                    return mStem == stem || mStem.hasPrefix(stem + ".")
                }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
                .compactMap { try? MdxReader.open(fileURL: $0, isMdd: true) }

            loaded.append(DictSourceEntry(
                id: mdxURL.lastPathComponent,
                title: reader.title,
                fileURL: mdxURL,
                reader: reader,
                mddReaders: matchingMdd
            ))
        }
        sources = loaded
    }

    public func importDictFile(from sourceURL: URL) throws -> URL {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        let dest = dictDir.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        reloadCatalog()
        return dest
    }

    public func suggest(prefix: String, limit: Int = 24) -> [String] {
        let clean = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        var seen = Set<String>()
        var hits: [String] = []
        for src in sources {
            for word in src.reader.searchPrefix(clean, limit: limit) {
                if seen.insert(word.lowercased()).inserted {
                    hits.append(word)
                    if hits.count >= limit { return hits }
                }
            }
        }
        return hits
    }

    public func lookup(word: String) -> [DictArticleSection] {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        var sections: [DictArticleSection] = []
        for src in sources {
            if let (title, html) = try? src.reader.lookupArticle(clean) {
                sections.append(DictArticleSection(
                    id: "\(src.id)::\(title)",
                    dictId: src.id,
                    dictTitle: src.title,
                    headword: title,
                    html: html
                ))
            }
        }
        return sections
    }

    public func lookupResource(dictId: String, path: String) -> (data: Data, mime: String)? {
        guard let src = sources.first(where: { $0.id == dictId }) else { return nil }
        for mdd in src.mddReaders {
            if let data = mdd.lookupResource(path) {
                return (data, Self.mimeType(for: path))
            }
        }
        // 同时允许读取与 mdx 同目录的外部 CSS / 字体文件
        let localFile = src.fileURL.deletingLastPathComponent().appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/\\")))
        if let data = try? Data(contentsOf: localFile) {
            return (data, Self.mimeType(for: path))
        }
        return nil
    }

    public static func mimeType(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "css": return "text/css"
        case "js": return "application/javascript"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "webp": return "image/webp"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }
}
