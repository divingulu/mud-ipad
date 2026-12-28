import Foundation

public struct ProtectedText: Equatable {
    public let masked: String
    public let tokens: [String]
}

/// 翻译前保护 LaTeX 数学公式（$$...$$、\[...\]、\(...\)、$...$），翻译后按编号精准还原。
public enum FormulaProtector {
    private static let formulaRegex: NSRegularExpression = {
        let pattern = #"(\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|\$(?!\s)[^$\n]+?(?<!\s)\$)"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let tokenRegex: NSRegularExpression = {
        let pattern = #"\{\{\s*M(\d+)\s*\}\}"#
        return try! NSRegularExpression(pattern: pattern, options: [])
    }()

    public static func protect(_ text: String) -> ProtectedText {
        let nsText = text as NSString
        let matches = formulaRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return ProtectedText(masked: text, tokens: [])
        }

        var tokens: [String] = []
        let output = NSMutableString()
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                output.append(nsText.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            let idx = tokens.count
            tokens.append(nsText.substring(with: m.range))
            output.append("{{M\(idx)}}")
            cursor = m.range.location + m.range.length
        }
        if cursor < nsText.length {
            output.append(nsText.substring(from: cursor))
        }
        return ProtectedText(masked: output as String, tokens: tokens)
    }

    public static func restore(_ translated: String, tokens: [String]) -> String {
        guard !tokens.isEmpty else { return translated }
        let nsText = translated as NSString
        let matches = tokenRegex.matches(in: translated, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return translated }

        let output = NSMutableString()
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                output.append(nsText.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            let numStr = nsText.substring(with: m.range(at: 1))
            if let idx = Int(numStr), idx >= 0, idx < tokens.count {
                output.append(tokens[idx])
            } else {
                output.append(nsText.substring(with: m.range))
            }
            cursor = m.range.location + m.range.length
        }
        if cursor < nsText.length {
            output.append(nsText.substring(from: cursor))
        }
        return output as String
    }
}
