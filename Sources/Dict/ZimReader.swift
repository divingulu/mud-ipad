import Compression
import Foundation
import zlib

public struct ZimMetadata: Equatable, Hashable {
    public let title: String
    public let series: String
    public let date: String
    public let language: String
    public let summary: String

    public init(
        title: String,
        series: String = "",
        date: String = "",
        language: String = "",
        summary: String = ""
    ) {
        self.title = title
        self.series = series
        self.date = date
        self.language = language
        self.summary = summary
    }
}

public struct ZimHit: Identifiable, Hashable {
    public var id: String { urlKey }
    public let title: String
    public let urlKey: String // "<namespace>/<url>" 如 "C/index.html" 或 "A/Bash"
    public let score: Int

    public init(title: String, urlKey: String, score: Int = 0) {
        self.title = title
        self.urlKey = urlKey
        self.score = score
    }
}

public struct ZimContent: Equatable {
    public let urlKey: String
    public let mimeType: String
    public let data: Data

    public init(urlKey: String, mimeType: String, data: Data) {
        self.urlKey = urlKey
        self.mimeType = mimeType
        self.data = data
    }
}

public enum ZimError: LocalizedError, Equatable {
    case invalidFile(String)
    case notFound(String)
    case redirectLoop
    case unsupportedCompression(String)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFile(let msg): return msg
        case .notFound(let msg): return msg
        case .redirectLoop: return "ZIM 重定向层级过深或索引越界"
        case .unsupportedCompression(let msg): return msg
        case .decodeFailed(let msg): return msg
        }
    }
}

/// 纯 Swift openZIM (v5/v6) 离线档案读取器：
/// - 解析 80 字节标准 ZIM 文件头（magic `0x044D495A`）、MIME 表与 Metadata；
/// - 支持 URL 指针表与 Title 指针表的 O(log N) 二分查找、前缀联想与精确查词；
/// - 兼容 v5 (`A`/`I`/`M`) 与 v6 (`C`/`M`) 命名空间及重定向跟踪；
/// - 原生支持未压缩（type=0/1）、zlib（type=2）与 XZ/LZMA（type=4，通过 Apple `Compression` 框架）Cluster 解压，对 Zstd（type=5）等做优雅降级提示；
/// - 支持中小体量 ZIM 正文离线全文扫描检索。
public final class ZimReader {
    public static let magic: UInt32 = 0x044D495A

    public let fileURL: URL
    public let majorVersion: Int
    public let minorVersion: Int
    public let entryCount: Int
    public let clusterCount: Int
    public let mimeList: [String]

    private let fileSize: UInt64
    private let urlPtrPos: UInt64
    private let titlePtrPos: UInt64
    private let clusterPtrPos: UInt64
    private var cachedMetadata: ZimMetadata?
    private let lock = NSLock()

    private struct DirEntry {
        let mimeIndex: Int
        let namespace: Character
        let isRedirect: Bool
        let redirectIndex: Int
        let clusterNumber: Int
        let blobNumber: Int
        let url: String
        let title: String

        var fullKey: String { "\(namespace)/\(url)" }
        var displayTitle: String { title.isEmpty ? url : title }
    }

    private init(
        fileURL: URL,
        fileSize: UInt64,
        majorVersion: Int,
        minorVersion: Int,
        entryCount: Int,
        clusterCount: Int,
        urlPtrPos: UInt64,
        titlePtrPos: UInt64,
        clusterPtrPos: UInt64,
        mimeList: [String]
    ) {
        self.fileURL = fileURL
        self.fileSize = fileSize
        self.majorVersion = majorVersion
        self.minorVersion = minorVersion
        self.entryCount = entryCount
        self.clusterCount = clusterCount
        self.urlPtrPos = urlPtrPos
        self.titlePtrPos = titlePtrPos
        self.clusterPtrPos = clusterPtrPos
        self.mimeList = mimeList
    }

    public static func open(fileURL: URL) throws -> ZimReader {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard fileSize >= 80 else {
            throw ZimError.invalidFile("ZIM 文件过短（不足 80 字节头）")
        }

        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }

        let hdr = try readExact(fh, at: 0, count: 80)
        let magicVal = readU32LE(hdr, 0)
        guard magicVal == Self.magic else {
            throw ZimError.invalidFile("无效的 ZIM 魔数")
        }

        let major = Int(readU16LE(hdr, 4))
        let minor = Int(readU16LE(hdr, 6))
        let entryCount = Int(readU32LE(hdr, 24))
        let clusterCount = Int(readU32LE(hdr, 28))
        let urlPtrPos = readU64LE(hdr, 32)
        let titlePtrPos = readU64LE(hdr, 40)
        let clusterPtrPos = readU64LE(hdr, 48)
        let mimeListPos = readU64LE(hdr, 56)

        guard urlPtrPos < fileSize, clusterPtrPos <= fileSize, mimeListPos < fileSize else {
            throw ZimError.invalidFile("ZIM 头指针越界")
        }

        var mimes: [String] = []
        var cursor = mimeListPos
        while mimes.count < 4096 && cursor < fileSize {
            let (mime, nextCursor) = try readNullTermUTF8(fh, at: cursor, fileSize: fileSize)
            cursor = nextCursor
            if mime.isEmpty { break }
            mimes.append(mime)
        }

        return ZimReader(
            fileURL: fileURL,
            fileSize: fileSize,
            majorVersion: major,
            minorVersion: minor,
            entryCount: entryCount,
            clusterCount: clusterCount,
            urlPtrPos: urlPtrPos,
            titlePtrPos: titlePtrPos,
            clusterPtrPos: clusterPtrPos,
            mimeList: mimes
        )
    }

    public func readMetadata() -> ZimMetadata {
        lock.lock()
        if let cached = cachedMetadata {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let fallbackTitle = fileURL.deletingPathExtension().lastPathComponent
        var title = ""
        var series = ""
        var date = ""
        var language = ""
        var summary = ""

        if let fh = try? FileHandle(forReadingFrom: fileURL) {
            defer { try? fh.close() }
            func meta(_ name: String) -> String {
                guard let e = try? findByNamespaceAndUrl(fh, ns: "M", url: name),
                      let data = try? readEntryBlob(fh, entry: e, maxBytes: 65536),
                      let str = String(data: data, encoding: .utf8) else {
                    return ""
                }
                return str.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            title = meta("Title")
            series = meta("Name")
            date = meta("Date")
            language = meta("Language")
            summary = meta("Description")
        }

        let resolved = ZimMetadata(
            title: title.isEmpty ? fallbackTitle : title,
            series: series,
            date: date,
            language: language,
            summary: summary
        )
        lock.lock()
        cachedMetadata = resolved
        lock.unlock()
        return resolved
    }

    /// 标题查词与前缀联想（兼容 v5 `'A'` 与 v6 `'C'` 命名空间，多大小写变体二分查找）。
    public func searchTitle(variants: [String], limit: Int = 24) -> [ZimHit] {
        guard entryCount > 0, !variants.isEmpty, limit > 0,
              let fh = try? FileHandle(forReadingFrom: fileURL) else {
            return []
        }
        defer { try? fh.close() }

        var seen = Set<String>()
        var out: [ZimHit] = []
        let contentNs: Character = majorVersion >= 6 ? "C" : "A"

        // 1) URL 指针表按前缀二分
        for v in variants {
            if out.count >= limit { break }
            let cleanV = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanV.isEmpty { continue }
            let vLower = cleanV.lowercased()
            let low = (try? lowerBoundUrl(fh, ns: contentNs, prefix: cleanV)) ?? entryCount
            var idx = low
            var scanned = 0
            while idx < entryCount && scanned < limit * 4 && out.count < limit {
                guard let e = try? readDirEntryByUrlIndex(fh, index: idx) else { break }
                if e.namespace != contentNs { break }
                let matchUrl = e.url.lowercased().hasPrefix(vLower)
                let matchTitle = e.displayTitle.lowercased().hasPrefix(vLower)
                if !matchUrl && !matchTitle {
                    if scanned > 4 { break }
                } else if isDisplayableContent(e), seen.insert(e.fullKey).inserted {
                    let exactBoost = (e.displayTitle.lowercased() == vLower || e.url.lowercased() == vLower) ? 100 : 10
                    out.append(ZimHit(title: e.displayTitle, urlKey: e.fullKey, score: exactBoost))
                }
                idx += 1
                scanned += 1
            }
        }

        // 2) Title 指针表二分查找（适合标题与 URL 不同的中文/维基/DevDocs 条目）
        if out.count < limit && titlePtrPos > 0 && titlePtrPos < fileSize {
            for v in variants.prefix(3) {
                if out.count >= limit { break }
                let cleanV = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleanV.isEmpty { continue }
                let vLower = cleanV.lowercased()
                let low = (try? lowerBoundTitle(fh, prefix: cleanV)) ?? entryCount
                var idx = max(0, low - 1)
                var scanned = 0
                while idx < entryCount && scanned < limit * 5 && out.count < limit {
                    let ptrOff = titlePtrPos + UInt64(idx) * 4
                    guard let urlIdxRaw = try? readU32LEAt(fh, pos: ptrOff) else { break }
                    let urlIdx = Int(urlIdxRaw)
                    if urlIdx >= 0 && urlIdx < entryCount,
                       let e = try? readDirEntryByUrlIndex(fh, index: urlIdx),
                       e.namespace == contentNs,
                       isDisplayableContent(e) {
                        if e.displayTitle.lowercased().hasPrefix(vLower), seen.insert(e.fullKey).inserted {
                            let exactBoost = e.displayTitle.lowercased() == vLower ? 100 : 10
                            out.append(ZimHit(title: e.displayTitle, urlKey: e.fullKey, score: exactBoost))
                        }
                    }
                    idx += 1
                    scanned += 1
                }
            }
        }

        // 3) 中小体量 ZIM（<= 4000 条）补充包含匹配，提升中英文关键词联想命中率
        if out.count < limit && entryCount <= 4000,
           let needle = variants.first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !needle.isEmpty {
            let rangeStart = (try? lowerBoundNamespace(fh, ns: contentNs)) ?? 0
            var idx = rangeStart
            while idx < entryCount && out.count < limit {
                guard let e = try? readDirEntryByUrlIndex(fh, index: idx) else { break }
                if e.namespace != contentNs { break }
                if isDisplayableContent(e),
                   (e.displayTitle.lowercased().contains(needle) || e.url.lowercased().contains(needle)),
                   seen.insert(e.fullKey).inserted {
                    out.append(ZimHit(title: e.displayTitle, urlKey: e.fullKey, score: 5))
                }
                idx += 1
            }
        }

        return out.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// 精确查词：优先匹配内容命名空间 URL，再回退标题搜索结果。
    public func lookupExact(_ word: String) -> ZimHit? {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let fh = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? fh.close() }
        let contentNs: Character = majorVersion >= 6 ? "C" : "A"
        let candidates = Self.caseVariants(for: clean)
        for v in candidates {
            if let e = try? findByNamespaceAndUrl(fh, ns: contentNs, url: v), isDisplayableContent(e) {
                return ZimHit(title: e.displayTitle, urlKey: e.fullKey, score: 100)
            }
        }
        return searchTitle(variants: candidates, limit: 8)
            .first(where: { $0.title.lowercased() == clean.lowercased() })
    }

    /// 正文全文扫描搜索（在 HTML 条目中查找关键词，限制扫描条目数防卡顿）。
    public func searchFullText(query: String, limit: Int = 20) -> [ZimHit] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty, entryCount > 0, limit > 0,
              let fh = try? FileHandle(forReadingFrom: fileURL) else {
            return []
        }
        defer { try? fh.close() }

        let contentNs: Character = majorVersion >= 6 ? "C" : "A"
        let start = (try? lowerBoundNamespace(fh, ns: contentNs)) ?? 0
        var hits: [ZimHit] = []
        var idx = start
        var scannedHtml = 0

        while idx < entryCount && hits.count < limit && scannedHtml < 300 {
            guard let e = try? readDirEntryByUrlIndex(fh, index: idx) else { break }
            if e.namespace != contentNs { break }
            idx += 1
            if e.isRedirect { continue }
            let mime = e.mimeIndex < mimeList.count ? mimeList[e.mimeIndex] : ""
            guard mime.lowercased().hasPrefix("text/html") || mime.lowercased().hasPrefix("text/plain") else {
                continue
            }
            scannedHtml += 1
            guard let data = try? readEntryBlob(fh, entry: e, maxBytes: 512 * 1024),
                  let text = String(data: data, encoding: .utf8) else {
                continue
            }
            if text.lowercased().contains(needle) {
                let score = e.displayTitle.lowercased().contains(needle) ? 100 : 50
                hits.append(ZimHit(title: e.displayTitle, urlKey: e.fullKey, score: score))
            }
        }
        return hits.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// 按完整路径（如 `"C/foo.html"`、`"A/Bar"` 或相对路径 `"foo.html"`）读取条目内容（自动跟踪重定向）。
    public func readContent(rawPath: String, maxBytes: Int = 8 << 20) throws -> ZimContent {
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }

        var cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix("/") {
            cleaned.removeFirst()
        }
        if let hashIdx = cleaned.firstIndex(of: "#") {
            cleaned = String(cleaned[..<hashIdx])
        }
        if let qIdx = cleaned.firstIndex(of: "?") {
            cleaned = String(cleaned[..<qIdx])
        }
        let decoded = cleaned.removingPercentEncoding ?? cleaned

        var found: DirEntry?
        if decoded.count >= 2 {
            let secondIdx = decoded.index(after: decoded.startIndex)
            if decoded[secondIdx] == "/" {
                let ns = decoded[decoded.startIndex]
                let rest = String(decoded[decoded.index(after: secondIdx)...])
                found = try findByNamespaceAndUrl(fh, ns: ns, url: rest)
                if found == nil && decoded != cleaned {
                    let rawRest = String(cleaned[cleaned.index(after: cleaned.index(after: cleaned.startIndex))...])
                    found = try findByNamespaceAndUrl(fh, ns: ns, url: rawRest)
                }
            }
        }

        if found == nil {
            let primaryNs: Character = majorVersion >= 6 ? "C" : "A"
            let tryNamespaces: [Character] = [primaryNs, "I", "-", "C", "A"]
            for ns in tryNamespaces {
                if let e = try findByNamespaceAndUrl(fh, ns: ns, url: decoded) {
                    found = e
                    break
                }
            }
        }

        guard var entry = found else {
            throw ZimError.notFound("这份 ZIM 中没有收录该条目：\(rawPath)")
        }

        var hops = 0
        while entry.isRedirect && hops < 8 {
            guard entry.redirectIndex >= 0 && entry.redirectIndex < entryCount else {
                throw ZimError.redirectLoop
            }
            entry = try readDirEntryByUrlIndex(fh, index: entry.redirectIndex)
            hops += 1
        }
        if entry.isRedirect {
            throw ZimError.redirectLoop
        }

        let mime = (entry.mimeIndex >= 0 && entry.mimeIndex < mimeList.count)
            ? mimeList[entry.mimeIndex]
            : "application/octet-stream"
        let data = try readEntryBlob(fh, entry: entry, maxBytes: maxBytes)
        return ZimContent(urlKey: entry.fullKey, mimeType: mime, data: data)
    }

    // MARK: - Static Utilities (Version & Href)

    /// 构造词头大小写变体（原样、全小写、首字母大写、词首大写、全大写）。
    public static func caseVariants(for query: String) -> [String] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        var seen = Set<String>()
        var out: [String] = []
        func push(_ s: String) {
            if !s.isEmpty && seen.insert(s).inserted {
                out.append(s)
            }
        }
        push(clean)
        let lower = clean.lowercased()
        push(lower)
        if let first = lower.first {
            push(String(first).uppercased() + String(lower.dropFirst()))
        }
        let capitalized = clean.capitalized
        push(capitalized)
        push(clean.uppercased())
        return out
    }

    /// 自动识别同系列日期版本号（如 `wikipedia_zh_all_2025-08.zim` → series `"wikipedia_zh_all"`, date `"2025-08"`）。
    public static func parseSeriesAndDate(
        filename: String,
        metaSeries: String = "",
        metaDate: String = ""
    ) -> (series: String, date: String) {
        let stem = (filename as NSString).deletingPathExtension
        let pattern = #"^(.+?)[_-]((?:19|20)\d{2}[-_]\d{2}(?:[-_]\d{2})?)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: stem, range: NSRange(stem.startIndex..., in: stem)),
           let r1 = Range(match.range(at: 1), in: stem),
           let r2 = Range(match.range(at: 2), in: stem) {
            let fileSeries = String(stem[r1]).trimmingCharacters(in: CharacterSet(charactersIn: "_- "))
            let fileDate = String(stem[r2]).replacingOccurrences(of: "_", with: "-")
            let resolvedSeries = metaSeries.isEmpty ? fileSeries : metaSeries
            let resolvedDate = metaDate.isEmpty ? fileDate : metaDate
            return (resolvedSeries.lowercased(), resolvedDate)
        }
        let resolvedSeries = (metaSeries.isEmpty ? stem : metaSeries).lowercased()
        return (resolvedSeries, metaDate)
    }

    /// 解析 ZIM 内部相对链接（例如 base `"C/wiki/Foo.html"`, href `"../img/a.png"` → `"C/img/a.png"`）。
    public static func resolveHref(basePath: String, href: String) -> String {
        var cleanHref = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hashIdx = cleanHref.firstIndex(of: "#") {
            cleanHref = String(cleanHref[..<hashIdx])
        }
        if let qIdx = cleanHref.firstIndex(of: "?") {
            cleanHref = String(cleanHref[..<qIdx])
        }
        cleanHref = cleanHref.replacingOccurrences(of: "\\", with: "/")
        if cleanHref.isEmpty { return basePath }

        if cleanHref.hasPrefix("/") {
            let stripped = String(cleanHref.dropFirst())
            if stripped.count >= 2 && stripped[stripped.index(after: stripped.startIndex)] == "/" {
                return stripped
            }
            if let ns = basePath.first, basePath.count >= 2, basePath[basePath.index(after: basePath.startIndex)] == "/" {
                return "\(ns)/\(stripped)"
            }
            return stripped
        }

        var segments = basePath.split(separator: "/").map(String.init)
        if !segments.isEmpty {
            segments.removeLast()
        }
        for part in cleanHref.split(separator: "/").map(String.init) {
            if part == "." || part.isEmpty { continue }
            if part == ".." {
                if segments.count > 1 {
                    segments.removeLast()
                }
            } else {
                segments.append(part)
            }
        }
        return segments.joined(separator: "/")
    }

    // MARK: - Directory Binary Search

    private func isDisplayableContent(_ e: DirEntry) -> Bool {
        if e.isRedirect { return true }
        let mime = (e.mimeIndex >= 0 && e.mimeIndex < mimeList.count) ? mimeList[e.mimeIndex].lowercased() : ""
        return mime.hasPrefix("text/html") || mime.hasPrefix("text/plain")
    }

    private func findByNamespaceAndUrl(_ fh: FileHandle, ns: Character, url: String) throws -> DirEntry? {
        var lo = 0
        var hi = entryCount - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let e = try readDirEntryByUrlIndex(fh, index: mid)
            let cmp = Self.compareNsUrl(e.namespace, e.url, ns, url)
            if cmp < 0 {
                lo = mid + 1
            } else if cmp > 0 {
                hi = mid - 1
            } else {
                return e
            }
        }
        return nil
    }

    private func lowerBoundNamespace(_ fh: FileHandle, ns: Character) throws -> Int {
        var lo = 0
        var hi = entryCount
        while lo < hi {
            let mid = (lo + hi) >> 1
            let e = try readDirEntryByUrlIndex(fh, index: mid)
            if Self.charByte(e.namespace) < Self.charByte(ns) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func lowerBoundUrl(_ fh: FileHandle, ns: Character, prefix: String) throws -> Int {
        var lo = 0
        var hi = entryCount
        while lo < hi {
            let mid = (lo + hi) >> 1
            let e = try readDirEntryByUrlIndex(fh, index: mid)
            if Self.compareNsUrl(e.namespace, e.url, ns, prefix) < 0 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func lowerBoundTitle(_ fh: FileHandle, prefix: String) throws -> Int {
        var lo = 0
        var hi = entryCount
        while lo < hi {
            let mid = (lo + hi) >> 1
            let urlIdx = Int(try readU32LEAt(fh, pos: titlePtrPos + UInt64(mid) * 4))
            guard urlIdx >= 0 && urlIdx < entryCount else { return hi }
            let e = try readDirEntryByUrlIndex(fh, index: urlIdx)
            if e.displayTitle.utf8.lexicographicallyPrecedes(prefix.utf8) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func readDirEntryByUrlIndex(_ fh: FileHandle, index: Int) throws -> DirEntry {
        let entryOffset = try readU64LEAt(fh, pos: urlPtrPos + UInt64(index) * 8)
        let header12 = try Self.readExact(fh, at: entryOffset, count: 12)
        let mimeIdx = Int(Self.readU16LE(header12, 0))
        // byte 2: parameterLen, byte 3: namespace, bytes 4..8: revision
        let nsByte = header12[3]
        let ns = Character(UnicodeScalar(nsByte))

        if mimeIdx == 0xFFFF {
            let targetIdx = Int(Self.readU32LE(header12, 8))
            let (url, p1) = try Self.readNullTermUTF8(fh, at: entryOffset + 12, fileSize: fileSize)
            let (title, _) = try Self.readNullTermUTF8(fh, at: p1, fileSize: fileSize)
            return DirEntry(
                mimeIndex: mimeIdx,
                namespace: ns,
                isRedirect: true,
                redirectIndex: targetIdx,
                clusterNumber: 0,
                blobNumber: 0,
                url: url,
                title: title
            )
        } else {
            let clusterNum = Int(Self.readU32LE(header12, 8))
            let blobData = try Self.readExact(fh, at: entryOffset + 12, count: 4)
            let blobNum = Int(Self.readU32LE(blobData, 0))
            let (url, p1) = try Self.readNullTermUTF8(fh, at: entryOffset + 16, fileSize: fileSize)
            let (title, _) = try Self.readNullTermUTF8(fh, at: p1, fileSize: fileSize)
            return DirEntry(
                mimeIndex: mimeIdx,
                namespace: ns,
                isRedirect: false,
                redirectIndex: 0,
                clusterNumber: clusterNum,
                blobNumber: blobNum,
                url: url,
                title: title
            )
        }
    }

    // MARK: - Cluster & Blob Extraction

    private func readEntryBlob(_ fh: FileHandle, entry: DirEntry, maxBytes: Int) throws -> Data {
        guard entry.clusterNumber >= 0 && entry.clusterNumber < clusterCount else {
            throw ZimError.decodeFailed("Cluster 编号越界")
        }
        let clusterOff = try readU64LEAt(fh, pos: clusterPtrPos + UInt64(entry.clusterNumber) * 8)
        let infoData = try Self.readExact(fh, at: clusterOff, count: 1)
        let info = infoData[0]
        let compType = info & 0x0F
        let extended = (info & 0x10) != 0
        let ptrWidth = extended ? 8 : 4

        let nextClusterOff: UInt64
        if entry.clusterNumber + 1 < clusterCount {
            nextClusterOff = try readU64LEAt(fh, pos: clusterPtrPos + UInt64(entry.clusterNumber + 1) * 8)
        } else {
            nextClusterOff = fileSize
        }
        let payloadStart = clusterOff + 1
        let compPayloadSize = nextClusterOff > payloadStart ? nextClusterOff - payloadStart : 0

        // 未压缩 Cluster (0/1)：直接按偏移表读取单个 blob
        if compType == 0 || compType == 1 {
            let blobStartOff = payloadStart + UInt64(entry.blobNumber) * UInt64(ptrWidth)
            let blobEndOff = payloadStart + UInt64(entry.blobNumber + 1) * UInt64(ptrWidth)
            let blobStart: UInt64
            let blobEnd: UInt64
            if extended {
                blobStart = try readU64LEAt(fh, pos: blobStartOff)
                blobEnd = try readU64LEAt(fh, pos: blobEndOff)
            } else {
                blobStart = UInt64(try readU32LEAt(fh, pos: blobStartOff))
                blobEnd = UInt64(try readU32LEAt(fh, pos: blobEndOff))
            }
            guard blobEnd >= blobStart else {
                throw ZimError.decodeFailed("Blob 偏移异常")
            }
            let len = Int(blobEnd - blobStart)
            guard len >= 0 && len <= maxBytes else {
                throw ZimError.decodeFailed("条目过大（超过 \(maxBytes / (1024 * 1024))MB 限制）")
            }
            return try Self.readExact(fh, at: payloadStart + blobStart, count: len)
        }

        // 压缩 Cluster
        guard compPayloadSize <= 64 * 1024 * 1024 else {
            throw ZimError.decodeFailed("压缩 Cluster 超过 64MB 上限")
        }
        let compressed = try Self.readExact(fh, at: payloadStart, count: Int(compPayloadSize))
        let decompressed: Data
        switch compType {
        case 2: // zlib
            decompressed = try Self.decompressZlib(compressed, maxOutputBytes: max(maxBytes * 2, 16 << 20))
        case 4: // LZMA / XZ
            decompressed = try Self.decompressWithAppleCompression(
                compressed,
                algorithm: COMPRESSION_LZMA,
                maxOutputBytes: max(maxBytes * 2, 32 << 20)
            )
        case 5: // Zstd
            throw ZimError.unsupportedCompression("该 ZIM 使用 Zstd 压缩（type=5），iOS 系统原生框架暂不支持 Zstd Cluster 解压，请换用未压缩或 XZ 压缩的 ZIM 文件。")
        default:
            throw ZimError.unsupportedCompression("不支持的 ZIM 压缩类型（type=\(compType)）")
        }

        let neededTableBytes = (entry.blobNumber + 2) * ptrWidth
        guard decompressed.count >= neededTableBytes else {
            throw ZimError.decodeFailed("解压后的 Cluster 偏移表不完整")
        }
        let blobStart: Int
        let blobEnd: Int
        if extended {
            blobStart = Int(Self.readU64LE(decompressed, entry.blobNumber * 8))
            blobEnd = Int(Self.readU64LE(decompressed, (entry.blobNumber + 1) * 8))
        } else {
            blobStart = Int(Self.readU32LE(decompressed, entry.blobNumber * 4))
            blobEnd = Int(Self.readU32LE(decompressed, (entry.blobNumber + 1) * 4))
        }
        guard blobStart >= 0, blobEnd >= blobStart, blobEnd <= decompressed.count else {
            throw ZimError.decodeFailed("解压后的 Blob 边界越界")
        }
        let len = blobEnd - blobStart
        guard len <= maxBytes else {
            throw ZimError.decodeFailed("条目内容过大")
        }
        return Data(decompressed[blobStart..<blobEnd])
    }

    // MARK: - Decompression Helpers

    private static func decompressZlib(_ input: Data, maxOutputBytes: Int) throws -> Data {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        var status = inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else {
            throw ZimError.decodeFailed("zlib 初始化失败（code=\(status)）")
        }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65536
        var outBuf = [UInt8](repeating: 0, count: chunkSize)

        try input.withUnsafeBytes { rawIn in
            guard let inPtr = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer(mutating: inPtr)
            stream.avail_in = uInt(input.count)

            repeat {
                let produced: Int = outBuf.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: outBuf[0..<produced])
                    if output.count > maxOutputBytes {
                        throw ZimError.decodeFailed("zlib 解压超过大小限制")
                    }
                }
            } while status == Z_OK
        }

        guard status == Z_STREAM_END else {
            throw ZimError.decodeFailed("zlib 解压失败（code=\(status)）")
        }
        return output
    }

    private static func decompressWithAppleCompression(
        _ input: Data,
        algorithm: compression_algorithm,
        maxOutputBytes: Int
    ) throws -> Data {
        guard !input.isEmpty else { return Data() }
        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }

        let initStatus = compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, algorithm)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw ZimError.unsupportedCompression("系统 Compression 框架初始化失败")
        }
        defer { compression_stream_destroy(streamPtr) }

        var output = Data()
        let chunkSize = 65536
        var outBuf = [UInt8](repeating: 0, count: chunkSize)

        var finalStatus: compression_status = COMPRESSION_STATUS_OK
        try input.withUnsafeBytes { rawIn in
            guard let inBase = rawIn.bindMemory(to: UInt8.self).baseAddress else { return }
            streamPtr.pointee.src_ptr = inBase
            streamPtr.pointee.src_size = input.count

            while true {
                let produced: Int = outBuf.withUnsafeMutableBytes { rawOut in
                    guard let outBase = rawOut.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    streamPtr.pointee.dst_ptr = outBase
                    streamPtr.pointee.dst_size = chunkSize
                    let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                    finalStatus = compression_stream_process(streamPtr, flags)
                    return chunkSize - streamPtr.pointee.dst_size
                }
                if produced > 0 {
                    output.append(contentsOf: outBuf[0..<produced])
                    if output.count > maxOutputBytes {
                        throw ZimError.decodeFailed("XZ/LZMA 解压超过内存限制")
                    }
                }
                if finalStatus == COMPRESSION_STATUS_END {
                    break
                }
                if finalStatus == COMPRESSION_STATUS_ERROR {
                    throw ZimError.decodeFailed("XZ/LZMA Cluster 解压失败")
                }
                if produced == 0 && streamPtr.pointee.src_size == 0 {
                    break
                }
            }
        }
        return output
    }

    // MARK: - Low-level Binary Readers

    private static func charByte(_ ch: Character) -> UInt8 {
        UInt8(ch.unicodeScalars.first?.value ?? 0)
    }

    private static func compareNsUrl(_ ns1: Character, _ u1: String, _ ns2: Character, _ u2: String) -> Int {
        let b1 = charByte(ns1)
        let b2 = charByte(ns2)
        if b1 != b2 { return b1 < b2 ? -1 : 1 }
        if u1 == u2 { return 0 }
        return u1.utf8.lexicographicallyPrecedes(u2.utf8) ? -1 : 1
    }

    private static func readExact(_ fh: FileHandle, at offset: UInt64, count: Int) throws -> Data {
        if count == 0 { return Data() }
        try fh.seek(toOffset: offset)
        guard let data = try fh.read(upToCount: count), data.count == count else {
            throw ZimError.invalidFile("读取 ZIM 文件越界（offset=\(offset), count=\(count)）")
        }
        return data
    }

    private func readU32LEAt(_ fh: FileHandle, pos: UInt64) throws -> UInt32 {
        let data = try Self.readExact(fh, at: pos, count: 4)
        return Self.readU32LE(data, 0)
    }

    private func readU64LEAt(_ fh: FileHandle, pos: UInt64) throws -> UInt64 {
        let data = try Self.readExact(fh, at: pos, count: 8)
        return Self.readU64LE(data, 0)
    }

    private static func readU16LE(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readU32LE(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readU64LE(_ data: Data, _ offset: Int) -> UInt64 {
        let lo = UInt64(readU32LE(data, offset))
        let hi = UInt64(readU32LE(data, offset + 4))
        return lo | (hi << 32)
    }

    private static func readNullTermUTF8(_ fh: FileHandle, at offset: UInt64, fileSize: UInt64) throws -> (String, UInt64) {
        var bytes: [UInt8] = []
        var cursor = offset
        while cursor < fileSize {
            let chunkLen = Int(min(256, fileSize - cursor))
            try fh.seek(toOffset: cursor)
            guard let chunk = try fh.read(upToCount: chunkLen), !chunk.isEmpty else {
                break
            }
            if let zeroIdx = chunk.firstIndex(of: 0) {
                bytes.append(contentsOf: chunk[..<zeroIdx])
                let consumed = UInt64(zeroIdx + 1)
                return (String(bytes: bytes, encoding: .utf8) ?? "", cursor + consumed)
            }
            bytes.append(contentsOf: chunk)
            cursor += UInt64(chunk.count)
            if bytes.count > 65536 { break }
        }
        return (String(bytes: bytes, encoding: .utf8) ?? "", cursor)
    }
}
