import SwiftUI
import UIKit
import WebKit

// MARK: - LaTeX 数学公式 AST

public enum MathClass: Equatable, Sendable {
    case ord
    case bin
    case rel
    case punct
    case open
    case close
}

public enum MathFont: Equatable, Sendable {
    case roman
    case italic
    case bold
    case boldItalic
    case monospace
}

public enum MathAccent: Equatable, Sendable {
    case hat
    case check
    case tilde
    case bar
    case underline
    case vec
    case leftArrow
    case dot
    case ddot
    case overBrace
    case underBrace
}

public struct MathArrow: Equatable, Sendable {
    public let left: Bool
    public let right: Bool
    public let double: Bool
    public let bar: Bool

    public init(left: Bool, right: Bool, double: Bool = false, bar: Bool = false) {
        self.left = left
        self.right = right
        self.double = double
        self.bar = bar
    }
}

public struct MathGrid: Equatable, Sendable {
    public let rows: [[MathNode]]
    public let align: [Character]
    public let left: String
    public let right: String
    public let display: Bool
    public let wideGap: Bool

    public init(
        rows: [[MathNode]],
        align: [Character] = [],
        left: String = "",
        right: String = "",
        display: Bool = false,
        wideGap: Bool = true
    ) {
        self.rows = rows
        self.align = align
        self.left = left
        self.right = right
        self.display = display
        self.wideGap = wideGap
    }
}

public indirect enum MathNode: Equatable, Sendable {
    case sym(String, MathClass, MathFont)
    case row([MathNode])
    case frac(num: MathNode, den: MathNode, hasLine: Bool, forceDisplay: Bool?)
    case sqrt(deg: MathNode?, inner: MathNode)
    case scripts(base: MathNode, sup: MathNode?, sub: MathNode?)
    case op(symbol: String, big: Bool, limits: Bool?)
    case fenced(left: String, inner: MathNode, right: String)
    case accent(MathAccent, MathNode)
    case stack(base: MathNode, above: MathNode?, below: MathNode?)
    case xArrow(MathArrow, above: MathNode, below: MathNode?)
    case space(CGFloat)
    case grid(MathGrid)
    case style(display: Bool, inner: MathNode)
    case boxed(MathNode)
    case error(String)
}

// MARK: - LaTeX 数学公式解析器

public enum LaTeXMathParser {
    public static func parse(_ input: String) -> MathNode {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .row([]) }
        var state = ParserState(trimmed)
        let nodes = state.parseSequence(stopAt: [])
        return collapseRow(nodes)
    }

    private static func collapseRow(_ nodes: [MathNode]) -> MathNode {
        if nodes.count == 1 { return nodes[0] }
        return .row(nodes)
    }

    // 100+ 希腊字母、数学运算符、关系符、箭头、微积分/求和/集合符号表
    public static let symbolTable: [String: (String, MathClass)] = [
        // 小写希腊字母 (24 + 变体 = 31)
        "alpha": ("α", .ord), "beta": ("β", .ord), "gamma": ("γ", .ord), "delta": ("δ", .ord),
        "epsilon": ("ϵ", .ord), "varepsilon": ("ε", .ord), "zeta": ("ζ", .ord), "eta": ("η", .ord),
        "theta": ("θ", .ord), "vartheta": ("ϑ", .ord), "iota": ("ι", .ord), "kappa": ("κ", .ord),
        "varkappa": ("ϰ", .ord), "lambda": ("λ", .ord), "mu": ("μ", .ord), "nu": ("ν", .ord),
        "xi": ("ξ", .ord), "omicron": ("ο", .ord), "pi": ("π", .ord), "varpi": ("ϖ", .ord),
        "rho": ("ρ", .ord), "varrho": ("ϱ", .ord), "sigma": ("σ", .ord), "varsigma": ("ς", .ord),
        "tau": ("τ", .ord), "upsilon": ("υ", .ord), "phi": ("ϕ", .ord), "varphi": ("φ", .ord),
        "chi": ("χ", .ord), "psi": ("ψ", .ord), "omega": ("ω", .ord),

        // 大写希腊字母 (11)
        "Gamma": ("Γ", .ord), "Delta": ("Δ", .ord), "Theta": ("Θ", .ord), "Lambda": ("Λ", .ord),
        "Xi": ("Ξ", .ord), "Pi": ("Π", .ord), "Sigma": ("Σ", .ord), "Upsilon": ("Υ", .ord),
        "Phi": ("Φ", .ord), "Psi": ("Ψ", .ord), "Omega": ("Ω", .ord),

        // 二元运算符 (24)
        "pm": ("±", .bin), "mp": ("∓", .bin), "times": ("×", .bin), "div": ("÷", .bin),
        "cdot": ("·", .bin), "ast": ("∗", .bin), "star": ("⋆", .bin), "circ": ("∘", .bin),
        "bullet": ("•", .bin), "oplus": ("⊕", .bin), "ominus": ("⊖", .bin), "otimes": ("⊗", .bin),
        "oslash": ("⊘", .bin), "odot": ("⊙", .bin), "dagger": ("†", .bin), "ddagger": ("‡", .bin),
        "cap": ("∩", .bin), "cup": ("∪", .bin), "uplus": ("⊎", .bin), "sqcap": ("⊓", .bin),
        "sqcup": ("⊔", .bin), "vee": ("∨", .bin), "lor": ("∨", .bin), "wedge": ("∧", .bin),
        "land": ("∧", .bin), "setminus": ("∖", .bin), "wr": ("≀", .bin), "diamond": ("⋄", .bin),
        "triangleleft": ("◁", .bin), "triangleright": ("▷", .bin), "amalg": ("⨿", .bin),

        // 关系符 (34)
        "leq": ("≤", .rel), "le": ("≤", .rel), "geq": ("≥", .rel), "ge": ("≥", .rel),
        "neq": ("≠", .rel), "ne": ("≠", .rel), "equiv": ("≡", .rel), "approx": ("≈", .rel),
        "cong": ("≅", .rel), "sim": ("∼", .rel), "simeq": ("≃", .rel), "asymp": ("≍", .rel),
        "propto": ("∝", .rel), "ll": ("≪", .rel), "gg": ("≫", .rel), "prec": ("≺", .rel),
        "succ": ("≻", .rel), "preceq": ("⪯", .rel), "succeq": ("⪰", .rel), "doteq": ("≐", .rel),
        "models": ("⊨", .rel), "vdash": ("⊢", .rel), "dashv": ("⊣", .rel), "perp": ("⊥", .rel),
        "parallel": ("∥", .rel), "mid": ("∣", .rel), "nmid": ("∤", .rel),
        "in": ("∈", .rel), "notin": ("∉", .rel), "ni": ("∋", .rel), "owns": ("∋", .rel),
        "subset": ("⊂", .rel), "supset": ("⊃", .rel), "subseteq": ("⊆", .rel), "supseteq": ("⊇", .rel),
        "nsubseteq": ("⊈", .rel), "nsupseteq": ("⊉", .rel), "subsetneq": ("⊊", .rel), "supsetneq": ("⊋", .rel),
        "sqsubset": ("⊏", .rel), "sqsupset": ("⊐", .rel), "sqsubseteq": ("⊑", .rel), "sqsupseteq": ("⊒", .rel),
        "triangleq": ("≜", .rel), "coloneqq": ("≔", .rel),

        // 箭头 (24)
        "to": ("→", .rel), "rightarrow": ("→", .rel), "leftarrow": ("←", .rel), "gets": ("←", .rel),
        "leftrightarrow": ("↔", .rel), "uparrow": ("↑", .rel), "downarrow": ("↓", .rel), "updownarrow": ("↕", .rel),
        "Rightarrow": ("⇒", .rel), "Leftarrow": ("⇐", .rel), "Leftrightarrow": ("⇔", .rel),
        "Uparrow": ("⇑", .rel), "Downarrow": ("⇓", .rel), "Updownarrow": ("⇕", .rel),
        "mapsto": ("↦", .rel), "longmapsto": ("⟼", .rel), "longrightarrow": ("⟶", .rel),
        "longleftarrow": ("⟵", .rel), "longleftrightarrow": ("⟷", .rel),
        "Longrightarrow": ("⟹", .rel), "Longleftarrow": ("⟸", .rel), "Longleftrightarrow": ("⟺", .rel),
        "iff": ("⟺", .rel), "implies": ("⟹", .rel), "impliedby": ("⟸", .rel),
        "hookrightarrow": ("↪", .rel), "hookleftarrow": ("↩", .rel), "rightharpoonup": ("⇀", .rel),
        "nearrow": ("↗", .rel), "searrow": ("↘", .rel), "swarrow": ("↙", .rel), "nwarrow": ("↖", .rel),

        // 微积分、逻辑、集合与杂项符号 (34)
        "infty": ("∞", .ord), "partial": ("∂", .ord), "nabla": ("∇", .ord),
        "forall": ("∀", .ord), "exists": ("∃", .ord), "nexists": ("∄", .ord),
        "neg": ("¬", .ord), "lnot": ("¬", .ord), "emptyset": ("∅", .ord), "varnothing": ("∅", .ord),
        "aleph": ("ℵ", .ord), "hbar": ("ℏ", .ord), "ell": ("ℓ", .ord), "wp": ("℘", .ord),
        "Re": ("ℜ", .ord), "Im": ("ℑ", .ord), "angle": ("∠", .ord), "measuredangle": ("∡", .ord),
        "triangle": ("△", .ord), "square": ("□", .ord), "blacksquare": ("■", .ord), "qed": ("∎", .ord),
        "prime": ("′", .ord), "degree": ("°", .ord), "bot": ("⊥", .ord), "top": ("⊤", .ord),
        "surd": ("√", .ord), "flat": ("♭", .ord), "natural": ("♮", .ord), "sharp": ("♯", .ord),
        "clubsuit": ("♣", .ord), "diamondsuit": ("♦", .ord), "heartsuit": ("♥", .ord), "spadesuit": ("♠", .ord),
        "dots": ("…", .ord), "ldots": ("…", .ord), "cdots": ("⋯", .ord), "vdots": ("⋮", .ord), "ddots": ("⋱", .ord),
        "because": ("∵", .rel), "therefore": ("∴", .rel), "colon": (":", .punct),
        "langle": ("⟨", .open), "rangle": ("⟩", .close), "lfloor": ("⌊", .open), "rfloor": ("⌋", .close),
        "lceil": ("⌈", .open), "rceil": ("⌉", .close), "vert": ("|", .ord), "Vert": ("‖", .ord),
        "lbrace": ("{", .open), "rbrace": ("}", .close), "backslash": ("\\", .ord),

        // 常用黑板粗体简写
        "R": ("ℝ", .ord), "N": ("ℕ", .ord), "Z": ("ℤ", .ord), "Q": ("ℚ", .ord), "C": ("ℂ", .ord),
    ]

    // 大运算符（支持上下限堆叠）
    private static let bigOperators: [String: (String, Bool?)] = [
        "sum": ("∑", nil),
        "prod": ("∏", nil),
        "coprod": ("∐", nil),
        "int": ("∫", false),
        "iint": ("∬", false),
        "iiint": ("∭", false),
        "oint": ("∮", false),
        "bigcup": ("⋃", nil),
        "bigcap": ("⋂", nil),
        "bigoplus": ("⨁", nil),
        "bigotimes": ("⨂", nil),
        "bigvee": ("⋁", nil),
        "bigwedge": ("⋀", nil),
        "biguplus": ("⨄", nil),
        "bigsqcup": ("⨆", nil),
    ]

    // 具名算子（正体）
    private static let namedOperators: [String: Bool?] = [
        "lim": nil, "limsup": nil, "liminf": nil, "sup": nil, "inf": nil,
        "max": nil, "min": nil, "argmax": nil, "argmin": nil, "det": nil,
        "sin": false, "cos": false, "tan": false, "cot": false, "sec": false, "csc": false,
        "arcsin": false, "arccos": false, "arctan": false,
        "sinh": false, "cosh": false, "tanh": false, "coth": false,
        "exp": false, "log": false, "ln": false, "lg": false,
        "gcd": false, "lcm": false, "deg": false, "dim": false, "hom": false,
        "ker": false, "Pr": nil, "mod": false, "bmod": false, "pmod": false,
        "tr": false, "rank": false, "span": false, "Var": false, "Cov": false, "E": false,
    ]

    private static let blackboardMap: [Character: String] = [
        "A": "𝔸", "B": "𝔹", "C": "ℂ", "D": "𝔻", "E": "𝔼", "F": "𝔽", "G": "𝔾",
        "H": "ℍ", "I": "𝕀", "J": "𝕁", "K": "𝕂", "L": "𝕃", "M": "𝕄", "N": "ℕ",
        "O": "𝕆", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "S": "𝕊", "T": "𝕋", "U": "𝕌",
        "V": "𝕍", "W": "𝕎", "X": "𝕏", "Y": "𝕐", "Z": "ℤ", "1": "𝟙",
    ]

    private static let calligraphicMap: [Character: String] = [
        "A": "𝒜", "B": "ℬ", "C": "𝒞", "D": "𝒟", "E": "ℰ", "F": "ℱ", "G": "𝒢",
        "H": "ℋ", "I": "ℐ", "J": "𝒥", "K": "𝒦", "L": "ℒ", "M": "ℳ", "N": "𝒩",
        "O": "𝒪", "P": "𝒫", "Q": "𝒬", "R": "ℛ", "S": "𝒮", "T": "𝒯", "U": "𝒰",
        "V": "𝒱", "W": "𝒲", "X": "𝒳", "Y": "𝒴", "Z": "𝒵",
    ]

    private struct ParserState {
        let chars: [Character]
        var idx: Int = 0

        init(_ s: String) {
            self.chars = Array(s)
        }

        var isAtEnd: Bool { idx >= chars.count }

        func peek(_ offset: Int = 0) -> Character? {
            let p = idx + offset
            return p >= 0 && p < chars.count ? chars[p] : nil
        }

        mutating func advance() -> Character? {
            guard idx < chars.count else { return nil }
            let ch = chars[idx]
            idx += 1
            return ch
        }

        mutating func skipWhitespace() {
            while let ch = peek(), ch.isWhitespace {
                idx += 1
            }
        }

        func startsWith(_ s: String) -> Bool {
            let arr = Array(s)
            guard idx + arr.count <= chars.count else { return false }
            for k in 0..<arr.count {
                if chars[idx + k] != arr[k] { return false }
            }
            return true
        }

        mutating func parseSequence(stopAt: Set<String>) -> [MathNode] {
            var out: [MathNode] = []
            while !isAtEnd {
                skipWhitespace()
                if isAtEnd { break }

                var matchedStop = false
                for token in stopAt where startsWith(token) {
                    matchedStop = true
                    break
                }
                if matchedStop { break }

                if peek() == "}" { break }

                let before = idx
                guard var atom = parseAtom() else {
                    if idx == before { _ = advance() }
                    continue
                }

                // 挂载连续的上下标 ^ 和 _
                var sup: MathNode?
                var sub: MathNode?
                var sawLimitsOverride: Bool?
                while !isAtEnd {
                    skipWhitespace()
                    if startsWith("\\limits") {
                        idx += 7
                        sawLimitsOverride = true
                        continue
                    }
                    if startsWith("\\nolimits") {
                        idx += 9
                        sawLimitsOverride = false
                        continue
                    }
                    if peek() == "^" {
                        idx += 1
                        sup = parseGroupOrAtom()
                    } else if peek() == "_" {
                        idx += 1
                        sub = parseGroupOrAtom()
                    } else if peek() == "'" {
                        var primes = ""
                        while peek() == "'" {
                            primes.append("′")
                            idx += 1
                        }
                        let primeNode = MathNode.sym(primes, .ord, .roman)
                        if let existing = sup {
                            sup = .row([existing, primeNode])
                        } else {
                            sup = primeNode
                        }
                    } else {
                        break
                    }
                }

                if let override = sawLimitsOverride, case let .op(sym, big, _) = atom {
                    atom = .op(symbol: sym, big: big, limits: override)
                }

                if sup != nil || sub != nil {
                    out.append(.scripts(base: atom, sup: sup, sub: sub))
                } else {
                    out.append(atom)
                }
            }
            return out
        }

        mutating func parseGroupOrAtom() -> MathNode {
            skipWhitespace()
            if peek() == "{" {
                idx += 1
                let inner = parseSequence(stopAt: [])
                if peek() == "}" { idx += 1 }
                return LaTeXMathParser.collapseRow(inner)
            }
            return parseAtom() ?? .row([])
        }

        mutating func parseOptionalBracket() -> MathNode? {
            skipWhitespace()
            guard peek() == "[" else { return nil }
            idx += 1
            let inner = parseSequence(stopAt: ["]"])
            if peek() == "]" { idx += 1 }
            return LaTeXMathParser.collapseRow(inner)
        }

        mutating func parseRawGroupText() -> String {
            skipWhitespace()
            guard peek() == "{" else {
                if let ch = advance() { return String(ch) }
                return ""
            }
            idx += 1
            var depth = 1
            var result = ""
            while let ch = advance() {
                if ch == "{" {
                    depth += 1
                    result.append(ch)
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 { break }
                    result.append(ch)
                } else {
                    result.append(ch)
                }
            }
            return result
        }

        mutating func parseDelimiter() -> String {
            skipWhitespace()
            guard let ch = peek() else { return "" }
            if ch == "\\" {
                idx += 1
                let cmd = readCommandName()
                switch cmd {
                case "{", "lbrace": return "{"
                case "}", "rbrace": return "}"
                case "|", "Vert": return "‖"
                case "vert": return "|"
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                case "backslash": return "\\"
                default: return cmd
                }
            }
            idx += 1
            return ch == "." ? "." : String(ch)
        }

        mutating func readCommandName() -> String {
            guard let first = peek() else { return "" }
            if !first.isLetter {
                idx += 1
                return String(first)
            }
            var name = ""
            while let ch = peek(), ch.isLetter {
                name.append(ch)
                idx += 1
            }
            if peek() == "*" {
                name.append("*")
                idx += 1
            }
            return name
        }

        mutating func parseAtom() -> MathNode? {
            skipWhitespace()
            guard let ch = peek() else { return nil }

            if ch == "{" {
                idx += 1
                let inner = parseSequence(stopAt: [])
                if peek() == "}" { idx += 1 }
                return LaTeXMathParser.collapseRow(inner)
            }

            if ch == "\\" {
                idx += 1
                let cmd = readCommandName()
                return parseCommand(cmd)
            }

            idx += 1
            switch ch {
            case "+", "-":
                return .sym(ch == "-" ? "−" : "+", .bin, .roman)
            case "*", "/":
                return .sym(String(ch), .bin, .roman)
            case "=", "<", ">":
                return .sym(String(ch), .rel, .roman)
            case ",", ";", ":":
                return .sym(String(ch), .punct, .roman)
            case "(", "[":
                return .sym(String(ch), .open, .roman)
            case ")", "]":
                return .sym(String(ch), .close, .roman)
            case "|":
                return .sym("|", .ord, .roman)
            default:
                if ch.isLetter && ch.isASCII {
                    return .sym(String(ch), .ord, .italic)
                }
                return .sym(String(ch), .ord, .roman)
            }
        }

        mutating func parseCommand(_ cmd: String) -> MathNode {
            switch cmd {
            // 转义字面量
            case "{": return .sym("{", .open, .roman)
            case "}": return .sym("}", .close, .roman)
            case "%", "$", "&", "#", "_": return .sym(cmd, .ord, .roman)
            case "|": return .sym("‖", .ord, .roman)
            case "\\": return .space(6)
            case " ", "~": return .space(4)
            case ",": return .space(3)
            case ":", ";": return .space(4.5)
            case "!": return .space(0)
            case "quad": return .space(10)
            case "qquad": return .space(18)

            // 分式与二项式
            case "frac", "dfrac", "tfrac", "cfrac":
                let num = parseGroupOrAtom()
                let den = parseGroupOrAtom()
                let forceDisplay: Bool? = cmd == "dfrac" ? true : (cmd == "tfrac" ? false : nil)
                return .frac(num: num, den: den, hasLine: true, forceDisplay: forceDisplay)
            case "binom", "dbinom", "tbinom":
                let num = parseGroupOrAtom()
                let den = parseGroupOrAtom()
                return .frac(num: num, den: den, hasLine: false, forceDisplay: nil)

            // 根号
            case "sqrt":
                let deg = parseOptionalBracket()
                let inner = parseGroupOrAtom()
                return .sqrt(deg: deg, inner: inner)

            // 定界符 \left ... \right
            case "left":
                let leftDelim = parseDelimiter()
                let inner = parseSequence(stopAt: ["\\right"])
                var rightDelim = "."
                if startsWith("\\right") {
                    idx += 6
                    rightDelim = parseDelimiter()
                }
                return .fenced(left: leftDelim, inner: LaTeXMathParser.collapseRow(inner), right: rightDelim)
            case "right":
                return .row([])
            case "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr":
                let d = parseDelimiter()
                return .sym(d == "." ? "" : d, .ord, .roman)

            // 修饰符
            case "hat", "widehat": return .accent(.hat, parseGroupOrAtom())
            case "check": return .accent(.check, parseGroupOrAtom())
            case "tilde", "widetilde": return .accent(.tilde, parseGroupOrAtom())
            case "bar", "overline": return .accent(.bar, parseGroupOrAtom())
            case "underline": return .accent(.underline, parseGroupOrAtom())
            case "vec", "overrightarrow": return .accent(.vec, parseGroupOrAtom())
            case "overleftarrow": return .accent(.leftArrow, parseGroupOrAtom())
            case "dot": return .accent(.dot, parseGroupOrAtom())
            case "ddot": return .accent(.ddot, parseGroupOrAtom())
            case "overbrace": return .accent(.overBrace, parseGroupOrAtom())
            case "underbrace": return .accent(.underBrace, parseGroupOrAtom())

            // 上下堆叠与带文字箭头
            case "overset":
                let above = parseGroupOrAtom()
                let base = parseGroupOrAtom()
                return .stack(base: base, above: above, below: nil)
            case "underset":
                let below = parseGroupOrAtom()
                let base = parseGroupOrAtom()
                return .stack(base: base, above: nil, below: below)
            case "xrightarrow":
                let below = parseOptionalBracket()
                let above = parseGroupOrAtom()
                return .xArrow(MathArrow(left: false, right: true), above: above, below: below)
            case "xleftarrow":
                let below = parseOptionalBracket()
                let above = parseGroupOrAtom()
                return .xArrow(MathArrow(left: true, right: false), above: above, below: below)
            case "xRightarrow":
                let below = parseOptionalBracket()
                let above = parseGroupOrAtom()
                return .xArrow(MathArrow(left: false, right: true, double: true), above: above, below: below)

            // 样式与字体
            case "displaystyle":
                return .style(display: true, inner: LaTeXMathParser.collapseRow(parseSequence(stopAt: [])))
            case "textstyle", "scriptstyle":
                return .style(display: false, inner: LaTeXMathParser.collapseRow(parseSequence(stopAt: [])))
            case "boxed":
                return .boxed(parseGroupOrAtom())
            case "text", "textrm", "mathrm", "operatorname", "mbox":
                let txt = parseRawGroupText()
                return .sym(txt, .ord, .roman)
            case "textbf", "mathbf", "boldsymbol", "bm":
                let txt = parseRawGroupText()
                return .sym(resolveSymbolsInText(txt), .ord, .bold)
            case "textit", "mathit":
                let txt = parseRawGroupText()
                return .sym(txt, .ord, .italic)
            case "texttt", "mathtt":
                let txt = parseRawGroupText()
                return .sym(txt, .ord, .monospace)
            case "mathbb":
                let txt = parseRawGroupText()
                let mapped = txt.map { LaTeXMathParser.blackboardMap[$0] ?? String($0) }.joined()
                return .sym(mapped, .ord, .roman)
            case "mathcal", "mathscr":
                let txt = parseRawGroupText()
                let mapped = txt.map { LaTeXMathParser.calligraphicMap[$0] ?? String($0) }.joined()
                return .sym(mapped, .ord, .roman)
            case "color", "textcolor":
                _ = parseRawGroupText()
                return cmd == "textcolor" ? parseGroupOrAtom() : .row([])
            case "phantom":
                _ = parseGroupOrAtom()
                return .space(6)
            case "not":
                let next = parseAtom()
                if case let .sym(s, cls, fnt) = next {
                    switch s {
                    case "=": return .sym("≠", cls, fnt)
                    case "∈": return .sym("∉", cls, fnt)
                    case "⊂": return .sym("⊄", cls, fnt)
                    case "≡": return .sym("≢", cls, fnt)
                    default: return .sym(s + "\u{0338}", cls, fnt)
                    }
                }
                return .sym("̸", .ord, .roman)

            // 环境 \begin{...} ... \end{...}
            case "begin":
                let envName = parseRawGroupText().trimmingCharacters(in: .whitespaces)
                return parseEnvironment(envName)
            case "end":
                _ = parseRawGroupText()
                return .row([])

            default:
                if let (sym, limits) = LaTeXMathParser.bigOperators[cmd] {
                    return .op(symbol: sym, big: true, limits: limits)
                }
                if let limits = LaTeXMathParser.namedOperators[cmd] {
                    return .op(symbol: cmd, big: false, limits: limits)
                }
                if let (sym, cls) = LaTeXMathParser.symbolTable[cmd] {
                    return .sym(sym, cls, .roman)
                }
                // 未识别命令安全保留可读文本
                return .sym(cmd.isEmpty ? "\\" : cmd, .ord, .roman)
            }
        }

        private func resolveSymbolsInText(_ raw: String) -> String {
            if raw.hasPrefix("\\") {
                let key = String(raw.dropFirst()).trimmingCharacters(in: .whitespaces)
                if let (sym, _) = LaTeXMathParser.symbolTable[key] {
                    return sym
                }
            }
            return raw
        }

        mutating func parseEnvironment(_ envName: String) -> MathNode {
            // array 可选列对齐参数 {lcc}
            var alignSpec: [Character] = []
            if envName == "array" {
                let spec = parseRawGroupText()
                alignSpec = spec.filter { $0 == "l" || $0 == "c" || $0 == "r" }
            }

            let endToken = "\\end{\(envName)}"
            var rows: [[MathNode]] = []
            var currentRow: [MathNode] = []

            while !isAtEnd {
                skipWhitespace()
                if startsWith(endToken) {
                    idx += endToken.count
                    break
                }
                let cellNodes = parseSequence(stopAt: ["&", "\\\\", endToken])
                currentRow.append(LaTeXMathParser.collapseRow(cellNodes))

                skipWhitespace()
                if startsWith("&") {
                    idx += 1
                    continue
                } else if startsWith("\\\\") {
                    idx += 2
                    // 可选行间距 \\[4pt]
                    if peek() == "[" {
                        while let c = advance(), c != "]" {}
                    }
                    rows.append(currentRow)
                    currentRow = []
                    continue
                } else if startsWith(endToken) {
                    idx += endToken.count
                    break
                } else {
                    break
                }
            }

            if !currentRow.isEmpty {
                // 避免末尾多余空行
                let isOnlyEmpty = currentRow.count == 1 && currentRow[0] == .row([])
                if !isOnlyEmpty || rows.isEmpty {
                    rows.append(currentRow)
                }
            }

            let left: String
            let right: String
            let defaultAlign: [Character]
            let isDisplay: Bool

            switch envName {
            case "pmatrix":
                left = "("; right = ")"; defaultAlign = ["c"]; isDisplay = false
            case "bmatrix":
                left = "["; right = "]"; defaultAlign = ["c"]; isDisplay = false
            case "Bmatrix":
                left = "{"; right = "}"; defaultAlign = ["c"]; isDisplay = false
            case "vmatrix":
                left = "|"; right = "|"; defaultAlign = ["c"]; isDisplay = false
            case "Vmatrix":
                left = "‖"; right = "‖"; defaultAlign = ["c"]; isDisplay = false
            case "cases":
                left = "{"; right = ""; defaultAlign = ["l", "l"]; isDisplay = false
            case "aligned", "align", "align*", "split":
                left = ""; right = ""; defaultAlign = ["r", "l"]; isDisplay = true
            case "gathered", "gather", "gather*":
                left = ""; right = ""; defaultAlign = ["c"]; isDisplay = true
            default:
                left = ""; right = ""; defaultAlign = alignSpec.isEmpty ? ["c"] : alignSpec; isDisplay = false
            }

            return .grid(MathGrid(
                rows: rows,
                align: alignSpec.isEmpty ? defaultAlign : alignSpec,
                left: left,
                right: right,
                display: isDisplay,
                wideGap: envName != "aligned" && envName != "align" && envName != "align*"
            ))
        }
    }
}

// MARK: - 行内公式 Unicode 转换器

public enum LaTeXMathRenderer {
    public static func formatInline(_ tex: String) -> String {
        let trimmed = tex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let tree = LaTeXMathParser.parse(trimmed)
        let rendered = nodeToUnicode(tree)
        let compact = rendered
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return compact.isEmpty ? trimmed : compact
    }

    public static func nodeToUnicode(_ node: MathNode) -> String {
        switch node {
        case let .sym(s, cls, _):
            switch cls {
            case .bin, .rel: return " \(s) "
            case .punct: return "\(s) "
            default: return s
            }
        case let .row(nodes):
            return nodes.map { nodeToUnicode($0) }.joined()
        case let .frac(num, den, hasLine, _):
            let a = nodeToUnicode(num).trimmingCharacters(in: .whitespaces)
            let b = nodeToUnicode(den).trimmingCharacters(in: .whitespaces)
            if hasLine {
                let lhs = (a.count > 1 && a.contains(" ")) ? "(\(a))" : a
                let rhs = (b.count > 1 && b.contains(" ")) ? "(\(b))" : b
                return "\(lhs)/\(rhs)"
            } else {
                return "C(\(a), \(b))"
            }
        case let .sqrt(deg, inner):
            let body = nodeToUnicode(inner).trimmingCharacters(in: .whitespaces)
            let prefix: String
            if let deg {
                let ds = nodeToUnicode(deg).trimmingCharacters(in: .whitespaces)
                prefix = convertScriptUnicode(ds, sup: true) ?? "^(\(ds))"
            } else {
                prefix = ""
            }
            return body.count <= 1 ? "\(prefix)√\(body)" : "\(prefix)√(\(body))"
        case let .scripts(base, sup, sub):
            var out = nodeToUnicode(base)
            if let sub {
                let s = nodeToUnicode(sub).trimmingCharacters(in: .whitespaces)
                if let u = convertScriptUnicode(s, sup: false) {
                    out += u
                } else {
                    out += s.count == 1 ? "_\(s)" : "_(\(s))"
                }
            }
            if let sup {
                let s = nodeToUnicode(sup).trimmingCharacters(in: .whitespaces)
                if let u = convertScriptUnicode(s, sup: true) {
                    out += u
                } else {
                    out += s.count == 1 ? "^\(s)" : "^(\(s))"
                }
            }
            return out
        case let .op(sym, _, _):
            return "\(sym) "
        case let .fenced(l, inner, r):
            let left = l == "." ? "" : l
            let right = r == "." ? "" : r
            return "\(left)\(nodeToUnicode(inner).trimmingCharacters(in: .whitespaces))\(right)"
        case let .accent(acc, inner):
            let s = nodeToUnicode(inner).trimmingCharacters(in: .whitespaces)
            let comb = accentCombining(acc)
            if !comb.isEmpty && s.count == 1 {
                return s + comb
            }
            return s
        case let .stack(base, above, below):
            var out = nodeToUnicode(base)
            if let below { out += "_(\(nodeToUnicode(below).trimmingCharacters(in: .whitespaces)))" }
            if let above { out += "^(\(nodeToUnicode(above).trimmingCharacters(in: .whitespaces)))" }
            return out
        case let .xArrow(arrow, above, below):
            let g = arrowGlyph(arrow)
            let a = nodeToUnicode(above).trimmingCharacters(in: .whitespaces)
            if let below {
                let b = nodeToUnicode(below).trimmingCharacters(in: .whitespaces)
                return " \(g)[\(a) / \(b)] "
            }
            return a.isEmpty ? " \(g) " : " \(g)[\(a)] "
        case .space:
            return " "
        case let .grid(grid):
            let rows = grid.rows.map { row in
                row.map { nodeToUnicode($0).trimmingCharacters(in: .whitespaces) }.joined(separator: "  ")
            }
            return "\(grid.left)\(rows.joined(separator: " ; "))\(grid.right)"
        case let .style(_, inner), let .boxed(inner):
            return nodeToUnicode(inner)
        case let .error(raw):
            return raw
        }
    }

    public static func convertScriptUnicode(_ s: String, sup: Bool) -> String? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var out = ""
        for ch in trimmed {
            guard let mapped = sup ? toSupChar(ch) : toSubChar(ch) else { return nil }
            out.append(mapped)
        }
        return out
    }

    private static func toSupChar(_ c: Character) -> Character? {
        switch c {
        case "0": return "⁰"
        case "1": return "¹"
        case "2": return "²"
        case "3": return "³"
        case "4": return "⁴"
        case "5": return "⁵"
        case "6": return "⁶"
        case "7": return "⁷"
        case "8": return "⁸"
        case "9": return "⁹"
        case "+": return "⁺"
        case "-", "−": return "⁻"
        case "=": return "⁼"
        case "(": return "⁽"
        case ")": return "⁾"
        case "n": return "ⁿ"
        case "i": return "ⁱ"
        case "T": return "ᵀ"
        case "k": return "ᵏ"
        case "m": return "ᵐ"
        case "x": return "ˣ"
        default: return nil
        }
    }

    private static func toSubChar(_ c: Character) -> Character? {
        switch c {
        case "0": return "₀"
        case "1": return "₁"
        case "2": return "₂"
        case "3": return "₃"
        case "4": return "₄"
        case "5": return "₅"
        case "6": return "₆"
        case "7": return "₇"
        case "8": return "₈"
        case "9": return "₉"
        case "+": return "₊"
        case "-", "−": return "₋"
        case "=": return "₌"
        case "(": return "₍"
        case ")": return "₎"
        case "a": return "ₐ"
        case "e": return "ₑ"
        case "i": return "ᵢ"
        case "j": return "ⱼ"
        case "k": return "ₖ"
        case "m": return "ₘ"
        case "n": return "ₙ"
        case "o": return "ₒ"
        case "p": return "ₚ"
        case "r": return "ᵣ"
        case "s": return "ₛ"
        case "t": return "ₜ"
        case "u": return "ᵤ"
        case "v": return "ᵥ"
        case "x": return "ₓ"
        default: return nil
        }
    }

    private static func accentCombining(_ a: MathAccent) -> String {
        switch a {
        case .hat: return "\u{0302}"
        case .check: return "\u{030C}"
        case .tilde: return "\u{0303}"
        case .bar: return "\u{0304}"
        case .underline: return "\u{0332}"
        case .vec: return "\u{20D7}"
        case .leftArrow: return "\u{20D6}"
        case .dot: return "\u{0307}"
        case .ddot: return "\u{0308}"
        case .overBrace, .underBrace: return ""
        }
    }

    static func arrowGlyph(_ a: MathArrow) -> String {
        switch (a.left, a.right, a.double, a.bar) {
        case (false, true, false, true): return "↦"
        case (false, true, true, _): return "⇒"
        case (false, true, false, false): return "→"
        case (true, false, true, _): return "⇐"
        case (true, false, false, _): return "←"
        case (true, true, true, _): return "⇔"
        case (true, true, false, _): return "↔"
        default: return "→"
        }
    }
}

// MARK: - 原生 SwiftUI 块级数学公式视图

public struct MathBlockView: View {
    public let tex: String
    public var fontSize: CGFloat = 15

    @State private var copied = false

    public init(tex: String, fontSize: CGFloat = 15) {
        self.tex = tex
        self.fontSize = fontSize
    }

    public var body: some View {
        let trimmed = tex.trimmingCharacters(in: .whitespacesAndNewlines)
        let tree = LaTeXMathParser.parse(trimmed)

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("公式")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = trimmed
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制 LaTeX", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) {
                Divider()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                MathNodeView(node: tree, fontSize: fontSize + 1, display: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minWidth: 100, alignment: .center)
            }
            .frame(maxWidth: .infinity)
        }
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
    }
}

struct MathNodeView: View {
    let node: MathNode
    let fontSize: CGFloat
    let display: Bool

    private let minSize: CGFloat = 10.5

    var body: some View {
        render(node)
    }

    private func render(_ node: MathNode) -> AnyView {
        switch node {
        case let .sym(s, cls, fnt):
            let padH: CGFloat = (cls == .bin || cls == .rel) ? 3.5 : 0
            let padTrailing: CGFloat = cls == .punct ? 3.0 : padH
            let textView: Text = {
                switch fnt {
                case .italic:
                    return Text(s).font(.system(size: fontSize, design: .serif).italic())
                case .bold:
                    return Text(s).font(.system(size: fontSize, weight: .bold, design: .serif))
                case .boldItalic:
                    return Text(s).font(.system(size: fontSize, weight: .bold, design: .serif).italic())
                case .monospace:
                    return Text(s).font(.system(size: max(minSize, fontSize - 1), design: .monospaced))
                case .roman:
                    return Text(s).font(.system(size: fontSize, design: .serif))
                }
            }()
            return AnyView(
                textView
                    .fixedSize()
                    .padding(.leading, padH)
                    .padding(.trailing, padTrailing)
            )

        case let .row(nodes):
            return AnyView(
                HStack(alignment: .center, spacing: 0.5) {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { _, child in
                        MathNodeView(node: child, fontSize: fontSize, display: display)
                    }
                }
            )

        case let .frac(num, den, hasLine, forceDisplay):
            let subSize = max(minSize, (forceDisplay ?? display) ? fontSize * 0.86 : fontSize * 0.76)
            let stack = VStack(spacing: 2) {
                MathNodeView(node: num, fontSize: subSize, display: false)
                if hasLine {
                    Rectangle()
                        .fill(Color.primary.opacity(0.85))
                        .frame(height: 1)
                        .frame(minWidth: 14)
                }
                MathNodeView(node: den, fontSize: subSize, display: false)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 3)

            if hasLine {
                return AnyView(stack)
            } else {
                return AnyView(
                    HStack(alignment: .center, spacing: 1) {
                        Text("(").font(.system(size: fontSize * 1.4, design: .serif))
                        stack
                        Text(")").font(.system(size: fontSize * 1.4, design: .serif))
                    }
                )
            }

        case let .sqrt(deg, inner):
            return AnyView(
                HStack(alignment: .center, spacing: 0) {
                    if let deg {
                        MathNodeView(node: deg, fontSize: max(minSize, fontSize * 0.65), display: false)
                            .baselineOffset(fontSize * 0.35)
                            .padding(.trailing, -2)
                    }
                    Text("√")
                        .font(.system(size: fontSize * 1.18, design: .serif))
                    VStack(spacing: 1) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.85))
                            .frame(height: 1)
                        MathNodeView(node: inner, fontSize: fontSize, display: false)
                            .padding(.horizontal, 3)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 1)
            )

        case let .scripts(base, sup, sub):
            let scriptSize = max(minSize, fontSize * 0.72)
            let isStackedOp: Bool = {
                if case let .op(_, _, limits) = base {
                    return limits ?? display
                }
                return false
            }()

            if isStackedOp {
                return AnyView(
                    VStack(spacing: 1) {
                        if let sup {
                            MathNodeView(node: sup, fontSize: scriptSize, display: false)
                        }
                        MathNodeView(node: base, fontSize: fontSize, display: display)
                        if let sub {
                            MathNodeView(node: sub, fontSize: scriptSize, display: false)
                        }
                    }
                    .padding(.horizontal, 3)
                )
            }

            return AnyView(
                HStack(alignment: .center, spacing: 1) {
                    MathNodeView(node: base, fontSize: fontSize, display: display)
                    if let sup, let sub {
                        VStack(alignment: .leading, spacing: 1) {
                            MathNodeView(node: sup, fontSize: scriptSize, display: false)
                            MathNodeView(node: sub, fontSize: scriptSize, display: false)
                        }
                    } else if let sup {
                        MathNodeView(node: sup, fontSize: scriptSize, display: false)
                            .baselineOffset(fontSize * 0.36)
                    } else if let sub {
                        MathNodeView(node: sub, fontSize: scriptSize, display: false)
                            .baselineOffset(-fontSize * 0.28)
                    }
                }
            )

        case let .op(sym, big, _):
            let sz: CGFloat = big ? (display ? fontSize * 1.45 : fontSize * 1.15) : fontSize
            return AnyView(
                Text(sym)
                    .font(.system(size: sz, design: .serif))
                    .fixedSize()
                    .padding(.horizontal, 2.5)
            )

        case let .fenced(l, inner, r):
            let left = l == "." ? "" : l
            let right = r == "." ? "" : r
            return AnyView(
                HStack(alignment: .center, spacing: 1.5) {
                    if !left.isEmpty {
                        Text(left).font(.system(size: fontSize * 1.2, design: .serif))
                    }
                    MathNodeView(node: inner, fontSize: fontSize, display: display)
                    if !right.isEmpty {
                        Text(right).font(.system(size: fontSize * 1.2, design: .serif))
                    }
                }
            )

        case let .accent(acc, inner):
            switch acc {
            case .bar:
                return AnyView(
                    VStack(spacing: 1) {
                        Rectangle().fill(Color.primary.opacity(0.85)).frame(height: 1)
                        MathNodeView(node: inner, fontSize: fontSize, display: false)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                )
            case .underline:
                return AnyView(
                    VStack(spacing: 1) {
                        MathNodeView(node: inner, fontSize: fontSize, display: false)
                        Rectangle().fill(Color.primary.opacity(0.85)).frame(height: 1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                )
            case .underBrace:
                return AnyView(
                    VStack(spacing: 0) {
                        MathNodeView(node: inner, fontSize: fontSize, display: false)
                        Text("⏟").font(.system(size: max(minSize, fontSize * 0.72), design: .serif)).foregroundStyle(.secondary)
                    }
                )
            default:
                let mark: String = {
                    switch acc {
                    case .hat: return "^"
                    case .check: return "ˇ"
                    case .tilde: return "~"
                    case .vec: return "→"
                    case .leftArrow: return "←"
                    case .dot: return "·"
                    case .ddot: return "··"
                    case .overBrace: return "⏞"
                    case .bar, .underline, .underBrace: return ""
                    }
                }()
                return AnyView(
                    VStack(spacing: -2) {
                        Text(mark).font(.system(size: max(minSize, fontSize * 0.72), design: .serif))
                        MathNodeView(node: inner, fontSize: fontSize, display: false)
                    }
                )
            }

        case let .stack(base, above, below):
            let subSize = max(minSize, fontSize * 0.72)
            return AnyView(
                VStack(spacing: 1) {
                    if let above { MathNodeView(node: above, fontSize: subSize, display: false) }
                    MathNodeView(node: base, fontSize: fontSize, display: display)
                    if let below { MathNodeView(node: below, fontSize: subSize, display: false) }
                }
                .padding(.horizontal, 2)
            )

        case let .xArrow(arrow, above, below):
            let subSize = max(minSize, fontSize * 0.72)
            return AnyView(
                VStack(spacing: 0) {
                    MathNodeView(node: above, fontSize: subSize, display: false)
                    Text(LaTeXMathRenderer.arrowGlyph(arrow))
                        .font(.system(size: fontSize, design: .serif))
                    if let below {
                        MathNodeView(node: below, fontSize: subSize, display: false)
                    }
                }
                .padding(.horizontal, 4)
            )

        case let .space(w):
            return AnyView(Color.clear.frame(width: max(0, w), height: 1))

        case let .grid(grid):
            return AnyView(renderGrid(grid))

        case let .style(d, inner):
            return AnyView(MathNodeView(node: inner, fontSize: fontSize, display: d))

        case let .boxed(inner):
            return AnyView(
                MathNodeView(node: inner, fontSize: fontSize, display: display)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.primary.opacity(0.65), lineWidth: 1)
                    )
            )

        case let .error(raw):
            return AnyView(
                Text(raw)
                    .font(.system(size: max(minSize, fontSize * 0.9), design: .monospaced))
                    .foregroundStyle(.red)
            )
        }
    }

    private func renderGrid(_ grid: MathGrid) -> some View {
        let colGap: CGFloat = grid.wideGap ? 12 : 6
        let maxCols = grid.rows.map(\.count).max() ?? 0
        let hasLeft = !grid.left.isEmpty && grid.left != "."
        let hasRight = !grid.right.isEmpty && grid.right != "."
        let braceSize = min(38, fontSize * (1.2 + CGFloat(min(grid.rows.count, 4)) * 0.28))

        return HStack(alignment: .center, spacing: 4) {
            if hasLeft {
                Text(grid.left)
                    .font(.system(size: braceSize, weight: .light, design: .serif))
            }
            Grid(horizontalSpacing: colGap, verticalSpacing: 5) {
                ForEach(Array(grid.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<maxCols, id: \.self) { colIndex in
                            let alignChar: Character = colIndex < grid.align.count
                                ? grid.align[colIndex]
                                : (grid.align.last ?? "c")
                            let hAlign: HorizontalAlignment = {
                                switch alignChar {
                                case "l": return .leading
                                case "r": return .trailing
                                default: return .center
                                }
                            }()
                            if colIndex < row.count {
                                MathNodeView(node: row[colIndex], fontSize: fontSize, display: grid.display)
                                    .gridColumnAlignment(hAlign)
                            } else {
                                Color.clear.frame(width: 1, height: 1)
                                    .gridColumnAlignment(hAlign)
                            }
                        }
                    }
                }
            }
            if hasRight {
                Text(grid.right)
                    .font(.system(size: braceSize, weight: .light, design: .serif))
            }
        }
    }
}

// MARK: - SVG 示意图离线沙盒渲染

public enum MarkdownSvgHelper {
    /// 判断 SVG 源码是否已基本闭合（用于区分流式输出未完成与可渲染状态）。
    public static func looksLikeCompleteSvg(_ code: String) -> Bool {
        let lower = code.lowercased()
        guard let openRange = lower.range(of: "<svg"),
              let closeRange = lower.range(of: "</svg>", options: .backwards) else {
            return false
        }
        return openRange.lowerBound < closeRange.lowerBound
    }

    /// 去除脚本标签与内联事件处理器，并封装为严格离线 CSP 的本地 HTML。
    public static func sanitizeAndWrapSvg(_ rawSvg: String) -> String {
        var cleaned = rawSvg
        // 移除 <script ...>...</script>
        if let scriptRegex = try? NSRegularExpression(
            pattern: #"<script\b[^>]*>[\s\S]*?</script>"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = scriptRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }
        // 移除内联事件属性 on*=
        if let eventRegex = try? NSRegularExpression(
            pattern: #"\s+on[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = eventRegex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
        }
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline';">
        <style>
          html, body {
            margin: 0;
            padding: 0;
            width: 100%;
            height: 100%;
            background: #ffffff;
            display: flex;
            align-items: center;
            justify-content: center;
            overflow: hidden;
          }
          svg {
            max-width: 100%;
            max-height: 100%;
            width: auto;
            height: auto;
            display: block;
          }
        </style>
        </head>
        <body>\(cleaned)</body>
        </html>
        """
    }

    /// 从 viewBox 或 width/height 推算合理的卡片展示高度。
    public static func estimatedHeight(for svgCode: String, defaultHeight: CGFloat = 220) -> CGFloat {
        // 优先匹配 viewBox="minX minY width height"
        if let regex = try? NSRegularExpression(
            pattern: #"viewBox\s*=\s*["']\s*[+-]?[\d.]+\s+[+-]?[\d.]+\s+([\d.]+)\s+([\d.]+)\s*["']"#,
            options: [.caseInsensitive]
        ) {
            let ns = svgCode as NSString
            if let match = regex.firstMatch(in: svgCode, range: NSRange(location: 0, length: ns.length)),
               let w = Double(ns.substring(with: match.range(at: 1))),
               let h = Double(ns.substring(with: match.range(at: 2))),
               w > 0, h > 0 {
                let aspect = CGFloat(h / w)
                return min(340, max(120, 360 * aspect))
            }
        }
        return defaultHeight
    }
}

public struct SvgDiagramCardView: View {
    public let code: String
    public let isClosed: Bool
    public var fontSize: CGFloat = 14

    @State private var showSource = false
    @State private var copied = false

    public init(code: String, isClosed: Bool = true, fontSize: CGFloat = 14) {
        self.code = code
        self.isClosed = isClosed
        self.fontSize = fontSize
    }

    private var isComplete: Bool {
        isClosed && MarkdownSvgHelper.looksLikeCompleteSvg(code)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("SVG 示意图", systemImage: "square.on.circle")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if isComplete {
                    Button {
                        showSource.toggle()
                    } label: {
                        Label(showSource ? "查看图示" : "查看源码", systemImage: showSource ? "photo" : "chevron.left.forwardslash.chevron.right")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制源码", systemImage: copied ? "checkmark" : "doc.on.doc")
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

            if !isComplete {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在渲染 SVG 示意图…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            } else if showSource {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: max(11, fontSize - 2), design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
            } else {
                let html = MarkdownSvgHelper.sanitizeAndWrapSvg(code)
                let height = MarkdownSvgHelper.estimatedHeight(for: code)
                SvgSandboxWebView(html: html)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .padding(10)
                    .background(Color.white)
            }
        }
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.22), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct SvgSandboxWebView: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .white
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.isUserInteractionEnabled = false
        context.coordinator.lastLoadedHTML = html
        webView.loadHTMLString(html, baseURL: nil)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastLoadedHTML != html {
            context.coordinator.lastLoadedHTML = html
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTML: String = ""

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            // 仅放行初始本地 loadHTMLString (about:blank)，严禁外部网络请求与跳转
            if navigationAction.navigationType == .other,
               navigationAction.request.url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }
    }
}
