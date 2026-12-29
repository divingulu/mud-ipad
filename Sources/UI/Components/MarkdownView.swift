import SwiftUI
import UIKit

// MARK: - Markdown AST 模型

public enum MarkdownTableAlign: Equatable, Sendable {
    case left
    case center
    case right
}

public struct MarkdownImageReference: Equatable, Sendable {
    public let rawURL: String
    public let imageID: String?
    public let sourceURL: String?
    public let widthRatio: CGFloat?

    public init(rawURL: String, imageID: String?, sourceURL: String?, widthRatio: CGFloat?) {
        self.rawURL = rawURL
        self.imageID = imageID
        self.sourceURL = sourceURL
        self.widthRatio = widthRatio
    }
}

public enum MarkdownBlock: Identifiable, Equatable, Sendable {
    case heading(id: Int, level: Int, text: String)
    case codeBlock(id: Int, lang: String, body: String)
    case mathBlock(id: Int, tex: String)
    case svgBlock(id: Int, code: String, isClosed: Bool)
    case table(id: Int, headers: [String], aligns: [MarkdownTableAlign], rows: [[String]])
    case divider(id: Int)
    case quote(id: Int, lines: [String])
    case taskItem(id: Int, taskIndex: Int, indent: Int, checked: Bool, text: String)
    case orderedItem(id: Int, indent: Int, number: String, text: String)
    case unorderedItem(id: Int, indent: Int, text: String)
    case imageBlock(id: Int, alt: String, url: String)
    case paragraph(id: Int, text: String)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .codeBlock(let id, _, _),
             .mathBlock(let id, _),
             .svgBlock(let id, _, _),
             .table(let id, _, _, _),
             .divider(let id),
             .quote(let id, _),
             .taskItem(let id, _, _, _, _),
             .orderedItem(let id, _, _, _),
             .unorderedItem(let id, _, _),
             .imageBlock(let id, _, _),
             .paragraph(let id, _):
            return id
        }
    }
}

public enum MarkdownInlineToken: Equatable, Sendable {
    case plain(String)
    case bold(String)
    case italic(String)
    case boldItalic(String)
    case strike(String)
    case code(String)
    case math(String)
    case link(label: String, url: String)
    case image(alt: String, url: String)
}

// MARK: - Markdown 解析器（对齐 GPUI markdown.rs）

public enum MarkdownParser {
    // MARK: 块级解析

    public static func parseBlocks(_ source: String) -> [MarkdownBlock] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0
        var nextId = 0
        var taskCounter = 0

        while i < lines.count {
            let rawLine = lines[i]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 1. 代码围栏 ``` 或 ~~~（含 math/latex/tex、svg、含 <svg 的 xml）
            if let fence = fencePrefix(trimmed) {
                let lang = String(trimmed.dropFirst(fence.count)).trimmingCharacters(in: .whitespaces)
                let langLower = lang.lowercased()
                i += 1
                var codeLines: [String] = []
                var isClosed = false
                while i < lines.count {
                    let candidate = lines[i].trimmingCharacters(in: .whitespaces)
                    if candidate.hasPrefix(fence) {
                        isClosed = true
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                let body = codeLines.joined(separator: "\n")
                if langLower == "math" || langLower == "latex" || langLower == "tex" {
                    blocks.append(.mathBlock(id: nextId, tex: body))
                } else if langLower == "svg" || (langLower == "xml" && body.lowercased().contains("<svg")) {
                    blocks.append(.svgBlock(id: nextId, code: body, isClosed: isClosed))
                } else {
                    blocks.append(.codeBlock(id: nextId, lang: lang, body: body))
                }
                nextId += 1
                continue
            }

            // 2. 块级数学公式：单行/多行 $$...$$ 或 \[...\]
            if trimmed.hasPrefix("$$") && trimmed.hasSuffix("$$") && trimmed.count >= 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2))
                blocks.append(.mathBlock(id: nextId, tex: inner))
                nextId += 1
                i += 1
                continue
            }
            if trimmed == "$$" || (trimmed.hasPrefix("$$") && !String(trimmed.dropFirst(2)).contains("$$")) {
                var mathLines: [String] = []
                let firstRest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !firstRest.isEmpty { mathLines.append(firstRest) }
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasSuffix("$$") {
                        let before = String(t.dropLast(2)).trimmingCharacters(in: .whitespaces)
                        if !before.isEmpty { mathLines.append(before) }
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                blocks.append(.mathBlock(id: nextId, tex: mathLines.joined(separator: "\n")))
                nextId += 1
                continue
            }
            if trimmed.hasPrefix("\\[") && trimmed.hasSuffix("\\]") && trimmed.count >= 4 {
                let inner = String(trimmed.dropFirst(2).dropLast(2))
                blocks.append(.mathBlock(id: nextId, tex: inner))
                nextId += 1
                i += 1
                continue
            }
            if trimmed == "\\[" || (trimmed.hasPrefix("\\[") && !String(trimmed.dropFirst(2)).contains("\\]")) {
                var mathLines: [String] = []
                let firstRest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !firstRest.isEmpty { mathLines.append(firstRest) }
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasSuffix("\\]") {
                        let before = String(t.dropLast(2)).trimmingCharacters(in: .whitespaces)
                        if !before.isEmpty { mathLines.append(before) }
                        i += 1
                        break
                    }
                    mathLines.append(lines[i])
                    i += 1
                }
                blocks.append(.mathBlock(id: nextId, tex: mathLines.joined(separator: "\n")))
                nextId += 1
                continue
            }

            // 3. 独立图片行 ![alt](url)
            if let (alt, url) = parseStandaloneImage(trimmed) {
                blocks.append(.imageBlock(id: nextId, alt: alt, url: url))
                nextId += 1
                i += 1
                continue
            }

            // 4. GFM 表格（表头 + 对齐分隔行 + 数据行）
            if trimmed.contains("|"),
               i + 1 < lines.count,
               isTableSeparatorLine(lines[i + 1]) {
                let headers = splitTableRow(trimmed)
                let aligns = parseTableAligns(lines[i + 1])
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rowTrim = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrim.isEmpty || !rowTrim.contains("|") { break }
                    bodyRows.append(splitTableRow(rowTrim))
                    i += 1
                }
                blocks.append(.table(id: nextId, headers: headers, aligns: aligns, rows: bodyRows))
                nextId += 1
                continue
            }

            // 5. 水平分割线 --- / *** / ___
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: nextId))
                nextId += 1
                i += 1
                continue
            }

            // 6. H1–H6 标题
            if let (level, title) = parseHeading(trimmed) {
                blocks.append(.heading(id: nextId, level: level, text: title))
                nextId += 1
                i += 1
                continue
            }

            // 7. 引用块 > （连续多行合并）
            if trimmed.hasPrefix("> ") || trimmed == ">" {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    if qt.hasPrefix("> ") {
                        quoteLines.append(String(qt.dropFirst(2)))
                        i += 1
                    } else if qt == ">" {
                        quoteLines.append("")
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.quote(id: nextId, lines: quoteLines))
                nextId += 1
                continue
            }

            // 8. 任务列表 - [ ] / - [x]（先于无序列表）
            if let (indent, checked, body) = parseTaskItem(rawLine) {
                blocks.append(.taskItem(id: nextId, taskIndex: taskCounter, indent: indent, checked: checked, text: body))
                taskCounter += 1
                nextId += 1
                i += 1
                continue
            }

            // 9. 有序列表 1. / 2)
            if let (indent, num, body) = parseOrderedItem(rawLine) {
                blocks.append(.orderedItem(id: nextId, indent: indent, number: num, text: body))
                nextId += 1
                i += 1
                continue
            }

            // 10. 无序列表 - / * / + / •
            if let (indent, body) = parseUnorderedItem(rawLine) {
                blocks.append(.unorderedItem(id: nextId, indent: indent, text: body))
                nextId += 1
                i += 1
                continue
            }

            // 11. 普通段落（合并连续非特殊行）
            var paraLines = [trimmed]
            i += 1
            while i < lines.count {
                let nextRaw = lines[i]
                let nextTrim = nextRaw.trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty
                    || fencePrefix(nextTrim) != nil
                    || nextTrim.hasPrefix("$$")
                    || nextTrim.hasPrefix("\\[")
                    || isHorizontalRule(nextTrim)
                    || parseHeading(nextTrim) != nil
                    || nextTrim.hasPrefix("> ") || nextTrim == ">"
                    || parseTaskItem(nextRaw) != nil
                    || parseOrderedItem(nextRaw) != nil
                    || parseUnorderedItem(nextRaw) != nil
                    || parseStandaloneImage(nextTrim) != nil
                    || (nextTrim.contains("|") && i + 1 < lines.count && isTableSeparatorLine(lines[i + 1])) {
                    break
                }
                paraLines.append(nextTrim)
                i += 1
            }
            blocks.append(.paragraph(id: nextId, text: paraLines.joined(separator: "\n")))
            nextId += 1
        }

        return blocks
    }

    private static func fencePrefix(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        guard trimmed.count >= 3 else { return false }
        let noSpaces = trimmed.filter { $0 != " " && $0 != "\t" }
        guard noSpaces.count >= 3, let first = noSpaces.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return noSpaces.allSatisfy { $0 == first }
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = String(trimmed.dropFirst(hashes))
        guard rest.hasPrefix(" ") else { return nil }
        return (hashes, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func indentLevel(of rawLine: String) -> (level: Int, rest: Substring) {
        var spaces = 0
        var idx = rawLine.startIndex
        while idx < rawLine.endIndex {
            let ch = rawLine[idx]
            if ch == " " {
                spaces += 1
            } else if ch == "\t" {
                spaces += 2
            } else {
                break
            }
            idx = rawLine.index(after: idx)
        }
        return (min(4, spaces / 2), rawLine[idx...])
    }

    private static func parseTaskItem(_ rawLine: String) -> (Int, Bool, String)? {
        let (indent, rest) = indentLevel(of: rawLine)
        let afterBullet: Substring
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") {
            afterBullet = rest.dropFirst(2)
        } else {
            return nil
        }
        if afterBullet.hasPrefix("[ ] ") {
            return (indent, false, String(afterBullet.dropFirst(4)))
        }
        if afterBullet == "[ ]" {
            return (indent, false, "")
        }
        if afterBullet.hasPrefix("[x] ") || afterBullet.hasPrefix("[X] ") {
            return (indent, true, String(afterBullet.dropFirst(4)))
        }
        if afterBullet == "[x]" || afterBullet == "[X]" {
            return (indent, true, "")
        }
        return nil
    }

    private static func parseOrderedItem(_ rawLine: String) -> (Int, String, String)? {
        let (indent, rest) = indentLevel(of: rawLine)
        var digits = ""
        var idx = rest.startIndex
        while idx < rest.endIndex, rest[idx].isASCII && rest[idx].isNumber {
            digits.append(rest[idx])
            idx = rest.index(after: idx)
            if digits.count > 6 { return nil }
        }
        guard !digits.isEmpty else { return nil }
        let after = rest[idx...]
        if after.hasPrefix(". ") || after.hasPrefix(") ") {
            return (indent, digits, String(after.dropFirst(2)))
        }
        return nil
    }

    private static func parseUnorderedItem(_ rawLine: String) -> (Int, String)? {
        let (indent, rest) = indentLevel(of: rawLine)
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("+ ") || rest.hasPrefix("• ") {
            return (indent, String(rest.dropFirst(2)))
        }
        return nil
    }

    private static func isTableSeparatorLine(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") else { return false }
        return t.allSatisfy { $0 == "-" || $0 == ":" || $0 == "|" || $0 == " " || $0 == "\t" }
    }

    public static func splitTableRow(_ line: String) -> [String] {
        var inner = line.trimmingCharacters(in: .whitespaces)
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") && !inner.hasSuffix("\\|") { inner.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in inner {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func parseTableAligns(_ sepLine: String) -> [MarkdownTableAlign] {
        splitTableRow(sepLine).map { cell in
            let t = cell.trimmingCharacters(in: .whitespaces)
            let startsColon = t.hasPrefix(":")
            let endsColon = t.hasSuffix(":")
            if startsColon && endsColon { return .center }
            if endsColon { return .right }
            return .left
        }
    }

    private static func parseStandaloneImage(_ trimmed: String) -> (String, String)? {
        guard trimmed.hasPrefix("![") else { return nil }
        let afterExcl = trimmed.dropFirst(2)
        guard let closeBracket = afterExcl.firstIndex(of: "]") else { return nil }
        let alt = String(afterExcl[..<closeBracket])
        let afterBracket = afterExcl[afterExcl.index(after: closeBracket)...]
        guard afterBracket.hasPrefix("(") else { return nil }
        let afterParen = afterBracket.dropFirst()
        guard let closeParen = findClosingParen(afterParen) else { return nil }
        let trailing = afterParen[afterParen.index(after: closeParen)...]
        guard trailing.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let url = extractTargetURL(String(afterParen[..<closeParen]))
        guard !url.isEmpty else { return nil }
        return (alt, url)
    }

    private static func findClosingParen(_ s: Substring) -> Substring.Index? {
        var depth = 0
        var idx = s.startIndex
        while idx < s.endIndex {
            let ch = s[idx]
            if ch == "(" {
                depth += 1
            } else if ch == ")" {
                if depth == 0 { return idx }
                depth -= 1
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    private static func extractTargetURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("<"), let end = trimmed.dropFirst().firstIndex(of: ">") {
            return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end]).trimmingCharacters(in: .whitespaces)
        }
        return trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
    }

    // MARK: 图片 URL 与锚点解析

    /// 解析 `mud-note-img://<id>` 与 `/api/db/note-images/<id>.<ext>`（含可选 `#source=...` 锚点）。
    public static func parseNoteImageURL(_ rawURL: String) -> MarkdownImageReference {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let hashSplit = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let base = String(hashSplit[0])
        let fragment = hashSplit.count > 1 ? String(hashSplit[1]) : nil

        var imageID: String?
        if base.hasPrefix("mud-note-img://") {
            let idPart = String(base.dropFirst("mud-note-img://".count))
                .split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            let cleaned = idPart.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if !cleaned.isEmpty { imageID = cleaned }
        } else if let range = base.range(of: "/api/db/note-images/") {
            let after = String(base[range.upperBound...])
                .split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
            let idPart = after.split(separator: ".", maxSplits: 1).first.map(String.init) ?? after
            if !idPart.isEmpty { imageID = idPart }
        }

        var sourceURL: String?
        var widthRatio: CGFloat?
        if let fragment, !fragment.isEmpty {
            let pairs = fragment.components(separatedBy: "&")
            for pair in pairs {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard kv.count == 2 else { continue }
                let key = String(kv[0]).lowercased()
                let rawVal = String(kv[1])
                let decodedVal = rawVal.removingPercentEncoding ?? rawVal
                if key == "source" && !decodedVal.isEmpty {
                    sourceURL = decodedVal
                } else if (key == "w" || key == "ratio"), let d = Double(decodedVal), d > 0 {
                    widthRatio = CGFloat(min(1.0, max(0.2, d)))
                }
            }
        }

        return MarkdownImageReference(rawURL: trimmed, imageID: imageID, sourceURL: sourceURL, widthRatio: widthRatio)
    }

    // MARK: 行内解析

    public static func parseInline(_ line: String) -> [MarkdownInlineToken] {
        var out: [MarkdownInlineToken] = []
        let chars = Array(line)
        var i = 0
        var buf = ""

        func flush() {
            if !buf.isEmpty {
                out.append(.plain(buf))
                buf = ""
            }
        }

        func sliceString(_ start: Int, _ end: Int) -> String {
            String(chars[start..<end])
        }

        func findSubsequence(_ target: [Character], from start: Int) -> Int? {
            guard !target.isEmpty, start + target.count <= chars.count else { return nil }
            var p = start
            while p + target.count <= chars.count {
                var ok = true
                for k in 0..<target.count {
                    if chars[p + k] != target[k] { ok = false; break }
                }
                if ok { return p }
                p += 1
            }
            return nil
        }

        func findClosingDollar(from start: Int) -> Int? {
            var p = start
            while p < chars.count {
                if chars[p] == "\\" {
                    p += 2
                    continue
                }
                if chars[p] == "$" {
                    if p > start && chars[p - 1] != " " && chars[p - 1] != "\t" {
                        return p
                    }
                    return nil
                }
                p += 1
            }
            return nil
        }

        func isIdentChar(_ idx: Int) -> Bool {
            guard idx >= 0 && idx < chars.count else { return false }
            let c = chars[idx]
            return (c.isASCII && (c.isLetter || c.isNumber)) || c == "_"
        }

        func isIdentBoundary(_ idx: Int) -> Bool {
            isIdentChar(idx - 1) && isIdentChar(idx)
        }

        while i < chars.count {
            let ch = chars[i]

            // 转义字符
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if "$*_~[]`!\\|".contains(next) {
                    flush()
                    out.append(.plain(String(next)))
                    i += 2
                    continue
                }
            }

            // 1. 图片 ![alt](url)
            if ch == "!", i + 1 < chars.count, chars[i + 1] == "[",
               let closeB = findSubsequence(["]"], from: i + 2),
               closeB + 1 < chars.count, chars[closeB + 1] == "(" {
                let afterParen = Substring(sliceString(closeB + 2, chars.count))
                if let closeP = findClosingParen(afterParen) {
                    let urlRaw = String(afterParen[..<closeP])
                    let url = extractTargetURL(urlRaw)
                    if !url.isEmpty {
                        let alt = sliceString(i + 2, closeB)
                        flush()
                        out.append(.image(alt: alt, url: url))
                        i = closeB + 2 + afterParen.distance(from: afterParen.startIndex, to: closeP) + 1
                        continue
                    }
                }
            }

            // 2. 链接 [label](url)
            if ch == "[",
               let closeB = findSubsequence(["]"], from: i + 1),
               closeB + 1 < chars.count, chars[closeB + 1] == "(" {
                let afterParen = Substring(sliceString(closeB + 2, chars.count))
                if let closeP = findClosingParen(afterParen) {
                    let urlRaw = String(afterParen[..<closeP])
                    let url = extractTargetURL(urlRaw)
                    if !url.isEmpty {
                        let label = sliceString(i + 1, closeB)
                        flush()
                        out.append(.link(label: label, url: url))
                        i = closeB + 2 + afterParen.distance(from: afterParen.startIndex, to: closeP) + 1
                        continue
                    }
                }
            }

            // 3. 行内代码 `...`
            if ch == "`", let end = findSubsequence(["`"], from: i + 1) {
                let code = sliceString(i + 1, end)
                flush()
                out.append(.code(code))
                i = end + 1
                continue
            }

            // 4. 行内公式 $$...$$ / $...$ / \(...\)
            if ch == "$", i + 1 < chars.count, chars[i + 1] == "$",
               let end = findSubsequence(["$", "$"], from: i + 2), end > i + 2 {
                let tex = sliceString(i + 2, end)
                flush()
                out.append(.math(tex))
                i = end + 2
                continue
            }
            if ch == "$", i + 1 < chars.count, chars[i + 1] != "$",
               chars[i + 1] != " ", chars[i + 1] != "\t",
               let end = findClosingDollar(from: i + 1), end > i + 1 {
                let tex = sliceString(i + 1, end)
                flush()
                out.append(.math(tex))
                i = end + 1
                continue
            }
            if ch == "\\", i + 1 < chars.count, chars[i + 1] == "(",
               let end = findSubsequence(["\\", ")"], from: i + 2), end > i + 2 {
                let tex = sliceString(i + 2, end)
                flush()
                out.append(.math(tex))
                i = end + 2
                continue
            }

            // 5. 删除线 ~~...~~
            if ch == "~", i + 1 < chars.count, chars[i + 1] == "~",
               let end = findSubsequence(["~", "~"], from: i + 2), end > i + 2 {
                flush()
                out.append(.strike(sliceString(i + 2, end)))
                i = end + 2
                continue
            }

            // 6. 粗斜体 ***...***
            if ch == "*", i + 2 < chars.count, chars[i + 1] == "*", chars[i + 2] == "*",
               let end = findSubsequence(["*", "*", "*"], from: i + 3), end > i + 3 {
                flush()
                out.append(.boldItalic(sliceString(i + 3, end)))
                i = end + 3
                continue
            }

            // 7. 加粗 **...** 或 __...__
            if ch == "*", i + 1 < chars.count, chars[i + 1] == "*",
               let end = findSubsequence(["*", "*"], from: i + 2), end > i + 2 {
                flush()
                out.append(.bold(sliceString(i + 2, end)))
                i = end + 2
                continue
            }
            if ch == "_", i + 1 < chars.count, chars[i + 1] == "_", !isIdentBoundary(i),
               let end = findSubsequence(["_", "_"], from: i + 2), end > i + 2 {
                flush()
                out.append(.bold(sliceString(i + 2, end)))
                i = end + 2
                continue
            }

            // 8. 斜体 *...* 或 _..._
            if ch == "*", i + 1 < chars.count, chars[i + 1] != "*", chars[i + 1] != " ",
               let end = findSubsequence(["*"], from: i + 1), end > i + 1, chars[end - 1] != " " {
                flush()
                out.append(.italic(sliceString(i + 1, end)))
                i = end + 1
                continue
            }
            if ch == "_", i + 1 < chars.count, chars[i + 1] != "_", !isIdentBoundary(i), chars[i + 1] != " ",
               let end = findSubsequence(["_"], from: i + 1), end > i + 1, !isIdentBoundary(end + 1) {
                flush()
                out.append(.italic(sliceString(i + 1, end)))
                i = end + 1
                continue
            }

            buf.append(ch)
            i += 1
        }
        flush()
        return out
    }

    // MARK: 页码引用与术语扫描

    /// 提取页码引用（1-based），兼容 `第 N 页`、`p.N`、`p. N`、`[p.N]`、`pp. N`。
    public static func extractPageReferences(_ s: String, limit: Int = 8) -> [Int] {
        let pattern = #"(?:第\s*(\d{1,5})\s*页|\[?\b[pP]{1,2}\.\s*(\d{1,5})\b\]?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var pages: [Int] = []
        var seen = Set<Int>()
        for m in matches {
            let groupRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
            guard groupRange.location != NSNotFound else { continue }
            if let p = Int(ns.substring(with: groupRange)), (1...100_000).contains(p), seen.insert(p).inserted {
                pages.append(p)
                if pages.count >= limit { break }
            }
        }
        return pages
    }

    /// 提取正文中命中的术语名称（去重、按出现顺序）。
    public static func extractMatchedConcepts(_ s: String, conceptNames: [String], limit: Int = 12) -> [String] {
        guard !conceptNames.isEmpty else { return [] }
        let sorted = Array(Set(conceptNames.filter { $0.count >= 2 }))
            .sorted { $0.count > $1.count }
        var found: [String] = []
        var seen = Set<String>()
        for term in sorted {
            if s.contains(term), seen.insert(term).inserted {
                found.append(term)
                if found.count >= limit { break }
            }
        }
        return found
    }

    /// 解析 `/mud-doc/` 链接中的 0-based 页码（若存在）。
    public static func parseDocLinkPage(_ url: String) -> Int? {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/mud-doc/") || trimmed.hasPrefix("mud-doc://") else { return nil }
        if let comps = URLComponents(string: trimmed.hasPrefix("/") ? "https://mud.local" + trimmed : trimmed),
           let items = comps.queryItems {
            for key in ["page", "p"] {
                if let val = items.first(where: { $0.name == key })?.value, let n = Int(val) {
                    return max(0, key == "p" ? n - 1 : n)
                }
            }
        }
        return nil
    }

    /// 解析 `/mud-chat/` 或 `mud-chat://` 链接中的目标标识。
    public static func parseChatLinkTarget(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("mud-chat://") {
            let rest = String(trimmed.dropFirst("mud-chat://".count)).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest
        }
        if trimmed.hasPrefix("/mud-chat/") {
            let rest = String(trimmed.dropFirst("/mud-chat/".count)).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest
        }
        return nil
    }

    /// 解析 `/mud-note/` 或 `mud-note://` 链接中的笔记 ID。
    public static func parseNoteLinkID(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespaces)
        let rest: String
        if trimmed.hasPrefix("mud-note://") {
            rest = String(trimmed.dropFirst("mud-note://".count))
        } else if trimmed.hasPrefix("/mud-note/") {
            rest = String(trimmed.dropFirst("/mud-note/".count))
        } else {
            return nil
        }
        let id = rest.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return id.isEmpty ? nil : id
    }
}

// MARK: - MarkdownView 主视图

/// 原生 Markdown、LaTeX 数学公式与 SVG 示意图展示视图（对齐 GPUI 渲染能力，100% 向后兼容旧签名）。
public struct MarkdownView: View {
    public let text: String
    public var fontSize: CGFloat = 14
    public var onPageTap: ((Int) -> Void)?
    public var onToggleTask: ((Int, Bool) -> Void)?
    public var imageLoader: ((String) -> UIImage?)?
    public var imageInverted: Bool = false
    public var onImageTap: ((UIImage, String?) -> Void)?
    public var onChatLinkTap: ((String) -> Void)?
    public var onNoteLinkTap: ((String) -> Void)?
    public var conceptNames: [String] = []
    public var onConceptTap: ((String) -> Void)?

    public init(
        text: String,
        fontSize: CGFloat = 14,
        onPageTap: ((Int) -> Void)? = nil,
        onToggleTask: ((Int, Bool) -> Void)? = nil,
        imageLoader: ((String) -> UIImage?)? = nil,
        imageInverted: Bool = false,
        onImageTap: ((UIImage, String?) -> Void)? = nil,
        onChatLinkTap: ((String) -> Void)? = nil,
        onNoteLinkTap: ((String) -> Void)? = nil,
        conceptNames: [String] = [],
        onConceptTap: ((String) -> Void)? = nil
    ) {
        self.text = text
        self.fontSize = fontSize
        self.onPageTap = onPageTap
        self.onToggleTask = onToggleTask
        self.imageLoader = imageLoader
        self.imageInverted = imageInverted
        self.onImageTap = onImageTap
        self.onChatLinkTap = onChatLinkTap
        self.onNoteLinkTap = onNoteLinkTap
        self.conceptNames = conceptNames
        self.onConceptTap = onConceptTap
    }

    public var body: some View {
        let blocks = MarkdownParser.parseBlocks(text)
        let pageRefs = MarkdownParser.extractPageReferences(text)
        let matchedConcepts = MarkdownParser.extractMatchedConcepts(text, conceptNames: conceptNames)

        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                blockView(block)
            }

            if (!pageRefs.isEmpty && onPageTap != nil) || (!matchedConcepts.isEmpty && onConceptTap != nil) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let onPageTap {
                            ForEach(pageRefs, id: \.self) { p in
                                Button("第 \(p) 页") {
                                    onPageTap(max(0, p - 1))
                                }
                                .font(.caption.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        if let onConceptTap {
                            ForEach(matchedConcepts, id: \.self) { concept in
                                Button {
                                    onConceptTap(concept)
                                } label: {
                                    Label(concept, systemImage: "tag")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .tint(.indigo)
                                .controlSize(.mini)
                            }
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            handleOpenURL(url)
        })
    }

    // MARK: 块级渲染

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .heading(_, level, content):
            let spec = headingStyle(level: level)
            inlineLineView(content, size: spec.size, weight: spec.weight)
                .padding(.top, spec.topPadding)

        case let .codeBlock(_, lang, body):
            MarkdownCodeBlockView(lang: lang, bodyText: body, fontSize: fontSize)

        case let .mathBlock(_, tex):
            MathBlockView(tex: tex, fontSize: fontSize)

        case let .svgBlock(_, code, isClosed):
            SvgDiagramCardView(code: code, isClosed: isClosed, fontSize: fontSize)

        case let .table(_, headers, aligns, rows):
            tableView(headers: headers, aligns: aligns, rows: rows)

        case .divider:
            Divider()
                .padding(.vertical, 4)

        case let .quote(_, lines):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.6))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        if !line.isEmpty {
                            inlineLineView(line, size: max(12.5, fontSize - 0.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.vertical, 2)

        case let .taskItem(_, taskIndex, indent, checked, content):
            HStack(alignment: .top, spacing: 8) {
                Button {
                    onToggleTask?(taskIndex, !checked)
                } label: {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: fontSize + 1))
                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                }
                .buttonStyle(.plain)
                .disabled(onToggleTask == nil)
                .padding(.top, 1)

                inlineLineView(content, size: fontSize)
                    .strikethrough(checked, color: .secondary)
                    .opacity(checked ? 0.62 : 1.0)
            }
            .padding(.leading, CGFloat(indent) * 14)

        case let .orderedItem(_, indent, number, content):
            HStack(alignment: .top, spacing: 6) {
                Text("\(number).")
                    .font(.system(size: max(12, fontSize - 0.5), weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20, alignment: .trailing)
                inlineLineView(content, size: fontSize)
            }
            .padding(.leading, CGFloat(indent) * 14)

        case let .unorderedItem(_, indent, content):
            HStack(alignment: .top, spacing: 6) {
                Text(indent % 2 == 1 ? "◦" : "•")
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.secondary)
                inlineLineView(content, size: fontSize)
            }
            .padding(.leading, CGFloat(indent) * 14)

        case let .imageBlock(_, alt, url):
            imageBlockView(alt: alt, url: url)

        case let .paragraph(_, content):
            inlineLineView(content, size: fontSize)
        }
    }

    private func headingStyle(level: Int) -> (size: CGFloat, weight: Font.Weight, topPadding: CGFloat) {
        switch level {
        case 1: return (fontSize + 6, .bold, 8)
        case 2: return (fontSize + 4, .semibold, 7)
        case 3: return (fontSize + 2, .semibold, 6)
        case 4: return (fontSize + 1, .semibold, 5)
        case 5: return (fontSize, .semibold, 4)
        default: return (max(12, fontSize - 0.5), .semibold, 4)
        }
    }

    // MARK: GFM 表格渲染

    private func tableView(headers: [String], aligns: [MarkdownTableAlign], rows: [[String]]) -> some View {
        let colCount = max(headers.count, aligns.count, rows.map(\.count).max() ?? 1)
        let cellSize = max(12, fontSize - 1)

        return ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                // 表头
                HStack(spacing: 0) {
                    ForEach(0..<colCount, id: \.self) { c in
                        let text = c < headers.count ? headers[c] : ""
                        let align = c < aligns.count ? aligns[c] : .left
                        tableCell(text: text, align: align, size: cellSize, isHeader: true)
                            .overlay(alignment: .trailing) {
                                if c + 1 < colCount { Divider() }
                            }
                    }
                }
                .background(Color.secondary.opacity(0.12))
                .overlay(alignment: .bottom) { Divider() }

                // 数据行
                ForEach(Array(rows.enumerated()), id: \.offset) { ri, row in
                    HStack(spacing: 0) {
                        ForEach(0..<colCount, id: \.self) { c in
                            let text = c < row.count ? row[c] : ""
                            let align = c < aligns.count ? aligns[c] : .left
                            tableCell(text: text, align: align, size: cellSize, isHeader: false)
                                .overlay(alignment: .trailing) {
                                    if c + 1 < colCount { Divider() }
                                }
                        }
                    }
                    .background(ri % 2 == 1 ? Color.secondary.opacity(0.05) : Color.clear)
                    .overlay(alignment: .bottom) {
                        if ri + 1 < rows.count { Divider() }
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func tableCell(text: String, align: MarkdownTableAlign, size: CGFloat, isHeader: Bool) -> some View {
        let frameAlign: Alignment = {
            switch align {
            case .left: return .leading
            case .center: return .center
            case .right: return .trailing
            }
        }()
        let textAlign: TextAlignment = {
            switch align {
            case .left: return .leading
            case .center: return .center
            case .right: return .trailing
            }
        }()
        return Text(buildAttributedInline(text, size: size, weight: isHeader ? .semibold : .regular))
            .multilineTextAlignment(textAlign)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 96, alignment: frameAlign)
    }

    // MARK: 图片块渲染

    @ViewBuilder
    private func imageBlockView(alt: String, url: String) -> some View {
        let ref = MarkdownParser.parseNoteImageURL(url)
        let loaded: UIImage? = {
            guard let imageLoader else { return nil }
            if let id = ref.imageID, let img = imageLoader(id) {
                return img
            }
            return imageLoader(ref.rawURL)
        }()

        VStack(alignment: .leading, spacing: 6) {
            if let image = loaded {
                Button {
                    onImageTap?(image, ref.sourceURL)
                } label: {
                    Group {
                        if imageInverted {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                                .colorInvert()
                        } else {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFit()
                        }
                    }
                    .frame(maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                    Text(alt.isEmpty ? "图片未加载：\(url.prefix(60))" : "图片未加载：\(alt)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            if let sourceURL = ref.sourceURL {
                HStack {
                    if !alt.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(alt.trimmingCharacters(in: .whitespaces))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        dispatchMarkdownURL(sourceURL)
                    } label: {
                        Text(sourceLinkLabel(sourceURL))
                            .font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else if !alt.trimmingCharacters(in: .whitespaces).isEmpty, loaded != nil {
                Text(alt.trimmingCharacters(in: .whitespaces))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sourceLinkLabel(_ sourceURL: String) -> String {
        if let p = MarkdownParser.parseDocLinkPage(sourceURL) {
            return "第 \(p + 1) 页 ↗"
        }
        if MarkdownParser.parseChatLinkTarget(sourceURL) != nil {
            return "对话出处 ↗"
        }
        if MarkdownParser.parseNoteLinkID(sourceURL) != nil {
            return "笔记出处 ↗"
        }
        return "跳回来源 ↗"
    }

    // MARK: 行内渲染（支持图片拆块与富文本）

    @ViewBuilder
    private func inlineLineView(_ raw: String, size: CGFloat, weight: Font.Weight = .regular) -> some View {
        let tokens = MarkdownParser.parseInline(raw)
        let hasImage = tokens.contains {
            if case .image = $0 { return true }
            return false
        }
        if !hasImage {
            Text(buildAttributedTokens(tokens, size: size, weight: weight))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let segments = splitInlineSegments(tokens)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    switch seg {
                    case let .text(subTokens):
                        Text(buildAttributedTokens(subTokens, size: size, weight: weight))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case let .image(alt, url):
                        imageBlockView(alt: alt, url: url)
                    }
                }
            }
        }
    }

    private enum InlineSegment {
        case text([MarkdownInlineToken])
        case image(alt: String, url: String)
    }

    private func splitInlineSegments(_ tokens: [MarkdownInlineToken]) -> [InlineSegment] {
        var result: [InlineSegment] = []
        var buffer: [MarkdownInlineToken] = []
        for token in tokens {
            if case let .image(alt, url) = token {
                if !buffer.isEmpty {
                    result.append(.text(buffer))
                    buffer = []
                }
                result.append(.image(alt: alt, url: url))
            } else {
                buffer.append(token)
            }
        }
        if !buffer.isEmpty {
            result.append(.text(buffer))
        }
        return result
    }

    private func buildAttributedInline(_ raw: String, size: CGFloat, weight: Font.Weight = .regular) -> AttributedString {
        buildAttributedTokens(MarkdownParser.parseInline(raw), size: size, weight: weight)
    }

    private func buildAttributedTokens(
        _ tokens: [MarkdownInlineToken],
        size: CGFloat,
        weight: Font.Weight = .regular
    ) -> AttributedString {
        var result = AttributedString()
        let baseFont = Font.system(size: size, weight: weight)

        for token in tokens {
            switch token {
            case let .plain(s):
                result.append(buildAutoLinkedPlain(s, baseFont: baseFont))

            case let .bold(s):
                var attr = AttributedString(s)
                attr.swiftUI.font = Font.system(size: size, weight: .semibold)
                result.append(attr)

            case let .italic(s):
                var attr = AttributedString(s)
                attr.swiftUI.font = Font.system(size: size, weight: weight).italic()
                result.append(attr)

            case let .boldItalic(s):
                var attr = AttributedString(s)
                attr.swiftUI.font = Font.system(size: size, weight: .semibold).italic()
                result.append(attr)

            case let .strike(s):
                var attr = AttributedString(s)
                attr.swiftUI.font = baseFont
                attr.swiftUI.foregroundColor = .secondary
                attr.swiftUI.strikethroughStyle = Text.LineStyle.single
                result.append(attr)

            case let .code(c):
                var attr = AttributedString(" \(c) ")
                attr.swiftUI.font = Font.system(size: max(11, size - 1.5), design: .monospaced)
                attr.swiftUI.backgroundColor = Color.secondary.opacity(0.14)
                result.append(attr)

            case let .math(tex):
                let pretty = LaTeXMathRenderer.formatInline(tex)
                if !pretty.isEmpty {
                    var attr = AttributedString(" \(pretty) ")
                    attr.swiftUI.font = Font.system(size: size, design: .serif).italic()
                    attr.swiftUI.foregroundColor = .accentColor
                    attr.swiftUI.backgroundColor = Color.secondary.opacity(0.10)
                    result.append(attr)
                }

            case let .link(label, url):
                let display = label.trimmingCharacters(in: .whitespaces).isEmpty ? url : label
                var attr = AttributedString(display)
                attr.swiftUI.font = Font.system(size: size, weight: .medium)
                attr.swiftUI.foregroundColor = .accentColor
                attr.swiftUI.underlineStyle = Text.LineStyle.single
                if let encodedURL = makeInternalLinkURL(rawURL: url) {
                    attr.link = encodedURL
                }
                result.append(attr)

            case .image:
                break
            }
        }
        return result
    }

    /// 在纯文本中自动高亮可点击页码引用与术语名称。
    private func buildAutoLinkedPlain(_ text: String, baseFont: Font) -> AttributedString {
        guard !text.isEmpty else { return AttributedString() }
        let enablePages = onPageTap != nil
        let enableConcepts = onConceptTap != nil && !conceptNames.isEmpty
        if !enablePages && !enableConcepts {
            var attr = AttributedString(text)
            attr.swiftUI.font = baseFont
            return attr
        }

        struct Hit {
            let range: Range<String.Index>
            let page1Based: Int?
            let concept: String?
        }

        var hits: [Hit] = []

        if enablePages {
            let pattern = #"(?:第\s*(\d{1,5})\s*页|\[?\b[pP]{1,2}\.\s*(\d{1,5})\b\]?)"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = text as NSString
                let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    guard let fullRange = Range(m.range, in: text) else { continue }
                    let g = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
                    guard g.location != NSNotFound,
                          let p = Int(ns.substring(with: g)),
                          (1...100_000).contains(p) else { continue }
                    hits.append(Hit(range: fullRange, page1Based: p, concept: nil))
                }
            }
        }

        if enableConcepts {
            let sortedTerms = Array(Set(conceptNames.filter { $0.count >= 2 }))
                .sorted { $0.count > $1.count }
            for term in sortedTerms {
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let found = text.range(of: term, range: searchStart..<text.endIndex) {
                    let overlaps = hits.contains { $0.range.lowerBound < found.upperBound && found.lowerBound < $0.range.upperBound }
                    if !overlaps {
                        hits.append(Hit(range: found, page1Based: nil, concept: term))
                    }
                    searchStart = found.upperBound
                }
            }
        }

        if hits.isEmpty {
            var attr = AttributedString(text)
            attr.swiftUI.font = baseFont
            return attr
        }

        hits.sort { $0.range.lowerBound < $1.range.lowerBound }

        var out = AttributedString()
        var cursor = text.startIndex
        for hit in hits {
            if hit.range.lowerBound < cursor { continue }
            if hit.range.lowerBound > cursor {
                var plain = AttributedString(String(text[cursor..<hit.range.lowerBound]))
                plain.swiftUI.font = baseFont
                out.append(plain)
            }
            let matchedStr = String(text[hit.range])
            var styled = AttributedString(matchedStr)
            styled.swiftUI.font = baseFont
            if let page = hit.page1Based {
                styled.swiftUI.foregroundColor = .accentColor
                styled.swiftUI.backgroundColor = Color.accentColor.opacity(0.12)
                styled.link = URL(string: "mud-internal-page://\(max(0, page - 1))")
            } else if let concept = hit.concept {
                styled.swiftUI.foregroundColor = .indigo
                styled.swiftUI.underlineStyle = Text.LineStyle.single
                styled.link = makeQueryURL(scheme: "mud-internal-concept", key: "name", value: concept)
            }
            out.append(styled)
            cursor = hit.range.upperBound
        }
        if cursor < text.endIndex {
            var tail = AttributedString(String(text[cursor..<text.endIndex]))
            tail.swiftUI.font = baseFont
            out.append(tail)
        }
        return out
    }

    // MARK: URL 路由

    private func makeQueryURL(scheme: String, key: String, value: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = scheme
        comps.host = "open"
        comps.queryItems = [URLQueryItem(name: key, value: value)]
        return comps.url
    }

    private func makeInternalLinkURL(rawURL: String) -> URL? {
        let trimmed = rawURL.trimmingCharacters(in: .whitespaces)
        if MarkdownParser.parseDocLinkPage(trimmed) != nil
            || MarkdownParser.parseChatLinkTarget(trimmed) != nil
            || MarkdownParser.parseNoteLinkID(trimmed) != nil {
            return makeQueryURL(scheme: "mud-internal-link", key: "url", value: trimmed)
        }
        return URL(string: trimmed)
    }

    private func handleOpenURL(_ url: URL) -> OpenURLAction.Result {
        switch url.scheme {
        case "mud-internal-page":
            if let host = url.host, let page0 = Int(host) {
                onPageTap?(max(0, page0))
                return .handled
            }
            return .discarded

        case "mud-internal-concept":
            if let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "name" })?.value {
                onConceptTap?(name)
                return .handled
            }
            return .discarded

        case "mud-internal-link":
            if let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value {
                dispatchMarkdownURL(raw)
                return .handled
            }
            return .discarded

        case "http", "https":
            return .systemAction

        default:
            dispatchMarkdownURL(url.absoluteString)
            return .handled
        }
    }

    private func dispatchMarkdownURL(_ rawURL: String) {
        if let page0 = MarkdownParser.parseDocLinkPage(rawURL) {
            onPageTap?(page0)
        } else if let chatTarget = MarkdownParser.parseChatLinkTarget(rawURL) {
            onChatLinkTap?(chatTarget)
        } else if let noteId = MarkdownParser.parseNoteLinkID(rawURL) {
            onNoteLinkTap?(noteId)
        }
    }
}

// MARK: - 代码块卡片视图

private struct MarkdownCodeBlockView: View {
    let lang: String
    let bodyText: String
    let fontSize: CGFloat

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "代码" : lang)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = bodyText
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) {
                Divider()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                Text(bodyText)
                    .font(.system(size: max(11, fontSize - 2), design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
        }
        .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
    }
}
