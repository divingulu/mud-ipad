import Foundation
import zlib

public enum MdxError: LocalizedError {
    case invalidFile(String)
    case notFound(String)
    case decodeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFile(let msg): return msg
        case .notFound(let msg): return msg
        case .decodeFailed(let msg): return msg
        }
    }
}

/// 纯 Swift MDict (.mdx / .mdd) 离线词典解析器：
/// 支持 MDict 1.2 / 2.0、Encrypted=0/2（RIPEMD-128）、UTF-8/UTF-16LE、zlib/LZO1X/无压缩块、@@@LINK= 重定向与 MDD 资源读取。
public final class MdxReader {
    public let fileURL: URL
    public let isMdd: Bool
    public let version: Double
    public let encoding: String.Encoding
    public let isUtf16Le: Bool
    public let attributes: [String: String]
    public let numEntries: Int64

    public var title: String {
        let raw = (attributes["Title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw.hasPrefix("Title (No HTML") {
            return fileURL.deletingPathExtension().lastPathComponent
        }
        return raw
    }

    private struct KeyBlockInfo {
        let entryCount: Int64
        let firstKey: String
        let lastKey: String
        let compSize: Int64
        let decompSize: Int64
        let compOffset: UInt64
    }

    private struct KeyEntry {
        let word: String
        let start: Int64
        var end: Int64?
    }

    private struct RecordBlockInfo {
        let compSize: Int64
        let decompSize: Int64
        let compOffset: UInt64
        let decompOffset: Int64
    }

    private let keyBlocks: [KeyBlockInfo]
    private let keyBlocksDataOffset: UInt64
    private let recordSectionOffset: UInt64
    private var recordIndexCache: (blocks: [RecordBlockInfo], totalDecomp: Int64)?
    private let lock = NSLock()

    private static let maxArticleBytes = 16 << 20
    private static let maxTargets = 16

    private init(
        fileURL: URL,
        isMdd: Bool,
        version: Double,
        encoding: String.Encoding,
        isUtf16Le: Bool,
        attributes: [String: String],
        keyBlocks: [KeyBlockInfo],
        keyBlocksDataOffset: UInt64,
        recordSectionOffset: UInt64,
        numEntries: Int64
    ) {
        self.fileURL = fileURL
        self.isMdd = isMdd
        self.version = version
        self.encoding = encoding
        self.isUtf16Le = isUtf16Le
        self.attributes = attributes
        self.keyBlocks = keyBlocks
        self.keyBlocksDataOffset = keyBlocksDataOffset
        self.recordSectionOffset = recordSectionOffset
        self.numEntries = numEntries
    }

    public static func open(fileURL: URL, isMdd: Bool? = nil) throws -> MdxReader {
        let mddFlag = isMdd ?? (fileURL.pathExtension.lowercased() == "mdd")
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }

        let lenData = try readExact(fh, count: 4)
        let headerLen = Int(readU32BE(lenData, 0))
        guard headerLen > 0, headerLen <= 4 * 1024 * 1024 else {
            throw MdxError.invalidFile("无效的 MDX/MDD 头长度")
        }
        let headerBytes = try readExact(fh, count: headerLen)
        _ = try readExact(fh, count: 4) // adler32

        let headerXml = String(data: headerBytes, encoding: .utf16LittleEndian) ?? ""
        let attrs = parseHeaderAttributes(headerXml)

        let version = Double(attrs["GeneratedByEngineVersion"] ?? "") ?? 2.0
        let encrypted = Int(attrs["Encrypted"] ?? "") ?? 0
        let encName = mddFlag ? "UTF-16LE" : (attrs["Encoding"] ?? "UTF-8").uppercased()
        let isUtf16Le = encName.contains("UTF-16") || encName.contains("UCS-2")
        let encoding: String.Encoding
        if isUtf16Le {
            encoding = .utf16LittleEndian
        } else if encName.contains("GB") {
            let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            encoding = String.Encoding(rawValue: cfEnc)
        } else {
            encoding = .utf8
        }

        let numWidth = version >= 2.0 ? 8 : 4
        let keyHeaderLen = version >= 2.0 ? 40 : 16
        let keyHeader = try readExact(fh, count: keyHeaderLen)
        if version >= 2.0 {
            _ = try readExact(fh, count: 4) // adler32
        }

        let numKeyBlocks = numWidth == 8 ? readI64BE(keyHeader, 0) : Int64(readU32BE(keyHeader, 0))
        let numEntries = numWidth == 8 ? readI64BE(keyHeader, numWidth) : Int64(readU32BE(keyHeader, numWidth))
        let keyBlockInfoDecompSize = version >= 2.0 ? readI64BE(keyHeader, 16) : 0
        let keyBlockInfoCompSize = version >= 2.0 ? readI64BE(keyHeader, 24) : Int64(readU32BE(keyHeader, 8))
        let keyBlocksTotalCompSize = version >= 2.0 ? readI64BE(keyHeader, 32) : Int64(readU32BE(keyHeader, 12))

        guard keyBlockInfoCompSize > 0, keyBlockInfoCompSize < 64 << 20 else {
            throw MdxError.invalidFile("词典索引头大小异常")
        }
        var infoRaw = [UInt8](try readExact(fh, count: Int(keyBlockInfoCompSize)))
        let keyBlocksDataOffset = try fh.offset()
        let recordSectionOffset = keyBlocksDataOffset + UInt64(max(0, keyBlocksTotalCompSize))

        let infoBytes: Data
        if version >= 2.0 {
            if (encrypted & 2) != 0 {
                decryptMdictKeyBlockInfo(&infoRaw)
            }
            infoBytes = try decodeBlockBytes(Data(infoRaw), decompSize: Int(keyBlockInfoDecompSize))
        } else {
            infoBytes = Data(infoRaw)
        }

        let blocks = parseKeyBlockInfoList(
            buf: infoBytes,
            count: Int(numKeyBlocks),
            version: version,
            encoding: encoding,
            isUtf16Le: isUtf16Le,
            baseOffset: keyBlocksDataOffset
        )

        return MdxReader(
            fileURL: fileURL,
            isMdd: mddFlag,
            version: version,
            encoding: encoding,
            isUtf16Le: isUtf16Le,
            attributes: attrs,
            keyBlocks: blocks,
            keyBlocksDataOffset: keyBlocksDataOffset,
            recordSectionOffset: recordSectionOffset,
            numEntries: numEntries
        )
    }

    public func searchPrefix(_ query: String, limit: Int = 24) -> [String] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let fh = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? fh.close() }
        return Array(findKeys(fh: fh, term: clean, prefix: true).prefix(limit).map { $0.word })
    }

    public func lookupArticle(_ key: String) throws -> (title: String, html: String) {
        let fh = try FileHandle(forReadingFrom: fileURL)
        defer { try? fh.close() }
        let (recBlocks, totalDecomp) = try ensureRecordIndex(fh: fh)

        var targets = [key]
        var bodies: [String] = []
        var baseTitle: String?
        var totalSize = 0
        var reason = "这本词典没有收录该词"
        let styleSheet = attributes["StyleSheet"]

        var idx = 0
        while idx < targets.count && idx < Self.maxTargets {
            let word = targets[idx]
            idx += 1
            let matched = findKeys(fh: fh, term: word, prefix: false)
            for rec in matched {
                let bytes = try readRecordBytes(fh: fh, blocks: recBlocks, totalDecomp: totalDecomp, key: rec)
                let rawText = (String(data: bytes, encoding: encoding) ?? String(data: bytes, encoding: .utf8) ?? "")
                    .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\0")))
                if rawText.hasPrefix("@@@LINK=") {
                    let next = String(rawText.dropFirst("@@@LINK=".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                    let folded = next.lowercased()
                    if targets.count < Self.maxTargets && !targets.contains(where: { $0.lowercased() == folded }) {
                        targets.append(next)
                    } else {
                        reason = "词条重定向循环或层级过深"
                    }
                    continue
                }
                if rawText.isEmpty {
                    reason = "该记录没有正文内容"
                    continue
                }
                let html = (styleSheet?.isEmpty == false) ? Self.expandStyles(rawText, stylesRaw: styleSheet!) : rawText
                if !bodies.contains(html) {
                    totalSize += html.utf8.count
                    if totalSize > Self.maxArticleBytes { throw MdxError.decodeFailed("词条过大") }
                    if baseTitle == nil { baseTitle = rec.word }
                    bodies.append(html)
                }
            }
        }
        guard let title = baseTitle, !bodies.isEmpty else {
            throw MdxError.notFound(reason)
        }
        return (title, bodies.joined(separator: "<hr>"))
    }

    public func lookupResource(_ resourcePath: String, maxBytes: Int = 8 << 20) -> Data? {
        let trimmed = resourcePath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
            .replacingOccurrences(of: "/", with: "\\")
        let normalized = "\\" + trimmed
        guard let fh = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? fh.close() }
        guard let matched = findKeys(fh: fh, term: normalized, prefix: false).first,
              let (recBlocks, totalDecomp) = try? ensureRecordIndex(fh: fh) else { return nil }
        let end = matched.end ?? totalDecomp
        if end - matched.start > Int64(maxBytes) { return nil }
        return try? readRecordBytes(fh: fh, blocks: recBlocks, totalDecomp: totalDecomp, key: matched)
    }

    // MARK: - Internal Lookup & Block Decoding

    private func findKeys(fh: FileHandle, term: String, prefix: Bool) -> [KeyEntry] {
        let folded = term.lowercased()
        var candidateBlocks: [Int] = []
        var seenBlocks = Set<Int>()

        for strip in [false, true] {
            let order = Self.sortKey(term, strip: strip)
            let at = lowerBoundBlock(order: order, strip: strip)
            var end = min(at + 2, keyBlocks.count)
            while end < keyBlocks.count && keyBlocks[end].firstKey.lowercased() == folded {
                end += 1
            }
            let start = max(0, at - 1)
            if start < end {
                for i in start..<end where seenBlocks.insert(i).inserted {
                    candidateBlocks.append(i)
                }
            }
            if order == folded && term.count == 1 { break }
        }

        var results: [KeyEntry] = []
        for bIdx in candidateBlocks {
            guard let entries = try? readKeyBlock(fh: fh, idx: bIdx) else { continue }
            for var entry in entries {
                let lower = entry.word.lowercased()
                if lower == folded || (prefix && lower.hasPrefix(folded)) {
                    if !prefix && entry.end == nil && bIdx + 1 < keyBlocks.count {
                        if let nextFirst = (try? readKeyBlock(fh: fh, idx: bIdx + 1))?.first {
                            entry.end = nextFirst.start
                        }
                    }
                    results.append(entry)
                }
            }
        }

        results.sort { a, b in
            if (a.word != term) != (b.word != term) { return a.word == term }
            let al = a.word.lowercased(), bl = b.word.lowercased()
            if (al != folded) != (bl != folded) { return al == folded }
            if al != bl { return al < bl }
            return a.start < b.start
        }
        if prefix {
            var seen = Set<String>()
            return results.filter { seen.insert($0.word.lowercased()).inserted }
        }
        return results
    }

    private func lowerBoundBlock(order: String, strip: Bool) -> Int {
        var lo = 0
        var hi = keyBlocks.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            let last = Self.sortKey(keyBlocks[mid].lastKey, strip: strip)
            if last < order {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func readKeyBlock(fh: FileHandle, idx: Int) throws -> [KeyEntry] {
        let b = keyBlocks[idx]
        let decomp = try readDecodedBlock(fh: fh, offset: b.compOffset, compSize: Int(b.compSize), decompSize: Int(b.decompSize))
        let bytes = [UInt8](decomp)
        let numWidth = version >= 2.0 ? 8 : 4
        let termWidth = isUtf16Le ? 2 : 1
        var pos = 0
        var out: [KeyEntry] = []
        while pos + numWidth < bytes.count {
            let offset = numWidth == 8 ? Self.readI64BE(decomp, pos) : Int64(Self.readU32BE(decomp, pos))
            pos += numWidth
            if !out.isEmpty {
                out[out.count - 1].end = offset
            }
            let strStart = pos
            var strEnd = pos
            if termWidth == 2 {
                while strEnd + 1 < bytes.count && !(bytes[strEnd] == 0 && bytes[strEnd + 1] == 0) {
                    strEnd += 2
                }
            } else {
                while strEnd < bytes.count && bytes[strEnd] != 0 {
                    strEnd += 1
                }
            }
            let wordData = decomp.subdata(in: strStart..<max(strStart, strEnd))
            let word = String(data: wordData, encoding: encoding) ?? String(data: wordData, encoding: .utf8) ?? ""
            pos = min(bytes.count, strEnd + termWidth)
            out.append(KeyEntry(word: word, start: offset, end: nil))
        }
        return out
    }

    private func ensureRecordIndex(fh: FileHandle) throws -> ([RecordBlockInfo], Int64) {
        lock.lock()
        if let cached = recordIndexCache {
            lock.unlock()
            return cached
        }
        lock.unlock()

        try fh.seek(toOffset: recordSectionOffset)
        let numWidth = version >= 2.0 ? 8 : 4
        let hdr = try Self.readExact(fh, count: numWidth * 4)
        let numRecBlocks = Int(numWidth == 8 ? Self.readI64BE(hdr, 0) : Int64(Self.readU32BE(hdr, 0)))
        guard numRecBlocks >= 0, numRecBlocks < 500_000 else {
            throw MdxError.invalidFile("记录块数量异常")
        }
        let pairBuf = try Self.readExact(fh, count: numWidth * 2 * numRecBlocks)
        var compOff = try fh.offset()
        var decompOff: Int64 = 0
        var p = 0
        var blocks: [RecordBlockInfo] = []
        blocks.reserveCapacity(numRecBlocks)
        for _ in 0..<numRecBlocks {
            let cSize = numWidth == 8 ? Self.readI64BE(pairBuf, p) : Int64(Self.readU32BE(pairBuf, p))
            let dSize = numWidth == 8 ? Self.readI64BE(pairBuf, p + numWidth) : Int64(Self.readU32BE(pairBuf, p + numWidth))
            p += numWidth * 2
            blocks.append(RecordBlockInfo(compSize: cSize, decompSize: dSize, compOffset: compOff, decompOffset: decompOff))
            compOff += UInt64(max(0, cSize))
            decompOff += max(0, dSize)
        }
        lock.lock()
        recordIndexCache = (blocks, decompOff)
        lock.unlock()
        return (blocks, decompOff)
    }

    private func readRecordBytes(
        fh: FileHandle,
        blocks: [RecordBlockInfo],
        totalDecomp: Int64,
        key: KeyEntry
    ) throws -> Data {
        let end = key.end ?? totalDecomp
        guard end >= key.start, end <= totalDecomp, end - key.start <= Int64(Self.maxArticleBytes) else {
            throw MdxError.decodeFailed("词条边界无效")
        }
        var out = Data()
        out.reserveCapacity(Int(end - key.start))
        var at = key.start
        while at < end {
            let bIdx = try findRecordBlock(blocks: blocks, offset: at)
            let b = blocks[bIdx]
            let buf = try readDecodedBlock(fh: fh, offset: b.compOffset, compSize: Int(b.compSize), decompSize: Int(b.decompSize))
            let last = min(end, b.decompOffset + b.decompSize)
            let offInBuf = Int(at - b.decompOffset)
            let len = Int(last - at)
            guard offInBuf >= 0, offInBuf + len <= buf.count else {
                throw MdxError.decodeFailed("词条块偏移越界")
            }
            out.append(buf.subdata(in: offInBuf..<(offInBuf + len)))
            at = last
        }
        return out
    }

    private func findRecordBlock(blocks: [RecordBlockInfo], offset: Int64) throws -> Int {
        var lo = 0
        var hi = blocks.count - 1
        while lo <= hi {
            let mid = (lo + hi) >> 1
            let b = blocks[mid]
            if offset < b.decompOffset {
                hi = mid - 1
            } else if offset >= b.decompOffset + b.decompSize {
                lo = mid + 1
            } else {
                return mid
            }
        }
        throw MdxError.decodeFailed("未找到正文块")
    }

    private func readDecodedBlock(fh: FileHandle, offset: UInt64, compSize: Int, decompSize: Int) throws -> Data {
        guard compSize > 0, compSize <= 64 << 20, decompSize <= 64 << 20 else {
            throw MdxError.decodeFailed("词典块大小异常")
        }
        try fh.seek(toOffset: offset)
        let raw = try Self.readExact(fh, count: compSize)
        return try Self.decodeBlockBytes(raw, decompSize: decompSize)
    }

    // MARK: - Static Utilities

    private static func readExact(_ fh: FileHandle, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        let data = try fh.read(upToCount: count) ?? Data()
        guard data.count == count else {
            throw MdxError.invalidFile("文件意外截断")
        }
        return data
    }

    private static func decryptMdictKeyBlockInfo(_ raw: inout [UInt8]) {
        guard raw.count > 8 else { return }
        var seed = [UInt8](repeating: 0, count: 8)
        for i in 0..<4 { seed[i] = raw[4 + i] }
        seed[4] = 0x95; seed[5] = 0x36; seed[6] = 0x00; seed[7] = 0x00
        let key = Ripemd128.digest(seed)
        var prev: UInt8 = 0x36
        for i in 8..<raw.count {
            let orig = raw[i]
            var b = ((orig >> 4) | (orig << 4))
            b ^= prev ^ UInt8((i - 8) & 0xFF) ^ key[(i - 8) % key.count]
            prev = orig
            raw[i] = b
        }
    }

    private static func decodeBlockBytes(_ raw: Data, decompSize: Int) throws -> Data {
        guard raw.count >= 8 else { throw MdxError.decodeFailed("词典块数据不足") }
        let compType = raw[raw.startIndex]
        let payload = raw.subdata(in: (raw.startIndex + 8)..<raw.endIndex)
        switch compType {
        case 0:
            return payload
        case 1:
            return lzo1xDecompress(payload, maxOutput: max(decompSize, payload.count * 4))
        case 2:
            return try zlibInflate(payload, expectedSize: max(decompSize, 64))
        default:
            throw MdxError.decodeFailed("不支持的词典压缩类型: \(compType)")
        }
    }

    private static func zlibInflate(_ data: Data, expectedSize: Int) throws -> Data {
        var destLen = uLongf(max(expectedSize, 64))
        var output = Data(count: Int(destLen))
        for _ in 0..<4 {
            let rc: Int32 = output.withUnsafeMutableBytes { outBuf in
                data.withUnsafeBytes { inBuf in
                    guard let outPtr = outBuf.bindMemory(to: Bytef.self).baseAddress,
                          let inPtr = inBuf.bindMemory(to: Bytef.self).baseAddress else {
                        return Z_DATA_ERROR
                    }
                    return uncompress(outPtr, &destLen, inPtr, uLong(data.count))
                }
            }
            if rc == Z_OK {
                output.count = Int(destLen)
                return output
            } else if rc == Z_BUF_ERROR {
                destLen *= 2
                output = Data(count: Int(destLen))
            } else {
                throw MdxError.decodeFailed("zlib 解压失败 (code \(rc))")
            }
        }
        throw MdxError.decodeFailed("zlib 解压缓冲不足")
    }

    private static func lzo1xDecompress(_ data: Data, maxOutput: Int) -> Data {
        let src = [UInt8](data)
        let ipEnd = src.count
        var out = [UInt8](repeating: 0, count: max(64, maxOutput + 256))
        var ip = 0
        var op = 0

        @inline(__always) func u8(_ idx: Int) -> Int { idx < ipEnd ? Int(src[idx]) : 0 }
        @inline(__always) func ensureCap(_ need: Int) {
            if op + need >= out.count { out.append(contentsOf: repeatElement(0, count: max(need + 1024, out.count))) }
        }

        if ip < ipEnd && u8(ip) > 17 {
            let t = u8(ip) - 17; ip += 1
            ensureCap(t)
            for _ in 0..<t where ip < ipEnd { out[op] = src[ip]; op += 1; ip += 1 }
            if t < 4 && ip < ipEnd {
                // fall through into main loop
            }
        }

        while ip < ipEnd {
            var t = u8(ip); ip += 1
            if t < 16 {
                if t == 0 {
                    while ip < ipEnd && u8(ip) == 0 { t += 255; ip += 1 }
                    if ip < ipEnd { t += 15 + u8(ip); ip += 1 }
                }
                let lit = t + 3
                ensureCap(lit)
                for _ in 0..<lit where ip < ipEnd { out[op] = src[ip]; op += 1; ip += 1 }
                if ip >= ipEnd { break }
                t = u8(ip); ip += 1
                if t < 16 {
                    var mPos = op - 0x0801 - (t >> 2) - (u8(ip) << 2); ip += 1
                    ensureCap(6)
                    for _ in 0..<3 where mPos >= 0 && mPos < out.count { out[op] = out[mPos]; op += 1; mPos += 1 }
                    let tail = u8(max(0, ip - 2)) & 3
                    for _ in 0..<tail where ip < ipEnd { out[op] = src[ip]; op += 1; ip += 1 }
                    continue
                }
            }
            while true {
                var mPos: Int
                var mLen: Int
                if t >= 64 {
                    mPos = op - 1 - ((t >> 2) & 7) - (u8(ip) << 3); ip += 1
                    mLen = (t >> 5) - 1 + 2
                } else if t >= 32 {
                    t &= 31
                    if t == 0 {
                        while ip < ipEnd && u8(ip) == 0 { t += 255; ip += 1 }
                        if ip < ipEnd { t += 31 + u8(ip); ip += 1 }
                    }
                    mPos = op - 1 - (u8(ip) >> 2) - (u8(ip + 1) << 6); ip += 2
                    mLen = t + 2
                } else if t >= 16 {
                    mPos = op - ((t & 8) << 11)
                    t &= 7
                    if t == 0 {
                        while ip < ipEnd && u8(ip) == 0 { t += 255; ip += 1 }
                        if ip < ipEnd { t += 7 + u8(ip); ip += 1 }
                    }
                    mPos -= (u8(ip) >> 2) + (u8(ip + 1) << 6); ip += 2
                    if mPos == op { return Data(out.prefix(op)) }
                    mPos -= 0x4000
                    mLen = t + 2
                } else {
                    mPos = op - 1 - (t >> 2) - (u8(ip) << 2); ip += 1
                    ensureCap(2)
                    for _ in 0..<2 where mPos >= 0 && mPos < out.count { out[op] = out[mPos]; op += 1; mPos += 1 }
                    mLen = 0
                }
                ensureCap(mLen + 4)
                for _ in 0..<mLen where mPos >= 0 && mPos < out.count { out[op] = out[mPos]; op += 1; mPos += 1 }
                let tail = u8(max(0, ip - 2)) & 3
                if tail == 0 { break }
                for _ in 0..<tail where ip < ipEnd { out[op] = src[ip]; op += 1; ip += 1 }
                if ip >= ipEnd { return Data(out.prefix(op)) }
                t = u8(ip); ip += 1
            }
        }
        return Data(out.prefix(op))
    }

    private static func parseKeyBlockInfoList(
        buf: Data,
        count: Int,
        version: Double,
        encoding: String.Encoding,
        isUtf16Le: Bool,
        baseOffset: UInt64
    ) -> [KeyBlockInfo] {
        let numWidth = version >= 2.0 ? 8 : 4
        let sizeFieldWidth = version >= 2.0 ? 2 : 1
        let termWidth = isUtf16Le ? 2 : 1
        let charUnit = isUtf16Le ? 2 : 1
        var list: [KeyBlockInfo] = []
        list.reserveCapacity(max(0, count))
        var pos = 0
        var compOff = baseOffset

        for _ in 0..<count {
            guard pos + numWidth <= buf.count else { break }
            let entryCount = numWidth == 8 ? readI64BE(buf, pos) : Int64(readU32BE(buf, pos))
            pos += numWidth

            let firstLen = sizeFieldWidth == 2 ? Int(readU16BE(buf, pos)) : Int(buf[pos])
            pos += sizeFieldWidth
            let firstByteLen = min(firstLen * charUnit, max(0, buf.count - pos))
            let firstKey = String(data: buf.subdata(in: pos..<(pos + firstByteLen)), encoding: encoding) ?? ""
            pos += firstByteLen + (version >= 2.0 ? termWidth : 0)

            let lastLen = sizeFieldWidth == 2 ? Int(readU16BE(buf, pos)) : Int(buf[pos])
            pos += sizeFieldWidth
            let lastByteLen = min(lastLen * charUnit, max(0, buf.count - pos))
            let lastKey = String(data: buf.subdata(in: pos..<(pos + lastByteLen)), encoding: encoding) ?? ""
            pos += lastByteLen + (version >= 2.0 ? termWidth : 0)

            guard pos + numWidth * 2 <= buf.count else { break }
            let compSize = numWidth == 8 ? readI64BE(buf, pos) : Int64(readU32BE(buf, pos))
            pos += numWidth
            let decompSize = numWidth == 8 ? readI64BE(buf, pos) : Int64(readU32BE(buf, pos))
            pos += numWidth

            list.append(KeyBlockInfo(
                entryCount: entryCount,
                firstKey: firstKey,
                lastKey: lastKey,
                compSize: compSize,
                decompSize: decompSize,
                compOffset: compOff
            ))
            compOff += UInt64(max(0, compSize))
        }
        return list
    }

    private static func parseHeaderAttributes(_ xml: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(pattern: #"(\w+)\s*=\s*"([^"]*)""#) else { return [:] }
        let ns = xml as NSString
        let matches = regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
        var dict: [String: String] = [:]
        for m in matches {
            let k = ns.substring(with: m.range(at: 1))
            let v = unescapeXml(ns.substring(with: m.range(at: 2)))
            dict[k] = v
        }
        return dict
    }

    public static func sortKey(_ word: String, strip: Bool) -> String {
        if !strip { return word.lowercased() }
        return String(word.lowercased().filter { ch in
            if ch.isWhitespace { return false }
            if let ascii = ch.asciiValue {
                if (33...47).contains(ascii) || (58...64).contains(ascii) || (91...96).contains(ascii) || (123...126).contains(ascii) {
                    return false
                }
            }
            return true
        })
    }

    public static func expandStyles(_ text: String, stylesRaw: String) -> String {
        let lines = stylesRaw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var map: [String: (String, String)] = [:]
        var i = 0
        while i + 2 < lines.count {
            map[lines[i].trimmingCharacters(in: .whitespacesAndNewlines)] = (lines[i + 1], lines[i + 2])
            i += 3
        }
        var out = ""
        var close = ""
        var pos = text.startIndex
        while pos < text.endIndex {
            guard let openTick = text[pos...].firstIndex(of: "`"),
                  let closeTick = text[text.index(after: openTick)...].firstIndex(of: "`") else {
                out.append(contentsOf: text[pos...])
                break
            }
            out.append(contentsOf: text[pos..<openTick])
            let id = String(text[text.index(after: openTick)..<closeTick])
            if let pair = map[id] {
                out.append(close)
                out.append(pair.0)
                close = pair.1
            } else {
                out.append("`\(id)`")
            }
            pos = text.index(after: closeTick)
        }
        out.append(close)
        return out
    }

    private static func unescapeXml(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    private static func readU16BE(_ data: Data, _ off: Int) -> UInt16 {
        let i = data.startIndex + off
        return (UInt16(data[i]) << 8) | UInt16(data[i + 1])
    }

    private static func readU32BE(_ data: Data, _ off: Int) -> UInt32 {
        let i = data.startIndex + off
        return (UInt32(data[i]) << 24)
            | (UInt32(data[i + 1]) << 16)
            | (UInt32(data[i + 2]) << 8)
            | UInt32(data[i + 3])
    }

    private static func readI64BE(_ data: Data, _ off: Int) -> Int64 {
        let hi = UInt64(readU32BE(data, off))
        let lo = UInt64(readU32BE(data, off + 4))
        return Int64(bitPattern: (hi << 32) | lo)
    }
}
