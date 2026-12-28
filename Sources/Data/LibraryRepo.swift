import CryptoKit
import Foundation
import UIKit

public final class LibraryRepo {
    public let db: MudDatabase
    public let samplesDir: URL

    public init(db: MudDatabase, samplesDir: URL) {
        self.db = db
        self.samplesDir = samplesDir
        try? FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)
    }

    public func ensureSampleDocument() {
        let existing = (try? FileManager.default.contentsOfDirectory(
            at: samplesDir,
            includingPropertiesForKeys: nil
        ))?.filter { $0.pathExtension.lowercased() == "pdf" } ?? []
        if !existing.isEmpty { return }
        guard let bundled = Bundle.main.url(forResource: "sample", withExtension: "pdf") else { return }
        let dest = samplesDir.appendingPathComponent("sample.pdf")
        if !FileManager.default.fileExists(atPath: dest.path) {
            try? FileManager.default.copyItem(at: bundled, to: dest)
        }
        _ = registerFile(dest)
    }

    public func listDocuments() -> [LibraryDoc] {
        let fm = FileManager.default
        let pdfFiles = ((try? fm.contentsOfDirectory(
            at: samplesDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        )) ?? [])
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        var sourceMap: [String: (sha: String, size: Int64, mtime: Int64)] = [:]
        if let rows = try? db.conn.query("SELECT src, sha256, size, mtime_ms FROM doc_sources") {
            for r in rows {
                sourceMap[r.string(0)] = (r.string(1), r.int64(2), r.int64(3))
            }
        }

        var importMap: [String: Int64] = [:]
        if let rows = try? db.conn.query("SELECT src, imported_at FROM library_imports") {
            for r in rows {
                importMap[r.string(0)] = r.int64(1)
            }
        }

        var sessionMap: [String: (page: Int, updated: Int64)] = [:]
        if let rows = try? db.conn.query("SELECT sha256, data, updated_at FROM session") {
            for r in rows {
                let sha = r.string(0)
                let dict = MudJSON.parseDict(r.string(1))
                let page = (dict?["page"] as? NSNumber)?.intValue ?? 0
                sessionMap[sha] = (max(0, page), r.int64(2))
            }
        }

        var pageCountMap: [String: Int] = [:]
        if let rows = try? db.conn.query("SELECT sha256, data FROM page_sizes") {
            for r in rows {
                let sha = r.string(0)
                let count = MudJSON.parseArray(r.string(1))?.count ?? 0
                pageCountMap[sha] = count
            }
        }

        var tagsMap: [String: [String]] = [:]
        if let rows = try? db.conn.query("SELECT sha256, tag FROM doc_tags ORDER BY tag COLLATE NOCASE") {
            for r in rows {
                tagsMap[r.string(0), default: []].append(r.string(1))
            }
        }

        var result: [LibraryDoc] = []
        result.reserveCapacity(pdfFiles.count)
        for file in pdfFiles {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            let src = "/samples/\(file.lastPathComponent)"
            let sha: String
            if let cached = sourceMap[src], cached.size == size, cached.mtime == mtime {
                sha = cached.sha
            } else {
                sha = registerFile(file)
            }
            let importedAt = importMap[src] ?? mtime
            let sess = sessionMap[sha]
            result.append(
                LibraryDoc(
                    src: src,
                    sha256: sha,
                    title: file.deletingPathExtension().lastPathComponent,
                    fileURL: file,
                    size: size,
                    mtimeMs: mtime,
                    importedAt: importedAt,
                    lastOpenedAt: sess?.updated ?? 0,
                    lastPage: sess?.page ?? 0,
                    pageCount: pageCountMap[sha] ?? 0,
                    tags: tagsMap[sha] ?? []
                )
            )
        }
        return result
    }

    @discardableResult
    public func registerFile(_ fileURL: URL) -> String {
        let sha = Self.computeSHA256(fileURL)
        let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let src = "/samples/\(fileURL.lastPathComponent)"
        let now = Int64(Date().timeIntervalSince1970 * 1000)

        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO doc_sources(src, sha256, size, mtime_ms, updated_at) VALUES(?, ?, ?, ?, ?)",
            params: [.text(src), .text(sha), .int(size), .int(mtime), .int(now)]
        )
        _ = try? db.conn.execute(
            "INSERT OR IGNORE INTO library_imports(src, imported_at) VALUES(?, ?)",
            params: [.text(src), .int(now)]
        )
        return sha
    }

    public func importPDF(from sourceURL: URL) throws -> LibraryDoc {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let safeName = Self.sanitizePDFFileName(sourceURL.lastPathComponent)
        let dest = Self.uniqueURL(in: samplesDir, fileName: safeName)
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        let sha = registerFile(dest)
        let values = try? dest.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? 0)
        let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return LibraryDoc(
            src: "/samples/\(dest.lastPathComponent)",
            sha256: sha,
            title: dest.deletingPathExtension().lastPathComponent,
            fileURL: dest,
            size: size,
            mtimeMs: mtime,
            importedAt: now,
            lastOpenedAt: 0,
            lastPage: 0,
            pageCount: 0,
            tags: []
        )
    }

    /// 仅移除书库文件与路径登记，保留内容级笔记、批注、标签和历史数据。
    public func deleteDocument(_ doc: LibraryDoc) {
        try? FileManager.default.removeItem(at: doc.fileURL)
        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM doc_sources WHERE src = ?", params: [.text(doc.src)])
            try db.conn.execute("DELETE FROM library_imports WHERE src = ?", params: [.text(doc.src)])
        }
    }

    public func renameDocument(_ doc: LibraryDoc, newTitle: String) -> LibraryDoc? {
        let safeName = Self.sanitizePDFFileName(newTitle)
        if safeName == doc.fileURL.lastPathComponent { return doc }
        let target = Self.uniqueURL(in: samplesDir, fileName: safeName)
        do {
            try FileManager.default.moveItem(at: doc.fileURL, to: target)
        } catch {
            return nil
        }
        let newSrc = "/samples/\(target.lastPathComponent)"
        let values = try? target.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values?.fileSize ?? Int(doc.size))
        let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
        let now = Int64(Date().timeIntervalSince1970 * 1000)

        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM doc_sources WHERE src = ?", params: [.text(doc.src)])
            try db.conn.execute(
                "INSERT OR REPLACE INTO doc_sources(src, sha256, size, mtime_ms, updated_at) VALUES(?, ?, ?, ?, ?)",
                params: [.text(newSrc), .text(doc.sha256), .int(size), .int(mtime), .int(now)]
            )
            try db.conn.execute(
                "INSERT OR REPLACE INTO library_imports(src, imported_at) VALUES(?, ?)",
                params: [.text(newSrc), .int(doc.importedAt)]
            )
            try db.conn.execute("DELETE FROM library_imports WHERE src = ?", params: [.text(doc.src)])
        }
        var updated = doc
        updated.src = newSrc
        updated.title = target.deletingPathExtension().lastPathComponent
        updated.fileURL = target
        return updated
    }

    public func allocateExportedPDFURL(baseTitle: String, suffix: String = "译文") -> URL {
        let safe = Self.sanitizePDFFileName("\(baseTitle)-\(suffix).pdf")
        return Self.uniqueURL(in: samplesDir, fileName: safe)
    }

    public func loadThumbnail(sha256: String) -> UIImage? {
        guard let rows = try? db.conn.query(
            "SELECT data FROM doc_thumbs WHERE sha256 = ?",
            params: [.text(sha256)]
        ), let data = rows.first?.data(0) else { return nil }
        return UIImage(data: data)
    }

    public func saveThumbnail(sha256: String, image: UIImage) {
        guard let png = image.pngData() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO doc_thumbs(sha256, data, width, height, created_at) VALUES(?, ?, ?, ?, ?)",
            params: [
                .text(sha256),
                .blob(png),
                .int(Int64(image.size.width * image.scale)),
                .int(Int64(image.size.height * image.scale)),
                .int(now),
            ]
        )
    }

    public func getAllTags() -> [String] {
        guard let rows = try? db.conn.query("SELECT DISTINCT tag FROM doc_tags ORDER BY tag COLLATE NOCASE") else {
            return []
        }
        return rows.map { $0.string(0) }
    }

    public func setDocTags(sha256: String, tags: [String]) {
        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM doc_tags WHERE sha256 = ?", params: [.text(sha256)])
            for raw in tags {
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    try db.conn.execute(
                        "INSERT OR IGNORE INTO doc_tags(sha256, tag) VALUES(?, ?)",
                        params: [.text(sha256), .text(clean)]
                    )
                }
            }
        }
    }

    public func addTag(_ tag: String, to shaList: [String]) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !shaList.isEmpty else { return }
        _ = try? db.conn.transaction {
            for sha in shaList {
                try db.conn.execute(
                    "INSERT OR IGNORE INTO doc_tags(sha256, tag) VALUES(?, ?)",
                    params: [.text(sha), .text(clean)]
                )
            }
        }
    }

    public func removeTag(_ tag: String, from shaList: [String]) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !shaList.isEmpty else { return }
        _ = try? db.conn.transaction {
            for sha in shaList {
                try db.conn.execute(
                    "DELETE FROM doc_tags WHERE sha256 = ? AND tag = ?",
                    params: [.text(sha), .text(clean)]
                )
            }
        }
    }

    public func exportDatabaseCopy() throws -> URL {
        db.checkpointTruncate()
        let tempDir = FileManager.default.temporaryDirectory
        let exportURL = tempDir.appendingPathComponent("data.db")
        try? FileManager.default.removeItem(at: exportURL)
        try FileManager.default.copyItem(at: db.dbURL, to: exportURL)
        return exportURL
    }

    public func importDatabase(from sourceURL: URL) throws -> Int64 {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let tempURL = db.dbURL.deletingLastPathComponent().appendingPathComponent("import-check.db")
        try? FileManager.default.removeItem(at: tempURL)
        try FileManager.default.copyItem(at: sourceURL, to: tempURL)

        let handle = try FileHandle(forReadingFrom: tempURL)
        let header = handle.readData(ofLength: 16)
        try? handle.close()
        let magic = String(data: header, encoding: .ascii) ?? ""
        guard magic.hasPrefix("SQLite format 3") else {
            try? FileManager.default.removeItem(at: tempURL)
            throw NSError(
                domain: "org.mud.ipad",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "所选文件不是有效的 SQLite data.db 数据库"]
            )
        }

        let size = Int64((try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
        db.close()
        let fm = FileManager.default
        try? fm.removeItem(atPath: db.dbURL.path + "-wal")
        try? fm.removeItem(atPath: db.dbURL.path + "-shm")
        try? fm.removeItem(at: db.dbURL)
        try fm.moveItem(at: tempURL, to: db.dbURL)
        try db.reopenAndEnsureSchema()
        return size
    }

    public static func computeSHA256(_ url: URL) -> String {
        guard let stream = InputStream(url: url) else { return "" }
        stream.open()
        defer { stream.close() }
        var hasher = SHA256()
        let bufferSize = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read > 0 {
                hasher.update(data: Data(bytesNoCopy: buffer, count: read, deallocator: .none))
            } else {
                break
            }
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sanitizePDFFileName(_ raw: String) -> String {
        let base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        let cleaned = base.isEmpty ? "document.pdf" : base
        return cleaned.lowercased().hasSuffix(".pdf") ? cleaned : "\(cleaned).pdf"
    }

    public static func uniqueURL(in directory: URL, fileName: String) -> URL {
        let candidate = directory.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            let next = directory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: next.path) {
                return next
            }
            index += 1
        }
    }
}
