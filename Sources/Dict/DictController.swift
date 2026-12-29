import Foundation

public enum DictKind: String, Equatable, Hashable {
    case mdx
    case zim

    public var label: String {
        switch self {
        case .mdx: return "MDX"
        case .zim: return "ZIM"
        }
    }
}

public enum DictSearchMode: String, CaseIterable, Equatable, Hashable {
    case title
    case fulltext

    public var label: String {
        switch self {
        case .title: return "词头"
        case .fulltext: return "全文"
        }
    }
}

public enum DictScope: Equatable, Hashable {
    case all
    case mdx
    case zim
    case book(String)

    public var persistedScopeKey: String {
        switch self {
        case .all: return "all"
        case .mdx: return "mdx"
        case .zim: return "zim"
        case .book: return "all"
        }
    }

    public var selectedBookId: String? {
        if case .book(let id) = self { return id }
        return nil
    }

    public static func from(scopeKey: String, bookId: String?, availableIds: Set<String>) -> DictScope {
        if let bookId, !bookId.isEmpty, availableIds.contains(bookId) {
            return .book(bookId)
        }
        switch scopeKey {
        case "mdx": return .mdx
        case "zim": return .zim
        default: return .all
        }
    }
}

public struct DictFailedFile: Identifiable, Hashable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let filename: String
    public let reason: String

    public init(fileURL: URL, filename: String, reason: String) {
        self.fileURL = fileURL
        self.filename = filename
        self.reason = reason
    }
}

public struct DictSourceEntry: Identifiable {
    public let id: String
    public let title: String
    public let fileURL: URL
    public let kind: DictKind
    public let reader: MdxReader?
    public let mddReaders: [MdxReader]
    public let zimReader: ZimReader?
    public let entryCount: Int
    public let series: String
    public let versionDate: String
    public let isLatest: Bool
    public let language: String

    public init(
        id: String,
        title: String,
        fileURL: URL,
        kind: DictKind = .mdx,
        reader: MdxReader? = nil,
        mddReaders: [MdxReader] = [],
        zimReader: ZimReader? = nil,
        entryCount: Int? = nil,
        series: String = "",
        versionDate: String = "",
        isLatest: Bool = true,
        language: String = ""
    ) {
        self.id = id
        self.title = title
        self.fileURL = fileURL
        self.kind = kind
        self.reader = reader
        self.mddReaders = mddReaders
        self.zimReader = zimReader
        self.entryCount = entryCount ?? Int(reader?.numEntries ?? Int64(zimReader?.entryCount ?? 0))
        self.series = series
        self.versionDate = versionDate
        self.isLatest = isLatest
        self.language = language
    }

    public var isLegacy: Bool { !isLatest }
}

public struct DictEntryRef: Identifiable, Hashable {
    public var id: String { "\(dictId)::\(entryKey)" }
    public let dictId: String
    public let dictTitle: String
    public let kind: DictKind
    public let headword: String
    public let entryKey: String // MDX 为词头，ZIM 为 "<ns>/<url>"
    public let isLatest: Bool
    public let versionDate: String

    public init(
        dictId: String,
        dictTitle: String,
        kind: DictKind,
        headword: String,
        entryKey: String,
        isLatest: Bool = true,
        versionDate: String = ""
    ) {
        self.dictId = dictId
        self.dictTitle = dictTitle
        self.kind = kind
        self.headword = headword
        self.entryKey = entryKey
        self.isLatest = isLatest
        self.versionDate = versionDate
    }
}

public struct DictWordGroup: Identifiable, Hashable {
    public var id: String { headword.lowercased() }
    public let headword: String
    public let entries: [DictEntryRef]
    public let score: Int

    public init(headword: String, entries: [DictEntryRef], score: Int = 0) {
        self.headword = headword
        self.entries = entries
        self.score = score
    }
}

public struct DictArticleSection: Identifiable {
    public let id: String
    public let dictId: String
    public let dictTitle: String
    public let headword: String
    public let html: String
    public let kind: DictKind
    public let basePath: String

    public init(
        id: String,
        dictId: String,
        dictTitle: String,
        headword: String,
        html: String,
        kind: DictKind = .mdx,
        basePath: String = ""
    ) {
        self.id = id
        self.dictId = dictId
        self.dictTitle = dictTitle
        self.headword = headword
        self.html = html
        self.kind = kind
        self.basePath = basePath
    }
}

/// 离线词典管理器：扫描应用 Documents/dict/ 下的 .mdx/.mdd 与 .zim 文件，
/// 支持同系列版本识别、跨词典同词头合并、词头/全文检索、资源读取与文件管理。
public final class DictController {
    public let dictDir: URL
    public private(set) var sources: [DictSourceEntry] = []
    public private(set) var failedFiles: [DictFailedFile] = []

    public init(dictDir: URL) {
        self.dictDir = dictDir
        try? FileManager.default.createDirectory(at: dictDir, withIntermediateDirectories: true)
    }

    public func reloadCatalog() {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dictDir, includingPropertiesForKeys: [.isRegularFileKey]) else {
            sources = []
            failedFiles = []
            return
        }

        var mdxFiles: [URL] = []
        var mddByDir: [URL: [URL]] = [:]
        var zimFiles: [URL] = []

        for case let fileURL as URL in enumerator {
            let ext = fileURL.pathExtension.lowercased()
            if ext == "mdx" {
                mdxFiles.append(fileURL)
            } else if ext == "mdd" {
                mddByDir[fileURL.deletingLastPathComponent(), default: []].append(fileURL)
            } else if ext == "zim" {
                zimFiles.append(fileURL)
            }
        }
        mdxFiles.sort { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
        zimFiles.sort { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        var loaded: [DictSourceEntry] = []
        var failures: [DictFailedFile] = []

        for mdxURL in mdxFiles {
            do {
                let reader = try MdxReader.open(fileURL: mdxURL, isMdd: false)
                let stem = mdxURL.deletingPathExtension().lastPathComponent.lowercased()
                let dir = mdxURL.deletingLastPathComponent()
                let matchingMdd = (mddByDir[dir] ?? [])
                    .filter { url in
                        let mStem = url.deletingPathExtension().lastPathComponent.lowercased()
                        return mStem == stem || mStem.hasPrefix(stem + ".")
                    }
                    .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
                    .compactMap { try? MdxReader.open(fileURL: $0, isMdd: true) }

                let (series, date) = ZimReader.parseSeriesAndDate(filename: mdxURL.lastPathComponent)
                loaded.append(DictSourceEntry(
                    id: mdxURL.lastPathComponent,
                    title: reader.title,
                    fileURL: mdxURL,
                    kind: .mdx,
                    reader: reader,
                    mddReaders: matchingMdd,
                    zimReader: nil,
                    entryCount: Int(reader.numEntries),
                    series: series,
                    versionDate: date,
                    isLatest: true
                ))
            } catch {
                failures.append(DictFailedFile(
                    fileURL: mdxURL,
                    filename: mdxURL.lastPathComponent,
                    reason: error.localizedDescription
                ))
            }
        }

        // 先读取全部 ZIM，再按同系列日期版本标记 isLatest
        struct RawZim {
            let url: URL
            let reader: ZimReader
            let meta: ZimMetadata
            let series: String
            let date: String
        }
        var rawZims: [RawZim] = []
        var latestDateBySeries: [String: String] = [:]

        for zimURL in zimFiles {
            do {
                let reader = try ZimReader.open(fileURL: zimURL)
                let meta = reader.readMetadata()
                let (series, date) = ZimReader.parseSeriesAndDate(
                    filename: zimURL.lastPathComponent,
                    metaSeries: meta.series,
                    metaDate: meta.date
                )
                if !series.isEmpty && !date.isEmpty {
                    let prev = latestDateBySeries[series] ?? ""
                    if date > prev {
                        latestDateBySeries[series] = date
                    }
                }
                rawZims.append(RawZim(url: zimURL, reader: reader, meta: meta, series: series, date: date))
            } catch {
                failures.append(DictFailedFile(
                    fileURL: zimURL,
                    filename: zimURL.lastPathComponent,
                    reason: error.localizedDescription
                ))
            }
        }

        for item in rawZims {
            let latestDate = latestDateBySeries[item.series]
            let isLatest: Bool
            if let latestDate, !latestDate.isEmpty, !item.date.isEmpty {
                isLatest = (item.date >= latestDate)
            } else {
                isLatest = true
            }
            loaded.append(DictSourceEntry(
                id: item.url.lastPathComponent,
                title: item.meta.title,
                fileURL: item.url,
                kind: .zim,
                reader: nil,
                mddReaders: [],
                zimReader: item.reader,
                entryCount: item.reader.entryCount,
                series: item.series,
                versionDate: item.date,
                isLatest: isLatest,
                language: item.meta.language
            ))
        }

        // 排序：最新版本优先，再按 MDX -> ZIM -> 标题
        loaded.sort { lhs, rhs in
            if lhs.isLatest != rhs.isLatest { return lhs.isLatest && !rhs.isLatest }
            if lhs.kind != rhs.kind { return lhs.kind == .mdx }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        sources = loaded
        failedFiles = failures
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

    public func deleteSource(dictId: String) throws {
        guard let src = sources.first(where: { $0.id == dictId }) else { return }
        let fm = FileManager.default
        if fm.fileExists(atPath: src.fileURL.path) {
            try fm.removeItem(at: src.fileURL)
        }
        for mdd in src.mddReaders {
            if fm.fileExists(atPath: mdd.fileURL.path) {
                try? fm.removeItem(at: mdd.fileURL)
            }
        }
        reloadCatalog()
    }

    public func deleteFailedFile(_ failed: DictFailedFile) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: failed.fileURL.path) {
            try fm.removeItem(at: failed.fileURL)
        }
        reloadCatalog()
    }

    public func filteredSources(for scope: DictScope) -> [DictSourceEntry] {
        switch scope {
        case .all:
            return sources
        case .mdx:
            return sources.filter { $0.kind == .mdx }
        case .zim:
            return sources.filter { $0.kind == .zim }
        case .book(let id):
            return sources.filter { $0.id == id }
        }
    }

    /// 兼容旧版前缀联想接口。
    public func suggest(prefix: String, limit: Int = 24) -> [String] {
        searchGrouped(query: prefix, scope: .all, mode: .title, limit: limit).map(\.headword)
    }

    /// 跨词典同词头合并检索（支持大小写变体、词典范围、词头/全文双模式）。
    public func searchGrouped(
        query: String,
        scope: DictScope = .all,
        mode: DictSearchMode = .title,
        limit: Int = 40
    ) -> [DictWordGroup] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let activeSources = filteredSources(for: scope)
        guard !activeSources.isEmpty else { return [] }

        let variants = ZimReader.caseVariants(for: clean)
        let cleanLower = clean.lowercased()

        // key = headword.lowercased()
        var groupDisplay: [String: String] = [:]
        var groupEntries: [String: [DictEntryRef]] = [:]
        var groupBestScore: [String: Int] = [:]
        var seenPerGroup: [String: Set<String>] = [:]

        func appendEntry(headword: String, ref: DictEntryRef, score: Int) {
            let norm = headword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !norm.isEmpty else { return }
            let key = norm.lowercased()
            if groupDisplay[key] == nil {
                groupDisplay[key] = norm
            }
            var seen = seenPerGroup[key] ?? Set<String>()
            if seen.insert(ref.id).inserted {
                seenPerGroup[key] = seen
                groupEntries[key, default: []].append(ref)
            }
            let prevScore = groupBestScore[key] ?? Int.min
            if score > prevScore {
                groupBestScore[key] = score
            }
        }

        for src in activeSources {
            switch src.kind {
            case .mdx:
                guard let mdx = src.reader else { continue }
                var candidateWords: [String] = []
                var seenWords = Set<String>()
                for v in variants {
                    let hits = mdx.searchPrefix(v, limit: max(limit, 24))
                    for w in hits {
                        if seenWords.insert(w.lowercased()).inserted {
                            candidateWords.append(w)
                        }
                    }
                    if candidateWords.count >= limit { break }
                }
                for w in candidateWords {
                    let wl = w.lowercased()
                    let score: Int
                    if wl == cleanLower {
                        score = 1000
                    } else if wl.hasPrefix(cleanLower) {
                        score = 500 - min(wl.count - cleanLower.count, 100)
                    } else {
                        score = 100
                    }
                    let ref = DictEntryRef(
                        dictId: src.id,
                        dictTitle: src.title,
                        kind: .mdx,
                        headword: w,
                        entryKey: w,
                        isLatest: src.isLatest,
                        versionDate: src.versionDate
                    )
                    appendEntry(headword: w, ref: ref, score: score)
                }

            case .zim:
                guard let zim = src.zimReader else { continue }
                let hits: [ZimHit]
                if mode == .fulltext {
                    hits = zim.searchFullText(query: clean, limit: limit)
                } else {
                    hits = zim.searchTitle(variants: variants, limit: limit)
                }
                for h in hits {
                    let hl = h.title.lowercased()
                    let score: Int
                    if hl == cleanLower {
                        score = 950 + (src.isLatest ? 30 : 0)
                    } else if hl.hasPrefix(cleanLower) {
                        score = 450 + (src.isLatest ? 30 : 0) - min(hl.count - cleanLower.count, 100)
                    } else {
                        score = h.score + (src.isLatest ? 20 : 0)
                    }
                    let ref = DictEntryRef(
                        dictId: src.id,
                        dictTitle: src.title,
                        kind: .zim,
                        headword: h.title,
                        entryKey: h.urlKey,
                        isLatest: src.isLatest,
                        versionDate: src.versionDate
                    )
                    appendEntry(headword: h.title, ref: ref, score: score)
                }
            }
        }

        let groups = groupEntries.keys.map { key -> DictWordGroup in
            let entries = (groupEntries[key] ?? []).sorted { lhs, rhs in
                if lhs.isLatest != rhs.isLatest { return lhs.isLatest && !rhs.isLatest }
                if lhs.kind != rhs.kind { return lhs.kind == .mdx }
                return lhs.dictTitle.localizedCaseInsensitiveCompare(rhs.dictTitle) == .orderedAscending
            }
            return DictWordGroup(
                headword: groupDisplay[key] ?? key,
                entries: entries,
                score: groupBestScore[key] ?? 0
            )
        }

        return Array(
            groups.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.headword.localizedCaseInsensitiveCompare(rhs.headword) == .orderedAscending
            }
            .prefix(limit)
        )
    }

    /// 加载单条引用（MDX 或 ZIM）的正文。
    public func loadArticle(entry: DictEntryRef) -> Result<DictArticleSection, Error> {
        guard let src = sources.first(where: { $0.id == entry.dictId }) else {
            return .failure(ZimError.notFound("未找到对应词典：\(entry.dictTitle)"))
        }
        switch src.kind {
        case .mdx:
            guard let mdx = src.reader else {
                return .failure(MdxError.notFound("MDX 读取器不可用"))
            }
            do {
                let (title, html) = try mdx.lookupArticle(entry.entryKey)
                return .success(DictArticleSection(
                    id: "\(src.id)::\(title)",
                    dictId: src.id,
                    dictTitle: src.title,
                    headword: title,
                    html: html,
                    kind: .mdx,
                    basePath: ""
                ))
            } catch {
                return .failure(error)
            }

        case .zim:
            guard let zim = src.zimReader else {
                return .failure(ZimError.notFound("ZIM 读取器不可用"))
            }
            do {
                let content = try zim.readContent(rawPath: entry.entryKey)
                let html: String
                if content.mimeType.lowercased().hasPrefix("text/plain") {
                    let text = String(data: content.data, encoding: .utf8) ?? ""
                    let escaped = text
                        .replacingOccurrences(of: "&", with: "&amp;")
                        .replacingOccurrences(of: "<", with: "&lt;")
                        .replacingOccurrences(of: ">", with: "&gt;")
                    html = "<pre style=\"white-space:pre-wrap;\">\(escaped)</pre>"
                } else {
                    html = String(data: content.data, encoding: .utf8) ?? ""
                }
                return .success(DictArticleSection(
                    id: "\(src.id)::\(content.urlKey)",
                    dictId: src.id,
                    dictTitle: src.title,
                    headword: entry.headword,
                    html: html,
                    kind: .zim,
                    basePath: content.urlKey
                ))
            } catch {
                return .failure(error)
            }
        }
    }

    /// ZIM 内部相对链接跳转。
    public func lookupZimEntry(dictId: String, rawPath: String, basePath: String) -> Result<DictArticleSection, Error> {
        guard let src = sources.first(where: { $0.id == dictId }), let zim = src.zimReader else {
            return .failure(ZimError.notFound("未找到对应 ZIM 词典"))
        }
        let resolved = ZimReader.resolveHref(basePath: basePath, href: rawPath)
        let fallbackTitle = (resolved as NSString).lastPathComponent
        let ref = DictEntryRef(
            dictId: src.id,
            dictTitle: src.title,
            kind: .zim,
            headword: fallbackTitle.removingPercentEncoding ?? fallbackTitle,
            entryKey: resolved,
            isLatest: src.isLatest,
            versionDate: src.versionDate
        )
        return loadArticle(entry: ref)
    }

    /// 兼容旧版多词典精确查词接口（支持大小写变体，自动覆盖 MDX 与 ZIM）。
    public func lookup(word: String, scope: DictScope = .all) -> [DictArticleSection] {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let variants = ZimReader.caseVariants(for: clean)
        var sections: [DictArticleSection] = []

        for src in filteredSources(for: scope) {
            switch src.kind {
            case .mdx:
                guard let mdx = src.reader else { continue }
                for v in variants {
                    if let (title, html) = try? mdx.lookupArticle(v) {
                        sections.append(DictArticleSection(
                            id: "\(src.id)::\(title)",
                            dictId: src.id,
                            dictTitle: src.title,
                            headword: title,
                            html: html,
                            kind: .mdx,
                            basePath: ""
                        ))
                        break
                    }
                }
            case .zim:
                guard let zim = src.zimReader else { continue }
                if let hit = zim.lookupExact(clean),
                   case .success(let section) = loadArticle(entry: DictEntryRef(
                       dictId: src.id,
                       dictTitle: src.title,
                       kind: .zim,
                       headword: hit.title,
                       entryKey: hit.urlKey,
                       isLatest: src.isLatest,
                       versionDate: src.versionDate
                   )) {
                    sections.append(section)
                }
            }
        }
        return sections
    }

    /// 读取词典配套资源（MDD / 同目录外部文件 / ZIM 内部资源）。
    public func lookupResource(dictId: String, path: String, basePath: String = "") -> (data: Data, mime: String)? {
        guard let src = sources.first(where: { $0.id == dictId }) else { return nil }
        switch src.kind {
        case .mdx:
            for mdd in src.mddReaders {
                if let data = mdd.lookupResource(path) {
                    return (data, Self.mimeType(for: path))
                }
            }
            let localFile = src.fileURL.deletingLastPathComponent()
                .appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/\\")))
            if let data = try? Data(contentsOf: localFile) {
                return (data, Self.mimeType(for: path))
            }
            return nil

        case .zim:
            guard let zim = src.zimReader else { return nil }
            let candidates: [String]
            if basePath.isEmpty {
                candidates = [path]
            } else {
                let resolved = ZimReader.resolveHref(basePath: basePath, href: path)
                candidates = resolved == path ? [path] : [resolved, path]
            }
            for cand in candidates {
                if let content = try? zim.readContent(rawPath: cand) {
                    let mime = content.mimeType.isEmpty ? Self.mimeType(for: cand) : content.mimeType
                    return (content.data, mime)
                }
            }
            return nil
        }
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
        case "ogg", "oga": return "audio/ogg"
        case "m4a", "aac": return "audio/mp4"
        case "spx": return "audio/ogg"
        case "webm": return "audio/webm"
        default: return "application/octet-stream"
        }
    }
}
