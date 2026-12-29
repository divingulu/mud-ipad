import Foundation
import SwiftUI
import UIKit

public struct LibraryDoc: Identifiable, Hashable {
    public var id: String { src }
    public var src: String
    public var sha256: String
    public var title: String
    public var fileURL: URL
    public var size: Int64
    public var mtimeMs: Int64
    public var importedAt: Int64
    public var lastOpenedAt: Int64
    public var lastPage: Int
    public var pageCount: Int
    public var tags: [String]

    public init(
        src: String,
        sha256: String,
        title: String,
        fileURL: URL,
        size: Int64,
        mtimeMs: Int64,
        importedAt: Int64,
        lastOpenedAt: Int64,
        lastPage: Int,
        pageCount: Int,
        tags: [String] = []
    ) {
        self.src = src
        self.sha256 = sha256
        self.title = title
        self.fileURL = fileURL
        self.size = size
        self.mtimeMs = mtimeMs
        self.importedAt = importedAt
        self.lastOpenedAt = lastOpenedAt
        self.lastPage = lastPage
        self.pageCount = pageCount
        self.tags = tags
    }
}

public struct PageSizePt: Hashable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct CropInsets: Hashable {
    public var left: Double
    public var top: Double
    public var right: Double
    public var bottom: Double

    public init(left: Double = 0, top: Double = 0, right: Double = 0, bottom: Double = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var isActive: Bool {
        left > 0 || top > 0 || right > 0 || bottom > 0
    }
}

public struct ReaderSession: Hashable {
    public var sha256: String
    public var src: String
    public var title: String
    public var page: Int
    public var pageOffset: Double
    public var scrollX: Double
    public var zoom: Double
    public var fit: String
    public var zoomLocked: Bool
    public var crop: CropInsets
    public var sidebarOutlineScroll: Int
    public var sidebarThumbsScroll: Int
    public var sidebarAnnotsScroll: Int
    public var outlineSetId: String?
    public var updatedAt: Int64

    public init(
        sha256: String,
        src: String,
        title: String,
        page: Int = 0,
        pageOffset: Double = 0,
        scrollX: Double = 0,
        zoom: Double = 1.0,
        fit: String = "width",
        zoomLocked: Bool = false,
        crop: CropInsets = CropInsets(),
        sidebarOutlineScroll: Int = 0,
        sidebarThumbsScroll: Int = 0,
        sidebarAnnotsScroll: Int = 0,
        outlineSetId: String? = nil,
        updatedAt: Int64 = 0
    ) {
        self.sha256 = sha256
        self.src = src
        self.title = title
        self.page = page
        self.pageOffset = pageOffset
        self.scrollX = scrollX
        self.zoom = zoom
        self.fit = fit
        self.zoomLocked = zoomLocked
        self.crop = crop
        self.sidebarOutlineScroll = sidebarOutlineScroll
        self.sidebarThumbsScroll = sidebarThumbsScroll
        self.sidebarAnnotsScroll = sidebarAnnotsScroll
        self.outlineSetId = outlineSetId
        self.updatedAt = updatedAt
    }
}

public struct AnnotColorPreset: Identifiable, Hashable {
    public var id: Int
    public var name: String
    public var rgb: [Double]
    public var opacity: Double

    public init(id: Int, name: String, rgb: [Double], opacity: Double) {
        self.id = id
        self.name = name
        self.rgb = rgb
        self.opacity = opacity
    }

    public func swiftUIColor(alphaScale: Double = 1.0) -> Color {
        let r = rgb.count > 0 ? min(max(rgb[0], 0), 1) : 1.0
        let g = rgb.count > 1 ? min(max(rgb[1], 0), 1) : 0.92
        let b = rgb.count > 2 ? min(max(rgb[2], 0), 1) : 0.35
        let a = min(max(opacity * alphaScale, 0), 1)
        return Color(red: r, green: g, blue: b, opacity: a)
    }

    public func uiColor(alphaScale: Double = 1.0) -> UIColor {
        let r = rgb.count > 0 ? min(max(rgb[0], 0), 1) : 1.0
        let g = rgb.count > 1 ? min(max(rgb[1], 0), 1) : 0.92
        let b = rgb.count > 2 ? min(max(rgb[2], 0), 1) : 0.35
        let a = min(max(opacity * alphaScale, 0), 1)
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }

    public var opaqueColor: Color {
        let r = rgb.count > 0 ? min(max(rgb[0], 0), 1) : 1.0
        let g = rgb.count > 1 ? min(max(rgb[1], 0), 1) : 0.92
        let b = rgb.count > 2 ? min(max(rgb[2], 0), 1) : 0.35
        return Color(red: r, green: g, blue: b)
    }

    public var hexString: String {
        let r = Int(((rgb.count > 0 ? min(max(rgb[0], 0), 1) : 1.0) * 255.0).rounded())
        let g = Int(((rgb.count > 1 ? min(max(rgb[1], 0), 1) : 0.92) * 255.0).rounded())
        let b = Int(((rgb.count > 2 ? min(max(rgb[2], 0), 1) : 0.35) * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    public static func rgbFromHex(_ raw: String) -> [Double]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hex = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard hex.count == 6, let val = UInt32(hex, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return [r, g, b]
    }
}

public struct QuadPt: Hashable {
    public var ulX: Double
    public var ulY: Double
    public var urX: Double
    public var urY: Double
    public var llX: Double
    public var llY: Double
    public var lrX: Double
    public var lrY: Double

    public init(
        ulX: Double, ulY: Double,
        urX: Double, urY: Double,
        llX: Double, llY: Double,
        lrX: Double, lrY: Double
    ) {
        self.ulX = ulX; self.ulY = ulY
        self.urX = urX; self.urY = urY
        self.llX = llX; self.llY = llY
        self.lrX = lrX; self.lrY = lrY
    }

    public var minX: Double { min(ulX, urX, llX, lrX) }
    public var maxX: Double { max(ulX, urX, llX, lrX) }
    public var minY: Double { min(ulY, urY, llY, lrY) }
    public var maxY: Double { max(ulY, urY, llY, lrY) }
    public var width: Double { max(0, maxX - minX) }
    public var height: Double { max(0, maxY - minY) }
    public var rect: RectPt { RectPt(x: minX, y: minY, w: width, h: height) }

    public static func fromRect(x0: Double, y0: Double, x1: Double, y1: Double) -> QuadPt {
        let lx = min(x0, x1), rx = max(x0, x1)
        let ty = min(y0, y1), by = max(y0, y1)
        return QuadPt(ulX: lx, ulY: ty, urX: rx, urY: ty, llX: lx, llY: by, lrX: rx, lrY: by)
    }
}

public struct RectPt: Hashable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    public var right: Double { x + w }
    public var bottom: Double { y + h }
    public var cgRect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

public struct StoredAnnot: Identifiable, Hashable {
    public var id: Int64
    public var sha256: String
    public var pageIndex: Int
    public var type: String // Highlight, Underline, Squiggly, Square, Ink, Stamp, FreeText, Text
    public var quads: [QuadPt]
    public var colorRgb: [Double]?
    public var opacity: Double?
    public var colorId: Int?
    public var squareStyle: String? // "fill" | "stroke"
    public var contents: String
    public var createdAt: Int64

    public init(
        id: Int64,
        sha256: String,
        pageIndex: Int,
        type: String,
        quads: [QuadPt],
        colorRgb: [Double]?,
        opacity: Double?,
        colorId: Int?,
        squareStyle: String?,
        contents: String,
        createdAt: Int64
    ) {
        self.id = id
        self.sha256 = sha256
        self.pageIndex = pageIndex
        self.type = type
        self.quads = quads
        self.colorRgb = colorRgb
        self.opacity = opacity
        self.colorId = colorId
        self.squareStyle = squareStyle
        self.contents = contents
        self.createdAt = createdAt
    }

    var canEditContents: Bool {
        ["Highlight", "Underline", "Squiggly", "Square", "Text", "FreeText"].contains(type)
            && !contents.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("mud-")
    }

    public var isInk: Bool { type == "Ink" && contents.hasPrefix("mud-ink:") }
    public var isImageStamp: Bool { type == "Stamp" && contents.hasPrefix("mud-img:") }
    public var imageAssetId: String? {
        guard isImageStamp else { return nil }
        let body = String(contents.dropFirst("mud-img:".count))
        return body.components(separatedBy: "|").first
    }
}

public struct TypesetCharBox: Hashable {
    public var ch: String
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
}

public struct TypesetMathItem: Hashable {
    public var box: [Double]
    public var tex: String
}

public struct FoldMark: Hashable {
    public var startPage: Int
    public var startY: Double
    public var endPage: Int
    public var endY: Double
    public var collapsed: Bool
    public var blank: Bool
    public var gapHeight: Double
    public var text: String
    public var boxX: Double?
    public var boxW: Double?
    public var fontSize: Double?
    public var blockBBox: [Double]?
    public var typesetPdf: String?
    public var typesetPage: Int?
    public var typesetBox: [Double]?
    public var typesetText: [TypesetCharBox]
    public var typesetMath: [TypesetMathItem]
    /// 保留原始 JSON 对象字符串以无损回写桌面端未知字段。
    public var rawJson: String?

    public init(
        startPage: Int,
        startY: Double,
        endPage: Int,
        endY: Double,
        collapsed: Bool = false,
        blank: Bool = false,
        gapHeight: Double = 0,
        text: String = "",
        boxX: Double? = nil,
        boxW: Double? = nil,
        fontSize: Double? = nil,
        blockBBox: [Double]? = nil,
        typesetPdf: String? = nil,
        typesetPage: Int? = nil,
        typesetBox: [Double]? = nil,
        typesetText: [TypesetCharBox] = [],
        typesetMath: [TypesetMathItem] = [],
        rawJson: String? = nil
    ) {
        self.startPage = startPage
        self.startY = startY
        self.endPage = endPage
        self.endY = endY
        self.collapsed = collapsed
        self.blank = blank
        self.gapHeight = gapHeight
        self.text = text
        self.boxX = boxX
        self.boxW = boxW
        self.fontSize = fontSize
        self.blockBBox = blockBBox
        self.typesetPdf = typesetPdf
        self.typesetPage = typesetPage
        self.typesetBox = typesetBox
        self.typesetText = typesetText
        self.typesetMath = typesetMath
        self.rawJson = rawJson
    }
}

public struct TypesetAnnot: Identifiable, Hashable {
    public var id: String
    public var pageIndex: Int
    public var foldIndex: Int
    public var type: String // Highlight | Underline
    public var quads: [QuadPt]
    public var colorRgb: [Double]
    public var opacity: Double
    public var text: String
}

public struct OutlineNode: Identifiable, Hashable {
    public var id: String
    public var title: String
    public var page: Int
    public var y: Double?
    public var uri: String?
    public var open: Bool
    public var children: [OutlineNode]
    var extraJSON: String? = nil

    public init(
        id: String = UUID().uuidString,
        title: String,
        page: Int,
        y: Double? = nil,
        uri: String? = nil,
        open: Bool = false,
        children: [OutlineNode] = []
    ) {
        self.id = id
        self.title = title
        self.page = page
        self.y = y
        self.uri = uri
        self.open = open
        self.children = children
    }
}

public struct OutlineSet: Identifiable, Hashable {
    public var id: String
    public var name: String
    public var items: [OutlineNode]
    public var createdAt: Int64
    public var updatedAt: Int64
}

public struct NoteItem: Identifiable, Hashable {
    public var id: String
    public var title: String
    public var contentMd: String
    public var createdAt: Int64
    public var updatedAt: Int64
    public var deleted: Bool
}

public struct NoteLink: Identifiable, Hashable {
    public var id: String
    public var noteId: String
    public var sha256: String
    public var pageIndex: Int
    public var y: Double?
    public var text: String
    public var seq: Int
}

public struct NoteImageAsset: Identifiable, Hashable {
    public var id: String
    public var sha256: String?
    public var mime: String
    public var width: Int
    public var height: Int
    public var data: Data
    public var createdAt: Int64
}

public struct ChatThread: Identifiable, Hashable {
    public var id: String
    public var sha256: String
    public var title: String
    public var pageIndex: Int
    public var anchorQuote: String
    public var createdAt: Int64
    public var updatedAt: Int64
}

public struct ChatAnchor: Identifiable, Hashable {
    public var id: String
    public var threadId: String
    public var messageId: String?
    public var sha256: String
    public var pageIndex: Int
    public var rects: [RectPt]
    public var quote: String
    public var label: String
    public var kind: String
    public var createdAt: Int64
    public var imageId: String?
}

public struct ChatPart: Hashable {
    public var type: String // "text" | "reasoning" | "image" | 未知扩展类型
    public var text: String
    public var imageBase64: String?
    public var rawJson: String?

    public init(type: String, text: String = "", imageBase64: String? = nil, rawJson: String? = nil) {
        self.type = type
        self.text = text
        self.imageBase64 = imageBase64
        self.rawJson = rawJson
    }
}

public struct ChatMessage: Identifiable, Hashable {
    public var id: String
    public var threadId: String
    public var role: String // "user" | "assistant"
    public var parts: [ChatPart]
    public var seq: Int
    public var createdAt: Int64
}

public struct BoardCard: Identifiable, Hashable {
    public var id: String { threadId }
    public var threadId: String
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var createdAt: Int64
}

public struct ConceptDefinition: Identifiable, Hashable {
    public var id: String { "\(name)-\(page)-\(quote.prefix(24))" }
    public var name: String
    public var page: Int
    public var rects: [RectPt]
    public var quote: String
    public var mention: Bool
}

public struct ConceptRelation: Identifiable, Hashable {
    public var id: String { "\(source)->\(target):\(label)" }
    public var source: String
    public var target: String
    public var label: String
    public var reason: String
}

public struct ConceptViewport: Hashable {
    public var x: Double
    public var y: Double
    public var zoom: Double
}

public struct Point2D: Hashable {
    public var x: Double
    public var y: Double
}

public struct ConceptGraph: Hashable {
    public var mode: String // chapters | network | free
    public var networkForce: Bool
    public var viewport: ConceptViewport?
    public var definitions: [ConceptDefinition]
    public var relations: [ConceptRelation]
    public var aliases: [String: String]
    public var positions: [String: Point2D]
    public var importance: [String: Int]
    public var chapterOffsets: [String: Point2D]
    public var collapsedChapters: Set<String>
    public var forcePins: [String: Point2D]

    public static let empty = ConceptGraph(
        mode: "network",
        networkForce: false,
        viewport: nil,
        definitions: [],
        relations: [],
        aliases: [:],
        positions: [:],
        importance: [:],
        chapterOffsets: [:],
        collapsedChapters: [],
        forcePins: [:]
    )
}

public struct LayoutBlock: Identifiable, Hashable {
    public var id: Int { index }
    public var index: Int
    public var category: String
    public var bbox: RectPt
    public var text: String
    public var lineBboxes: [RectPt]
}

public struct PageCharBox: Hashable {
    public var char: Character
    public var quad: QuadPt
    public var lineIndex: Int
    public var charIndexInPage: Int
}

public struct PageTextLine: Hashable {
    public var lineIndex: Int
    public var text: String
    public var bbox: RectPt
    public var startCharIndex: Int
    public var endCharIndex: Int
}

public struct PageTextModel: Hashable {
    public var pageIndex: Int
    public var chars: [PageCharBox]
    public var lines: [PageTextLine]
}

public struct PageReferenceItem: Identifiable, Hashable {
    public var id: String { "\(kind)-\(targetId)-\(pageIndex)-\(Int((yPt ?? 0) * 10))" }
    public var kind: String // "chat" | "note"
    public var targetId: String
    public var pageIndex: Int
    public var yPt: Double?
    public var label: String
    public var snippet: String
    public var endYPt: Double?
    public var rects: [RectPt]
}

public struct GlobalSearchHit: Identifiable, Hashable {
    public var id: String { "\(doc.sha256)-\(pageIndex)-\(snippet.prefix(32))" }
    public var doc: LibraryDoc
    public var pageIndex: Int
    public var snippet: String
    public var isOcr: Bool
}

public struct DictState: Equatable {
    public var fontDelta: Double
    public var mode: String // "title" | "fulltext"
    public var scope: String // "all" | "mdx" | "zim"
    public var current: String
    public var history: [String]
    public var position: Int?

    public init(
        fontDelta: Double = 0,
        mode: String = "title",
        scope: String = "all",
        current: String = "",
        history: [String] = [],
        position: Int? = nil
    ) {
        self.fontDelta = fontDelta
        self.mode = mode
        self.scope = scope
        self.current = current
        self.history = history
        self.position = position
    }
}

public struct SettingOptionItem: Identifiable, Hashable {
    public let id: String
    public let label: String
    public var key: String { id }

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

public struct AppSettings: Equatable {
    public static let defaultExplainPrompt = "解释"
    public static let defaultRecognizePrompt = "你是文档 OCR。逐字转写图片中的全部文字，保持原语言和阅读顺序；行内公式写成 $...$，独立公式写成 $$...$$（LaTeX）；表格用 Markdown。只输出转写结果，不要解释、翻译或添加任何说明。"
    public static let defaultNotesTitlePrompt = "你在帮用户整理读书笔记。请根据笔记正文写一个简洁、具体的中文标题：不超过 18 个字，直接输出标题本身，不要引号、书名号、句号，不要「标题：」「总结：」这类前缀，不要换行，不要解释。"

    public static let allToastKinds: [SettingOptionItem] = [
        SettingOptionItem(id: "fold", label: "折叠与空白"),
        SettingOptionItem(id: "translate", label: "翻译"),
        SettingOptionItem(id: "annot", label: "注释"),
        SettingOptionItem(id: "outline", label: "目录"),
        SettingOptionItem(id: "analysis", label: "版面分析"),
        SettingOptionItem(id: "chat", label: "对话"),
        SettingOptionItem(id: "models", label: "模型"),
        SettingOptionItem(id: "general", label: "其他操作"),
    ]

    public static let defaultToastKinds: [String: Bool] = [
        "fold": false,
        "translate": true,
        "annot": true,
        "outline": true,
        "analysis": true,
        "chat": true,
        "models": true,
        "general": true,
    ]

    public static let allTranslateBlockTypes: [SettingOptionItem] = [
        SettingOptionItem(id: "text", label: "正文 Text"),
        SettingOptionItem(id: "title", label: "标题 Title"),
        SettingOptionItem(id: "abstract", label: "摘要 Abstract"),
        SettingOptionItem(id: "list", label: "列表 List"),
        SettingOptionItem(id: "index", label: "目录项 Index"),
        SettingOptionItem(id: "ref_text", label: "参考文献 Ref"),
        SettingOptionItem(id: "image_caption", label: "图注 Fig"),
        SettingOptionItem(id: "chart_caption", label: "图表注 Chart"),
        SettingOptionItem(id: "table_caption", label: "表注 Table"),
        SettingOptionItem(id: "image_footnote", label: "图脚注 Fig note"),
        SettingOptionItem(id: "table_footnote", label: "表脚注 Table note"),
        SettingOptionItem(id: "vision_footnote", label: "视觉脚注 Vision"),
        SettingOptionItem(id: "page_footnote", label: "脚注 Footnote"),
        SettingOptionItem(id: "header", label: "页眉 Header"),
        SettingOptionItem(id: "footer", label: "页脚 Footer"),
        SettingOptionItem(id: "page_number", label: "页码 Pageno"),
    ]

    // 主题三轴
    public var colorMode: String = "light" // auto | light | dark
    public var uiPalette: String = "default" // default | paper
    public var themeColor: String = "geekblue"

    // PDF 与阅读外观
    public var pdfInverted: Bool = false
    public var pdfPaperTint: Bool = false
    public var imageInverted: Bool = false
    public var pdfBrightness: Double = 1.0 // 0.50...1.00 (50%...100%)
    public var pageGapPt: Int = 12 // 0...160

    // 引用条与跳转余量
    public var referenceBarLeft: Bool = true
    public var referenceBarRight: Bool = true
    public var notesReadonly: Bool = false
    public var notesRefsVisible: Bool = true
    public var chatRefsVisible: Bool = true
    public var referenceJumpMarginX: Int = 5 // 0...100
    public var referenceJumpMarginY: Int = 20 // 0...100

    // 版面分析与版面框细分
    public var layoutBoxesVisible: Bool = false // mud.mineru.boxes (兼容回退 mud.layoutBoxesVisible)
    public var mineruLines: Bool = true // mud.mineru.lines
    public var charBoxes: Bool = false // mud.charBoxes
    public var craftBoxes: Bool = false // mud.craftBoxes
    public var selLayoutColor: Bool = false // mud.selLayoutColor
    public var marqueeLayoutColor: Bool = false // mud.marqueeLayoutColor
    public var outlineButton: Bool = true // mud.outlineButton
    public var marqueeAlpha: Int = 10 // mud.marqueeAlpha (1...60)

    // 译文与折叠线
    public var translateVisible: Bool = true
    public var foldLinesVisible: Bool = true // mud.fold.lines (默认 true 对齐 GPUI)
    public var translateFoldLinesVisible: Bool = false
    public var textSource: String = "auto" // auto | native | mineru
    public var protectFormulas: Bool = true
    public var translateMode: String = "image" // image | text
    public var translateBlockTypes: [String] = ["text"]

    // 通知开关
    public var toastKinds: [String: Bool] = AppSettings.defaultToastKinds

    // API 与模型
    public var apiBaseUrl: String = "https://api.deepseek.com/v1"
    public var apiKey: String = ""
    public var chatModel: String = "deepseek-chat"
    public var chatReasoning: String = "off" // off | low | medium | high
    public var translateModel: String = "deepseek-chat"
    public var outlineModel: String = ""
    public var titleModel: String = ""
    public var conceptsModel: String = ""
    public var recognizeModel: String = ""
    public var translateTargetLang: String = "中文"

    // 提示词
    public var translatePrompt: String = ""
    public var chatSystemPrompt: String = ""
    public var chatExplainPrompt: String = AppSettings.defaultExplainPrompt
    public var recognizePrompt: String = ""
    public var notesTitlePrompt: String = AppSettings.defaultNotesTitlePrompt

    // 批注、手写与对话
    public var defaultAnnotColorId: Int = 1
    public var stylusOnlyInk: Bool = true
    public var inkWidthPt: Double = 2.0
    public var chatAutoScroll: String = "top" // off | top | follow
    public var settingsTab: String = "reading" // reading | annot | analyze | translate | chat | data

    public init() {}

    public func isToastEnabled(_ kind: String) -> Bool {
        if let explicit = toastKinds[kind] {
            return explicit
        }
        return kind != "fold"
    }

    public func effectiveModel(for taskOverride: String) -> String {
        let trimmed = taskOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? chatModel : trimmed
    }
}

public enum MudJSON {
    public static func encodeObject(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let s = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return s
    }

    public static func encodeArray(_ arr: [Any]) -> String {
        guard JSONSerialization.isValidJSONObject(arr),
              let data = try? JSONSerialization.data(withJSONObject: arr, options: []),
              let s = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return s
    }

    public static func quoteString(_ value: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
           let str = String(data: data, encoding: .utf8),
           str.count >= 2 {
            return String(str.dropFirst().dropLast())
        }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    public static func decodeSettingString(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2,
           let data = "[\(trimmed)]".data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = arr.first {
            return first
        }
        return trimmed
    }

    public static func parseDict(_ raw: String?) -> [String: Any]? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func parseArray(_ raw: String?) -> [Any]? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [Any]
    }
}
