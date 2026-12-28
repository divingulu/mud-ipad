import SwiftUI
import UIKit

/// 原生 Markdown 与数学符号轻量展示视图（支持标题、列表、引用、代码块独立复制及行内样式）。
public struct MarkdownView: View {
    public let text: String
    public var fontSize: CGFloat = 14
    public var onPageTap: ((Int) -> Void)?

    public init(text: String, fontSize: CGFloat = 14, onPageTap: ((Int) -> Void)? = nil) {
        self.text = text
        self.fontSize = fontSize
        self.onPageTap = onPageTap
    }

    private enum Block: Identifiable {
        case heading(id: Int, level: Int, text: String)
        case code(id: Int, lang: String, body: String)
        case quote(id: Int, text: String)
        case bullet(id: Int, text: String)
        case paragraph(id: Int, text: String)

        var id: Int {
            switch self {
            case .heading(let id, _, _), .code(let id, _, _), .quote(let id, _), .bullet(let id, _), .paragraph(let id, _):
                return id
            }
        }
    }

    public var body: some View {
        let blocks = parseBlocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                blockView(block)
            }
            let pageRefs = extractPageReferences(text)
            if !pageRefs.isEmpty, let onPageTap {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(pageRefs, id: \.self) { p in
                            Button("第 \(p) 页") {
                                onPageTap(max(0, p - 1))
                            }
                            .font(.caption.weight(.medium))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(_, let level, let content):
            let size: CGFloat = level == 1 ? fontSize + 5 : (level == 2 ? fontSize + 3 : fontSize + 1)
            inlineText(content)
                .font(.system(size: size, weight: .semibold))
                .padding(.top, 4)
        case .code(_, let lang, let body):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(lang.isEmpty ? "代码" : lang)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = body
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(body)
                        .font(.system(size: max(11, fontSize - 2), design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        case .quote(_, let content):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.6))
                    .frame(width: 3)
                inlineText(content)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)
        case .bullet(_, let content):
            HStack(alignment: .top, spacing: 6) {
                Text("•")
                    .font(.system(size: fontSize, weight: .bold))
                inlineText(content)
                    .font(.system(size: fontSize))
                    .textSelection(.enabled)
            }
        case .paragraph(_, let content):
            inlineText(content)
                .font(.system(size: fontSize))
                .textSelection(.enabled)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        let readable = prettifyMathSymbols(raw)
        if let attributed = try? AttributedString(
            markdown: readable,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(readable)
    }

    private func parseBlocks(_ source: String) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [Block] = []
        var i = 0
        var nextId = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                i += 1
                continue
            }
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(id: nextId, lang: lang, body: codeLines.joined(separator: "\n")))
                nextId += 1
                continue
            }
            if trimmed.hasPrefix("### ") {
                blocks.append(.heading(id: nextId, level: 3, text: String(trimmed.dropFirst(4))))
                nextId += 1; i += 1; continue
            }
            if trimmed.hasPrefix("## ") {
                blocks.append(.heading(id: nextId, level: 2, text: String(trimmed.dropFirst(3))))
                nextId += 1; i += 1; continue
            }
            if trimmed.hasPrefix("# ") {
                blocks.append(.heading(id: nextId, level: 1, text: String(trimmed.dropFirst(2))))
                nextId += 1; i += 1; continue
            }
            if trimmed.hasPrefix("> ") {
                blocks.append(.quote(id: nextId, text: String(trimmed.dropFirst(2))))
                nextId += 1; i += 1; continue
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(.bullet(id: nextId, text: String(trimmed.dropFirst(2))))
                nextId += 1; i += 1; continue
            }
            var paraLines = [line]
            i += 1
            while i < lines.count {
                let nextTrim = lines[i].trimmingCharacters(in: .whitespaces)
                if nextTrim.isEmpty || nextTrim.hasPrefix("#") || nextTrim.hasPrefix("```")
                    || nextTrim.hasPrefix("> ") || nextTrim.hasPrefix("- ") || nextTrim.hasPrefix("* ") {
                    break
                }
                paraLines.append(lines[i])
                i += 1
            }
            blocks.append(.paragraph(id: nextId, text: paraLines.joined(separator: "\n")))
            nextId += 1
        }
        return blocks
    }

    private func prettifyMathSymbols(_ s: String) -> String {
        let pairs: [(String, String)] = [
            ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
            ("\\epsilon", "ε"), ("\\theta", "θ"), ("\\lambda", "λ"), ("\\mu", "μ"),
            ("\\pi", "π"), ("\\sigma", "σ"), ("\\phi", "φ"), ("\\omega", "ω"),
            ("\\Delta", "Δ"), ("\\Sigma", "Σ"), ("\\Omega", "Ω"), ("\\infty", "∞"),
            ("\\leq", "≤"), ("\\geq", "≥"), ("\\neq", "≠"), ("\\approx", "≈"),
            ("\\times", "×"), ("\\cdot", "·"), ("\\pm", "±"), ("\\rightarrow", "→"),
            ("\\to", "→"), ("\\Rightarrow", "⇒"), ("\\in", "∈"), ("\\subset", "⊂"),
            ("\\forall", "∀"), ("\\exists", "∃"), ("\\partial", "∂"), ("\\nabla", "∇"),
            ("\\sum", "∑"), ("\\int", "∫"), ("\\sqrt", "√"),
        ]
        var result = s
        for (k, v) in pairs where result.contains(k) {
            result = result.replacingOccurrences(of: k, with: v)
        }
        return result
    }

    private func extractPageReferences(_ s: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"第\s*(\d{1,4})\s*页"#) else { return [] }
        let ns = s as NSString
        let matches = regex.matches(in: s, range: NSRange(location: 0, length: ns.length))
        var pages: [Int] = []
        var seen = Set<Int>()
        for m in matches {
            if let p = Int(ns.substring(with: m.range(at: 1))), p > 0, seen.insert(p).inserted {
                pages.append(p)
                if pages.count >= 8 { break }
            }
        }
        return pages
    }
}
