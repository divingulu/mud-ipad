import Foundation
import PDFKit
import SwiftUI
import UIKit

public enum ReaderToolMode: String, CaseIterable, Identifiable {
    case browse
    case highlight
    case underline
    case square
    case ink
    case eraser
    case inkLasso
    case cropBox

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .browse: return "浏览"
        case .highlight: return "高亮"
        case .underline: return "下划线"
        case .square: return "方框"
        case .ink: return "手写"
        case .eraser: return "橡皮"
        case .inkLasso: return "套索"
        case .cropBox: return "框选"
        }
    }

    public var systemImage: String {
        switch self {
        case .browse: return "cursorarrow"
        case .highlight: return "highlighter"
        case .underline: return "underline"
        case .square: return "rectangle"
        case .ink: return "pencil.tip"
        case .eraser: return "eraser"
        case .inkLasso: return "lasso"
        case .cropBox: return "crop"
        }
    }
}

public enum ReaderSidebarTab: String, CaseIterable, Identifiable {
    case outline
    case thumbs
    case annots
    case search

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .outline: return "目录"
        case .thumbs: return "缩略图"
        case .annots: return "批注"
        case .search: return "搜索"
        }
    }

    public var systemImage: String {
        switch self {
        case .outline: return "list.bullet.indent"
        case .thumbs: return "square.grid.2x2"
        case .annots: return "bookmark"
        case .search: return "magnifyingglass"
        }
    }
}

public enum ReaderRightPanel: String, CaseIterable, Identifiable {
    case notes
    case chat
    case translation
    case concepts

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .notes: return "笔记"
        case .chat: return "对话"
        case .translation: return "翻译"
        case .concepts: return "图谱"
        }
    }

    public var systemImage: String {
        switch self {
        case .notes: return "note.text"
        case .chat: return "bubble.left.and.bubble.right"
        case .translation: return "globe"
        case .concepts: return "circle.hexagongrid"
        }
    }
}

public struct InDocSearchHit: Identifiable, Hashable {
    public let id: String
    public let pageIndex: Int
    public let snippet: String
    public let quads: [QuadPt]
    public let isOcr: Bool

    public init(id: String, pageIndex: Int, snippet: String, quads: [QuadPt], isOcr: Bool) {
        self.id = id
        self.pageIndex = pageIndex
        self.snippet = snippet
        self.quads = quads
        self.isOcr = isOcr
    }
}

public struct TextSelectionResult: Equatable {
    public let pageIndex: Int
    public let text: String
    public let quads: [QuadPt]
    public let boundingRect: RectPt

    public let isLayoutBlock: Bool

    public init(pageIndex: Int, text: String, quads: [QuadPt], boundingRect: RectPt, isLayoutBlock: Bool = false) {
        self.isLayoutBlock = isLayoutBlock
        self.pageIndex = pageIndex
        self.text = text
        self.quads = quads
        self.boundingRect = boundingRect
    }
}

public struct CropCaptureResult: Equatable {
    public let pageIndex: Int
    public let rectPt: RectPt
    public let image: UIImage
    public let pngBase64: String

    public init(pageIndex: Int, rectPt: RectPt, image: UIImage, pngBase64: String) {
        self.pageIndex = pageIndex
        self.rectPt = rectPt
        self.image = image
        self.pngBase64 = pngBase64
    }

    public static func == (lhs: CropCaptureResult, rhs: CropCaptureResult) -> Bool {
        lhs.pageIndex == rhs.pageIndex
            && lhs.rectPt == rhs.rectPt
            && lhs.pngBase64 == rhs.pngBase64
    }
}

public struct SearchHighlightQuad: Equatable {
    public let quad: QuadPt
    public let isCurrent: Bool

    public init(quad: QuadPt, isCurrent: Bool) {
        self.quad = quad
        self.isCurrent = isCurrent
    }
}

public struct ReflowPageDraft: Equatable {
    public var markdown: String
    public var visible: Bool

    public init(markdown: String, visible: Bool = true) {
        self.markdown = markdown
        self.visible = visible
    }
}

public struct OutlineChapterFilter: Equatable {
    public let title: String
    public let startPage: Int
    public let endPage: Int

    public init(title: String, startPage: Int, endPage: Int) {
        self.title = title
        self.startPage = startPage
        self.endPage = endPage
    }
}

public struct DocumentInfoSummary: Equatable {
    public let fileName: String
    public let pageCount: Int
    public let fileSizeBytes: Int64
    public let sha256: String
    public let pdfTitle: String
    public let pdfAuthor: String
    public let pdfSubject: String
    public let pdfCreator: String
    public let pdfProducer: String
    public let creationDateText: String
    public let watermarkSummary: String
}

@MainActor
public final class ReaderViewModel: ObservableObject {
    public let document: LibraryDoc

    @Published public private(set) var engine: PdfEngine?
    @Published public private(set) var loadError: String?
    @Published public private(set) var pageCount: Int = 0
    @Published public var currentPage: Int = 0
    @Published public private(set) var scrollTargetPage: Int?
    @Published public private(set) var scrollTargetYFraction: Double?
    @Published public private(set) var scrollTargetToken: Int = 0
    @Published public var highlightFlashPage: Int?
    @Published public var highlightFlashY: Double?

    @Published public var session: ReaderSession
    @Published public var zoom: Double = 1.0
    @Published public var fitWidth: Bool = true
    @Published public var cropInsets: CropInsets = CropInsets()
    @Published public var isVisualCropping: Bool = false
    @Published public var draftCropInsets: CropInsets = CropInsets()

    @Published public var toolMode: ReaderToolMode = .browse
    @Published public var isPanMode: Bool = false
    @Published public var annotColors: [AnnotColorPreset] = []
    @Published public var activeColorId: Int = 1
    @Published public var squareFilled: Bool = false
    @Published public var inkUseDarkInk: Bool = false
    @Published public var inkEraserDiameterPt: Double = 22.0

    @Published public var annotations: [StoredAnnot] = []
    @Published public var selectedAnnot: StoredAnnot?
    @Published public var typesetAnnots: [TypesetAnnot] = []
    @Published public var selectedTypesetAnnot: TypesetAnnot?
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false

    @Published public var folds: [FoldMark] = []
    @Published public var editingFoldIndex: Int?

    @Published public var reflowDrafts: [Int: ReflowPageDraft] = [:]
    @Published public var reflowBusyPages: Set<Int> = []

    @Published public var builtinOutline: [OutlineNode] = []
    @Published public var outlineSets: [OutlineSet] = []
    @Published public var activeOutlineSetId: String?
    @Published public var isGeneratingOutline: Bool = false
    @Published public var outlineError: String?
    @Published public private(set) var canUndoOutline: Bool = false
    @Published public private(set) var canRedoOutline: Bool = false
    @Published public var annotChapterFilter: OutlineChapterFilter?

    @Published public var pageReferences: [PageReferenceItem] = []
    @Published public var layoutBlocksByPage: [Int: [LayoutBlock]] = [:]

    @Published public var showInlineFindBar: Bool = false
    @Published public var searchQuery: String = ""
    @Published public var searchHistory: [String] = []
    @Published public var inDocHits: [InDocSearchHit] = []
    @Published public var activeHitIndex: Int = -1
    @Published public var crossDocHits: [GlobalSearchHit] = []
    @Published public var isSearching: Bool = false

    @Published public var textSelection: TextSelectionResult?
    @Published public var cropCapture: CropCaptureResult?
    @Published public var isBusyCropAction: Bool = false

    @Published public var pendingNoteQuote: String?
    @Published public var pendingChatQuote: String?
    @Published public var pendingChatImageBase64: String?
    @Published public var pendingTranslateText: String?
    @Published public var notesPanelReloadToken: Int = 0
    @Published public var chatPanelReloadToken: Int = 0
    @Published public var isConceptsFullscreen: Bool = false

    @Published public var showSidebar: Bool = true
    @Published public var sidebarTab: ReaderSidebarTab = .outline
    @Published public var activeRightPanel: ReaderRightPanel?
    @Published public var isSplitReading: Bool = false
    @Published public var splitDocument: LibraryDoc?

    private weak var appState: AppState?
    private var readerRepo: ReaderRepo?
    private var isLoaded: Bool = false
    private var recognition: Task<Void, Never>?
    private var loadedLayoutPages: Set<Int> = []
    private var ocrTextCache: [Int: PageTextModel?] = [:]
    private var stampImageCache: [String: UIImage] = [:]
    private var outlineImageCache: [String: UIImage] = [:]

    private var undoStack: [[StoredAnnot]] = []
    private var redoStack: [[StoredAnnot]] = []
    private var outlineUndoStack: [[OutlineNode]] = []
    private var outlineRedoStack: [[OutlineNode]] = []
    private let maxUndoDepth: Int = 50
    private var eraseSessionSnapshot: [StoredAnnot]?
    private var eraseSessionDidMutate: Bool = false

    private var saveSessionTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var highlightFlashTask: Task<Void, Never>?
    private static let searchHistoryKey = "mud.reader.searchHistory"

    public init(document: LibraryDoc) {
        self.document = document
        self.session = ReaderSession(
            sha256: document.sha256,
            src: document.src,
            title: document.title,
            page: document.lastPage
        )
        self.currentPage = max(0, document.lastPage)
    }

    public var activeColorPreset: AnnotColorPreset {
        if let hit = annotColors.first(where: { $0.id == activeColorId }) {
            return hit
        }
        return annotColors.first ?? AnnotColorPreset(
            id: 1,
            name: "黄",
            rgb: [1.0, 0.922, 0.349],
            opacity: 0.63
        )
    }

    public var activeOutlineNodes: [OutlineNode] {
        if let setId = activeOutlineSetId,
           let found = outlineSets.first(where: { $0.id == setId }) {
            return found.items
        }
        return builtinOutline
    }

    public var isUsingCustomOutlineSet: Bool {
        guard let setId = activeOutlineSetId else { return false }
        return outlineSets.contains(where: { $0.id == setId })
    }

    // MARK: - Document Loading & Session

    public func load(appState: AppState, initialPage: Int? = nil) {
        cancelRecognition()
        self.appState = appState
        self.readerRepo = appState.readerRepo
        guard !isLoaded else {
            if let page = initialPage {
                jumpToPage(page)
            }
            return
        }
        isLoaded = true

        let repo = appState.readerRepo
        let colors = repo.loadAnnotColors()
        self.annotColors = colors
        if colors.contains(where: { $0.id == appState.settings.defaultAnnotColorId }) {
            self.activeColorId = appState.settings.defaultAnnotColorId
        } else {
            self.activeColorId = colors.first?.id ?? 1
        }

        let restored = repo.loadSession(
            sha256: document.sha256,
            fallbackSrc: document.src,
            fallbackTitle: document.title
        )
        self.session = restored
        self.zoom = min(max(restored.zoom, 0.4), 4.0)
        self.fitWidth = restored.fit != "manual"
        self.cropInsets = restored.crop

        self.annotations = repo.loadAnnotations(sha256: document.sha256)
        self.typesetAnnots = repo.loadTypesetAnnots(sha256: document.sha256)
        self.folds = repo.loadFolds(sha256: document.sha256)
        self.outlineSets = repo.loadOutlineSets(sha256: document.sha256)
        if let savedSetId = restored.outlineSetId,
           outlineSets.contains(where: { $0.id == savedSetId }) {
            self.activeOutlineSetId = savedSetId
        } else {
            self.activeOutlineSetId = nil
        }
        self.pageReferences = repo.loadPageReferences(sha256: document.sha256)
        self.searchHistory = (UserDefaults.standard.stringArray(forKey: Self.searchHistoryKey) ?? [])
        loadAllReflowDrafts()

        guard let pdfEngine = PdfEngine(url: document.fileURL) else {
            self.loadError = "无法打开 PDF 文件：\(document.fileURL.lastPathComponent)"
            return
        }
        self.engine = pdfEngine
        self.pageCount = pdfEngine.pageCount
        self.loadError = nil

        repo.savePageSizes(sha256: document.sha256, sizes: pdfEngine.pageSizes)
        self.builtinOutline = pdfEngine.extractOutline()

        let target = clampPage(initialPage ?? restored.page)
        self.currentPage = target
        self.session.page = target
        self.scrollTargetPage = target
        self.scrollTargetToken += 1

        prefetchLayoutsAround(target)
        saveSessionNow()
    }

    public func clampPage(_ page: Int) -> Int {
        guard pageCount > 0 else { return max(0, page) }
        return min(max(page, 0), pageCount - 1)
    }

    public func jumpToPage(_ page: Int, yPt: Double? = nil) {
        cancelRecognition()
        let clamped = clampPage(page)
        currentPage = clamped
        session.page = clamped
        scrollTargetPage = clamped
        if let yPt, let eng = engine {
            let h = max(1.0, eng.pageSize(at: clamped).height)
            scrollTargetYFraction = min(max(yPt / h, 0.0), 1.0)
            triggerHighlightFlash(pageIndex: clamped, yPt: yPt)
        } else {
            scrollTargetYFraction = nil
        }
        scrollTargetToken += 1
        textSelection = nil
        prefetchLayoutsAround(clamped)
        scheduleSessionSave()
    }

    public func triggerHighlightFlash(pageIndex: Int, yPt: Double?) {
        highlightFlashTask?.cancel()
        highlightFlashPage = pageIndex
        highlightFlashY = yPt
        highlightFlashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            self?.highlightFlashPage = nil
            self?.highlightFlashY = nil
        }
    }

    public func setCurrentPageFromScroll(_ page: Int) {
        let clamped = clampPage(page)
        guard clamped != currentPage else { return }
        currentPage = clamped
        session.page = clamped
        prefetchLayoutsAround(clamped)
        scheduleSessionSave()
    }

    public func toggleZoomLock() {
        if !session.zoomLocked && fitWidth { setZoom(1) }
        session.zoomLocked.toggle()
        scheduleSessionSave()
    }

    public func setZoom(_ nextZoom: Double, disableFitWidth: Bool = true) {
        guard !session.zoomLocked else { return }
        let clamped = min(max(nextZoom, 0.4), 4.0)
        zoom = clamped
        if disableFitWidth {
            fitWidth = false
        }
        session.zoom = clamped
        session.fit = fitWidth ? "width" : "manual"
        scheduleSessionSave()
    }

    public func zoomIn() {
        setZoom(zoom + 0.15)
    }

    public func zoomOut() {
        setZoom(zoom - 0.15)
    }

    public func toggleFitWidth() {
        guard !session.zoomLocked else { return }
        fitWidth.toggle()
        if fitWidth {
            zoom = 1.0
            session.zoom = 1.0
        }
        session.fit = fitWidth ? "width" : "manual"
        scheduleSessionSave()
    }

    public func updateCropInsets(_ insets: CropInsets) {
        cropInsets = insets
        session.crop = insets
        scheduleSessionSave()
    }

    public func beginVisualCrop() {
        draftCropInsets = cropInsets
        isVisualCropping = true
        textSelection = nil
        cropCapture = nil
        selectedAnnot = nil
        selectedTypesetAnnot = nil
    }

    public func cancelVisualCrop() {
        isVisualCropping = false
        draftCropInsets = cropInsets
    }

    public func resetVisualCrop() {
        draftCropInsets = CropInsets()
        updateCropInsets(CropInsets())
        isVisualCropping = false
        appState?.showToast("已恢复整页显示")
    }

    public func confirmVisualCrop() {
        updateCropInsets(draftCropInsets)
        isVisualCropping = false
        appState?.showToast("已应用页边裁剪")
    }

    public func selectColor(_ preset: AnnotColorPreset) {
        activeColorId = preset.id
        inkUseDarkInk = false
        appState?.updateSettings { settings in
            settings.defaultAnnotColorId = preset.id
        }
    }

    public var effectiveInkPreset: AnnotColorPreset {
        if inkUseDarkInk {
            return AnnotColorPreset(id: 0, name: "深墨", rgb: [0.12, 0.14, 0.18], opacity: 0.94)
        }
        return activeColorPreset
    }

    public func setToolMode(_ mode: ReaderToolMode) {
        cancelRecognition()
        toolMode = mode
        if mode != .browse {
            isPanMode = false
            textSelection = nil
        }
        if mode != .cropBox {
            cropCapture = nil
        }
    }

    public func togglePanMode() {
        isPanMode.toggle()
        if isPanMode {
            toolMode = .browse
            textSelection = nil
            cropCapture = nil
        }
    }

    public func updateSidebarScroll(tab: ReaderSidebarTab, index: Int) {
        let clamped = max(0, index)
        switch tab {
        case .outline:
            guard session.sidebarOutlineScroll != clamped else { return }
            session.sidebarOutlineScroll = clamped
        case .thumbs:
            guard session.sidebarThumbsScroll != clamped else { return }
            session.sidebarThumbsScroll = clamped
        case .annots:
            guard session.sidebarAnnotsScroll != clamped else { return }
            session.sidebarAnnotsScroll = clamped
        case .search:
            return
        }
        scheduleSessionSave()
    }

    public func toggleRightPanel(_ panel: ReaderRightPanel) {
        if activeRightPanel == panel {
            activeRightPanel = nil
        } else {
            activeRightPanel = panel
        }
        refreshPageReferences()
    }

    public func toggleSplitReading() {
        isSplitReading.toggle()
        if isSplitReading && splitDocument == nil {
            splitDocument = document
        }
    }

    public func scheduleSessionSave() {
        saveSessionTask?.cancel()
        saveSessionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveSessionNow()
        }
    }

    public func saveSessionNow() {
        saveSessionTask?.cancel()
        guard let repo = readerRepo else { return }
        session.page = currentPage
        session.zoom = zoom
        session.fit = fitWidth ? "width" : "manual"
        session.crop = cropInsets
        session.outlineSetId = activeOutlineSetId
        repo.saveSession(session)
    }

    // MARK: - Layout Cache & Page References

    func cancelRecognition() {
        recognition?.cancel()
        recognition = nil
    }

    func selectLayoutBlock(page: Int, at point: Point2D) {
        cancelRecognition()
        selectedAnnot = nil
        textSelection = nil
        cropCapture = nil
        ensureLayoutBlocksLoaded(for: page)
        guard let blocks = layoutBlocksByPage[page], !blocks.isEmpty else {
            recognizePageIfNeeded(page, selecting: point)
            return
        }
        if let block = LayoutBlock.hit(blocks, at: point) {
            textSelection = block.selection(page: page)
        }
    }

    func recognizePageIfNeeded(_ page: Int, selecting point: Point2D? = nil) {
        ensureLayoutBlocksLoaded(for: page)
        guard layoutBlocksByPage[page]?.isEmpty != false,
              let engine, let repo = readerRepo, (0..<engine.pageCount).contains(page) else { return }
        cancelRecognition()
        let sha = document.sha256
        appState?.showToast("正在识别第 \(page + 1) 页版面")
        recognition = Task { [weak self] in
            do {
                try Task.checkCancellation()
                var lines = engine.extractPageTextModel(at: page).lines.map { PageLayout.Line(text: $0.text, rect: $0.bbox) }
                if lines.isEmpty {
                    let size = engine.pageSize(at: page)
                    let scale = min(3, 2400 / max(size.width, size.height))
                    guard scale >= 0.5, let image = engine.renderPage(at: page, scale: CGFloat(scale))?.cgImage else {
                        self?.appState?.showToast("无法渲染此页进行识别")
                        return
                    }
                    lines = try await PageLayout.recognize(image: image, size: size)
                }
                try Task.checkCancellation()
                guard let self, self.engine === engine, self.readerRepo === repo else { return }
                let blocks = PageLayout.blocks(lines)
                guard !blocks.isEmpty else {
                    self.appState?.showToast("本页未识别到文字块")
                    return
                }
                let saved = try repo.cacheLocalLayout(blocks, sha256: sha, page: page)
                let effective = saved.isEmpty ? blocks : saved
                self.layoutBlocksByPage[page] = effective
                self.ocrTextCache.removeValue(forKey: page)
                if let point, let block = LayoutBlock.hit(effective, at: point) {
                    self.textSelection = block.selection(page: page)
                }
                self.appState?.showToast("第 \(page + 1) 页识别到 \(effective.count) 个版面框")
            } catch {
                if !Task.isCancelled { self?.appState?.showToast("版面识别失败：\(error.localizedDescription)") }
            }
        }
    }

    func captureSelectedBlock() {
        guard let selection = textSelection else { return }
        captureCrop(pageIndex: selection.pageIndex, rectPt: selection.boundingRect)
        if cropCapture != nil { textSelection = nil }
    }

    func markSelectedBlock() {
        guard let selection = textSelection else { return }
        let r = selection.boundingRect
        _ = addAnnotation(pageIndex: selection.pageIndex, type: "Square",
                          quads: [.fromRect(x0: r.x, y0: r.y, x1: r.right, y1: r.bottom)],
                          contents: "", squareStyle: "stroke")
        textSelection = nil
    }

    public func ensureLayoutBlocksLoaded(for pageIndex: Int) {
        guard pageIndex >= 0, pageIndex < max(1, pageCount) else { return }
        guard !loadedLayoutPages.contains(pageIndex), let repo = readerRepo else { return }
        loadedLayoutPages.insert(pageIndex)
        let blocks = repo.loadPageLayoutBlocks(sha256: document.sha256, pageIndex: pageIndex)
        if !blocks.isEmpty {
            layoutBlocksByPage[pageIndex] = blocks
        }
    }

    public func prefetchLayoutsAround(_ pageIndex: Int) {
        let low = max(0, pageIndex - 1)
        let high = min(max(0, pageCount - 1), pageIndex + 1)
        if low <= high {
            for p in low...high {
                ensureLayoutBlocksLoaded(for: p)
            }
        }
    }

    public func refreshPageReferences() {
        guard let repo = readerRepo else { return }
        pageReferences = repo.loadPageReferences(sha256: document.sha256)
    }

    public func references(for pageIndex: Int) -> [PageReferenceItem] {
        pageReferences.filter { $0.pageIndex == pageIndex }
    }

    public func annotations(for pageIndex: Int) -> [StoredAnnot] {
        annotations.filter { $0.pageIndex == pageIndex }
    }

    public func colorPreset(for annot: StoredAnnot) -> AnnotColorPreset? {
        if let cid = annot.colorId, let hit = annotColors.first(where: { $0.id == cid }) {
            return hit
        }
        return nil
    }

    public func resolvedColorRgb(for annot: StoredAnnot) -> [Double] {
        if let rgb = annot.colorRgb, rgb.count >= 3 {
            return rgb
        }
        if let preset = colorPreset(for: annot) {
            return preset.rgb
        }
        return [1.0, 0.922, 0.349]
    }

    public func resolvedOpacity(for annot: StoredAnnot) -> Double {
        if let op = annot.opacity {
            return min(max(op, 0.1), 1.0)
        }
        if let preset = colorPreset(for: annot) {
            return preset.opacity
        }
        return annot.isInk ? 0.95 : 0.48
    }

    // MARK: - Annotations & Undo / Redo

    private func pushUndoSnapshot(_ snapshot: [StoredAnnot]? = nil) {
        undoStack.append(snapshot ?? annotations)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst(undoStack.count - maxUndoDepth)
        }
        redoStack.removeAll()
        syncUndoFlags()
    }

    private func syncUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    public func undoAnnotations() {
        guard let prev = undoStack.popLast(), let repo = readerRepo else { return }
        redoStack.append(annotations)
        let synced = repo.replaceDocumentAnnotations(sha256: document.sha256, items: prev)
        annotations = synced
        selectedAnnot = nil
        syncUndoFlags()
    }

    public func redoAnnotations() {
        guard let next = redoStack.popLast(), let repo = readerRepo else { return }
        undoStack.append(annotations)
        let synced = repo.replaceDocumentAnnotations(sha256: document.sha256, items: next)
        annotations = synced
        selectedAnnot = nil
        syncUndoFlags()
    }

    @discardableResult
    public func addAnnotation(
        pageIndex: Int,
        type: String,
        quads: [QuadPt],
        contents: String = "",
        squareStyle: String? = nil,
        colorOverride: AnnotColorPreset? = nil
    ) -> StoredAnnot? {
        guard !quads.isEmpty, let repo = readerRepo else { return nil }
        pushUndoSnapshot()
        let preset = colorOverride ?? activeColorPreset
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let draft = StoredAnnot(
            id: 0,
            sha256: document.sha256,
            pageIndex: pageIndex,
            type: type,
            quads: quads,
            colorRgb: preset.rgb,
            opacity: preset.opacity,
            colorId: preset.id,
            squareStyle: squareStyle,
            contents: contents,
            createdAt: now
        )
        let saved = repo.insertAnnotation(draft)
        annotations.append(saved)
        return saved
    }

    @discardableResult
    public func addInkStroke(pageIndex: Int, points: [InkPointPt], widthPt: Double) -> StoredAnnot? {
        guard !points.isEmpty, let repo = readerRepo else { return nil }
        pushUndoSnapshot()
        let stroke = InkGeometry.buildStroke(points: points, size: widthPt)
        let quad = InkGeometry.boundingQuad(stroke)
        let encoded = InkGeometry.encodeContents(stroke)
        let preset = effectiveInkPreset
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let draft = StoredAnnot(
            id: 0,
            sha256: document.sha256,
            pageIndex: pageIndex,
            type: "Ink",
            quads: [quad],
            colorRgb: preset.rgb,
            opacity: 0.92,
            colorId: preset.id > 0 ? preset.id : nil,
            squareStyle: nil,
            contents: encoded,
            createdAt: now
        )
        let saved = repo.insertAnnotation(draft)
        annotations.append(saved)
        return saved
    }

    public func eraseInkInsideLasso(pageIndex: Int, polygon: [Point2D]) {
        guard polygon.count >= 3, let repo = readerRepo else { return }
        var removedIds: [Int64] = []
        for annot in annotations where annot.pageIndex == pageIndex && annot.isInk {
            if let stroke = InkGeometry.decodeContents(annot.contents) {
                let hit = stroke.points.contains { pt in
                    Self.pointInPolygon(Point2D(x: pt.x, y: pt.y), polygon: polygon)
                }
                if hit {
                    removedIds.append(annot.id)
                }
            }
        }
        guard !removedIds.isEmpty else { return }
        pushUndoSnapshot()
        let idSet = Set(removedIds)
        for id in removedIds {
            repo.deleteAnnotation(id: id)
        }
        annotations.removeAll { idSet.contains($0.id) }
        if let sel = selectedAnnot, idSet.contains(sel.id) {
            selectedAnnot = nil
        }
        appState?.showToast("已删除 \(removedIds.count) 笔手写", kind: "annot")
    }

    private static func pointInPolygon(_ p: Point2D, polygon: [Point2D]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i]
            let pj = polygon[j]
            let intersects = ((pi.y > p.y) != (pj.y > p.y))
                && (p.x < (pj.x - pi.x) * (p.y - pi.y) / ((pj.y - pi.y) == 0 ? 1e-9 : (pj.y - pi.y)) + pi.x)
            if intersects { inside.toggle() }
            j = i
        }
        return inside
    }

    // MARK: - Stamp (Image Annotation) & TypesetAnnots

    public func loadStampImage(assetId: String) -> UIImage? {
        if let cached = stampImageCache[assetId] { return cached }
        guard let asset = appState?.workspaceRepo.loadNoteImage(id: assetId),
              let img = UIImage(data: asset.data) else { return nil }
        stampImageCache[assetId] = img
        return img
    }

    @discardableResult
    public func createStampAnnotation(pageIndex: Int, rectPt: RectPt, image: UIImage) -> StoredAnnot? {
        guard let pngData = image.pngData(), let repo = readerRepo, let ws = appState?.workspaceRepo else { return nil }
        let assetId = ws.saveNoteImage(
            sha256: document.sha256,
            mime: "image/png",
            width: Int(image.size.width * image.scale),
            height: Int(image.size.height * image.scale),
            data: pngData
        )
        stampImageCache[assetId] = image
        let quad = QuadPt.fromRect(x0: rectPt.x, y0: rectPt.y, x1: rectPt.right, y1: rectPt.bottom)
        pushUndoSnapshot()
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let draft = StoredAnnot(
            id: 0,
            sha256: document.sha256,
            pageIndex: pageIndex,
            type: "Stamp",
            quads: [quad],
            colorRgb: nil,
            opacity: 1.0,
            colorId: nil,
            squareStyle: nil,
            contents: "mud-img:\(assetId)",
            createdAt: now
        )
        let saved = repo.insertAnnotation(draft)
        annotations.append(saved)
        selectedAnnot = saved
        appState?.showToast("已添加贴图注释", kind: "annot")
        return saved
    }

    public func pasteClipboardImageAsStamp(on pageIndex: Int? = nil) {
        guard let img = UIPasteboard.general.image else {
            appState?.showToast("剪贴板中没有图片", kind: "annot", isError: true)
            return
        }
        let targetPage = clampPage(pageIndex ?? currentPage)
        let sz = engine?.pageSize(at: targetPage) ?? PageSizePt(width: 595, height: 842)
        let aspect = Double(max(1, img.size.height)) / Double(max(1, img.size.width))
        let w = min(sz.width * 0.42, 240.0)
        let h = min(max(40.0, w * aspect), sz.height * 0.45)
        let rect = RectPt(x: max(16, (sz.width - w) * 0.5), y: max(24, (sz.height - h) * 0.35), w: w, h: h)
        _ = createStampAnnotation(pageIndex: targetPage, rectPt: rect, image: img)
    }

    public func updateStampRect(annotId: Int64, newRect: RectPt) {
        guard let idx = annotations.firstIndex(where: { $0.id == annotId }),
              let repo = readerRepo else { return }
        pushUndoSnapshot()
        var target = annotations[idx]
        target.quads = [QuadPt.fromRect(x0: newRect.x, y0: newRect.y, x1: newRect.right, y1: newRect.bottom)]
        repo.updateAnnotation(target)
        annotations[idx] = target
        if selectedAnnot?.id == annotId {
            selectedAnnot = target
        }
    }

    public func typesetAnnots(for pageIndex: Int) -> [TypesetAnnot] {
        typesetAnnots.filter { $0.pageIndex == pageIndex }
    }

    public func typesetAnnots(for pageIndex: Int, foldIndex: Int) -> [TypesetAnnot] {
        typesetAnnots.filter { $0.pageIndex == pageIndex && $0.foldIndex == foldIndex }
    }

    public func addTypesetAnnot(
        pageIndex: Int,
        foldIndex: Int,
        type: String = "Highlight",
        text: String,
        colorOverride: AnnotColorPreset? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = colorOverride ?? activeColorPreset
        let item = TypesetAnnot(
            id: UUID().uuidString,
            pageIndex: pageIndex,
            foldIndex: foldIndex,
            type: type,
            quads: [],
            colorRgb: preset.rgb,
            opacity: preset.opacity,
            text: trimmed
        )
        typesetAnnots.append(item)
        readerRepo?.saveTypesetAnnots(sha256: document.sha256, items: typesetAnnots)
        selectedTypesetAnnot = item
        appState?.showToast("已添加译文批注", kind: "annot")
    }

    public func updateTypesetAnnotColor(_ annot: TypesetAnnot, preset: AnnotColorPreset) {
        guard let idx = typesetAnnots.firstIndex(where: { $0.id == annot.id }) else { return }
        typesetAnnots[idx].colorRgb = preset.rgb
        typesetAnnots[idx].opacity = preset.opacity
        readerRepo?.saveTypesetAnnots(sha256: document.sha256, items: typesetAnnots)
        if selectedTypesetAnnot?.id == annot.id {
            selectedTypesetAnnot = typesetAnnots[idx]
        }
    }

    public func toggleTypesetAnnotType(_ annot: TypesetAnnot) {
        guard let idx = typesetAnnots.firstIndex(where: { $0.id == annot.id }) else { return }
        typesetAnnots[idx].type = (typesetAnnots[idx].type == "Underline") ? "Highlight" : "Underline"
        readerRepo?.saveTypesetAnnots(sha256: document.sha256, items: typesetAnnots)
        if selectedTypesetAnnot?.id == annot.id {
            selectedTypesetAnnot = typesetAnnots[idx]
        }
    }

    public func deleteTypesetAnnot(_ annot: TypesetAnnot) {
        typesetAnnots.removeAll { $0.id == annot.id }
        readerRepo?.saveTypesetAnnots(sha256: document.sha256, items: typesetAnnots)
        if selectedTypesetAnnot?.id == annot.id {
            selectedTypesetAnnot = nil
        }
    }

    public func beginEraseSession() {
        eraseSessionSnapshot = annotations
        eraseSessionDidMutate = false
    }

    public func eraseInkAt(pageIndex: Int, point: Point2D, radiusPt: Double = 11.0) {
        guard let repo = readerRepo else { return }
        var removedIds: [Int64] = []
        for annot in annotations where annot.pageIndex == pageIndex && annot.isInk {
            if let stroke = InkGeometry.decodeContents(annot.contents),
               InkGeometry.hitsPoint(stroke, x: point.x, y: point.y, radiusPt: radiusPt) {
                removedIds.append(annot.id)
            }
        }
        guard !removedIds.isEmpty else { return }
        if !eraseSessionDidMutate {
            pushUndoSnapshot(eraseSessionSnapshot ?? annotations)
            eraseSessionDidMutate = true
        }
        let idSet = Set(removedIds)
        for id in removedIds {
            repo.deleteAnnotation(id: id)
        }
        annotations.removeAll { idSet.contains($0.id) }
        if let sel = selectedAnnot, idSet.contains(sel.id) {
            selectedAnnot = nil
        }
    }

    public func endEraseSession() {
        eraseSessionSnapshot = nil
        eraseSessionDidMutate = false
    }

    func editAnnotation(_ original: StoredAnnot, text: String) -> Bool {
        guard selectedAnnot == original, original.sha256 == document.sha256,
              let repo = readerRepo, let updated = try? repo.editContents(of: original, to: text) else { return false }
        pushUndoSnapshot()
        replaceAnnotInMemory(updated)
        selectedAnnot = updated
        return true
    }

    public func updateSelectedAnnotColor(_ preset: AnnotColorPreset) {
        guard var target = selectedAnnot, let repo = readerRepo else { return }
        pushUndoSnapshot()
        target.colorRgb = preset.rgb
        target.opacity = target.isInk ? 0.92 : preset.opacity
        target.colorId = preset.id
        repo.updateAnnotation(target)
        replaceAnnotInMemory(target)
        selectedAnnot = target
    }

    public func updateSelectedAnnotType(_ newType: String) {
        guard var target = selectedAnnot, target.canEditContents, let repo = readerRepo else { return }
        guard target.type != newType else { return }
        pushUndoSnapshot()
        target.type = newType
        if newType == "Square" && target.squareStyle == nil {
            target.squareStyle = squareFilled ? "fill" : "stroke"
        }
        repo.updateAnnotation(target)
        replaceAnnotInMemory(target)
        selectedAnnot = target
    }

    public func toggleSelectedSquareStyle() {
        guard var target = selectedAnnot, target.type == "Square", let repo = readerRepo else { return }
        pushUndoSnapshot()
        target.squareStyle = (target.squareStyle == "fill") ? "stroke" : "fill"
        repo.updateAnnotation(target)
        replaceAnnotInMemory(target)
        selectedAnnot = target
    }

    public func deleteAnnotation(_ annot: StoredAnnot) {
        guard let repo = readerRepo else { return }
        pushUndoSnapshot()
        repo.deleteAnnotation(id: annot.id)
        annotations.removeAll { $0.id == annot.id }
        if selectedAnnot?.id == annot.id {
            selectedAnnot = nil
        }
    }

    public func deleteSelectedAnnot() {
        guard let target = selectedAnnot else { return }
        deleteAnnotation(target)
    }

    public func selectAndJumpToAnnotation(_ annot: StoredAnnot) {
        selectedAnnot = annot
        jumpToPage(annot.pageIndex)
    }

    public func hitTestAnnotation(pageIndex: Int, point: Point2D) -> StoredAnnot? {
        let candidates = annotations.filter { $0.pageIndex == pageIndex }.reversed()
        for annot in candidates {
            if annot.isInk {
                if let stroke = InkGeometry.decodeContents(annot.contents),
                   InkGeometry.hitsPoint(stroke, x: point.x, y: point.y, radiusPt: 10.0) {
                    return annot
                }
            } else {
                for q in annot.quads {
                    let pad = 4.0
                    if point.x >= q.minX - pad && point.x <= q.maxX + pad &&
                        point.y >= q.minY - pad && point.y <= q.maxY + pad {
                        return annot
                    }
                }
            }
        }
        return nil
    }

    private func replaceAnnotInMemory(_ updated: StoredAnnot) {
        if let idx = annotations.firstIndex(where: { $0.id == updated.id }) {
            annotations[idx] = updated
        }
    }

    // MARK: - Selection, Crop & Interactions

    public func handleTapOnPage(pageIndex: Int, pdfPoint: Point2D) {
        cancelRecognition()
        cropCapture = nil
        selectedTypesetAnnot = nil
        if let hit = hitTestAnnotation(pageIndex: pageIndex, point: pdfPoint) {
            selectedAnnot = hit
            textSelection = nil
        } else {
            selectedAnnot = nil
            textSelection = nil
        }
    }

    public func handleDragRect(pageIndex: Int, rectPt: RectPt) {
        cancelRecognition()
        guard rectPt.w >= 4, rectPt.h >= 4 else { return }
        selectedAnnot = nil
        selectedTypesetAnnot = nil
        switch toolMode {
        case .square:
            let quad = QuadPt.fromRect(x0: rectPt.x, y0: rectPt.y, x1: rectPt.right, y1: rectPt.bottom)
            _ = addAnnotation(
                pageIndex: pageIndex,
                type: "Square",
                quads: [quad],
                contents: "",
                squareStyle: squareFilled ? "fill" : "stroke"
            )
        case .cropBox:
            captureCrop(pageIndex: pageIndex, rectPt: rectPt)
        case .highlight:
            if let sel = extractTextSelection(pageIndex: pageIndex, rectPt: rectPt) {
                _ = addAnnotation(pageIndex: pageIndex, type: "Highlight", quads: sel.quads, contents: sel.text)
            } else {
                let quad = QuadPt.fromRect(x0: rectPt.x, y0: rectPt.y, x1: rectPt.right, y1: rectPt.bottom)
                _ = addAnnotation(pageIndex: pageIndex, type: "Highlight", quads: [quad], contents: "")
            }
        case .underline:
            if let sel = extractTextSelection(pageIndex: pageIndex, rectPt: rectPt) {
                _ = addAnnotation(pageIndex: pageIndex, type: "Underline", quads: sel.quads, contents: sel.text)
            } else {
                let quad = QuadPt.fromRect(x0: rectPt.x, y0: rectPt.y, x1: rectPt.right, y1: rectPt.bottom)
                _ = addAnnotation(pageIndex: pageIndex, type: "Underline", quads: [quad], contents: "")
            }
        case .browse:
            if let sel = extractTextSelection(pageIndex: pageIndex, rectPt: rectPt) {
                textSelection = sel
            } else {
                textSelection = nil
            }
        case .ink, .eraser, .inkLasso:
            break
        }
    }

    private func loadEffectiveTextModel(pageIndex: Int) -> PageTextModel {
        let source = appState?.settings.textSource ?? "auto"
        if source == "mineru" {
            return loadCachedOcrModel(pageIndex: pageIndex) ?? PageTextModel(pageIndex: pageIndex, chars: [], lines: [])
        }
        let native = engine?.extractPageTextModel(at: pageIndex) ?? PageTextModel(pageIndex: pageIndex, chars: [], lines: [])
        if source == "native" || !native.chars.isEmpty {
            return native
        }
        return loadCachedOcrModel(pageIndex: pageIndex) ?? native
    }

    private func loadCachedOcrModel(pageIndex: Int) -> PageTextModel? {
        if let cached = ocrTextCache[pageIndex] {
            return cached
        }
        let loaded = readerRepo?.loadOcrPageText(sha256: document.sha256, pageIndex: pageIndex)
        ocrTextCache[pageIndex] = loaded
        return loaded
    }

    public func extractTextSelection(pageIndex: Int, rectPt: RectPt) -> TextSelectionResult? {
        let model = loadEffectiveTextModel(pageIndex: pageIndex)
        guard !model.chars.isEmpty else { return nil }

        let picked = model.chars.filter { box in
            let cx = (box.quad.minX + box.quad.maxX) * 0.5
            let cy = (box.quad.minY + box.quad.maxY) * 0.5
            return cx >= rectPt.x - 2 && cx <= rectPt.right + 2 &&
                cy >= rectPt.y - 2 && cy <= rectPt.bottom + 2
        }
        guard !picked.isEmpty else { return nil }

        let groupedByLine = Dictionary(grouping: picked) { $0.lineIndex }
        let sortedLineKeys = groupedByLine.keys.sorted()
        var lineQuads: [QuadPt] = []
        var lineStrings: [String] = []

        for key in sortedLineKeys {
            guard let lineChars = groupedByLine[key]?.sorted(by: { $0.charIndexInPage < $1.charIndexInPage }),
                  !lineChars.isEmpty else { continue }
            let x0 = lineChars.map { $0.quad.minX }.min() ?? rectPt.x
            let y0 = lineChars.map { $0.quad.minY }.min() ?? rectPt.y
            let x1 = lineChars.map { $0.quad.maxX }.max() ?? rectPt.right
            let y1 = lineChars.map { $0.quad.maxY }.max() ?? rectPt.bottom
            lineQuads.append(QuadPt.fromRect(x0: x0, y0: y0, x1: max(x1, x0 + 1), y1: max(y1, y0 + 2)))
            lineStrings.append(String(lineChars.map { $0.char }))
        }

        let joined = lineStrings.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty, !lineQuads.isEmpty else { return nil }

        let minX = lineQuads.map { $0.minX }.min() ?? rectPt.x
        let minY = lineQuads.map { $0.minY }.min() ?? rectPt.y
        let maxX = lineQuads.map { $0.maxX }.max() ?? rectPt.right
        let maxY = lineQuads.map { $0.maxY }.max() ?? rectPt.bottom
        let bounds = RectPt(x: minX, y: minY, w: max(1, maxX - minX), h: max(1, maxY - minY))
        return TextSelectionResult(pageIndex: pageIndex, text: joined, quads: lineQuads, boundingRect: bounds)
    }

    private func captureCrop(pageIndex: Int, rectPt: RectPt) {
        guard let img = engine?.cropPageImage(at: pageIndex, rectPt: rectPt, scale: 2.0),
              let pngData = img.pngData() else {
            appState?.showToast("截取区域失败")
            return
        }
        cropCapture = CropCaptureResult(
            pageIndex: pageIndex,
            rectPt: rectPt,
            image: img,
            pngBase64: pngData.base64EncodedString()
        )
    }

    public func highlightCurrentSelection(colorOverride: AnnotColorPreset? = nil) {
        guard let sel = textSelection else { return }
        _ = addAnnotation(pageIndex: sel.pageIndex, type: "Highlight", quads: sel.quads, contents: sel.text, colorOverride: colorOverride)
        textSelection = nil
    }

    public func underlineCurrentSelection(wavy: Bool = false, colorOverride: AnnotColorPreset? = nil) {
        guard let sel = textSelection else { return }
        _ = addAnnotation(pageIndex: sel.pageIndex, type: wavy ? "Squiggly" : "Underline", quads: sel.quads, contents: sel.text, colorOverride: colorOverride)
        textSelection = nil
    }

    public func makeOriginalJumpLink(pageIndex: Int, yPt: Double? = nil) -> String {
        if let yPt {
            return "mud-jump://\(document.sha256)?page=\(pageIndex + 1)&y=\(Int(yPt.rounded()))"
        }
        return "mud-jump://\(document.sha256)?page=\(pageIndex + 1)"
    }

    public func copySelectionOriginalLink() {
        guard let sel = textSelection else { return }
        let link = makeOriginalJumpLink(pageIndex: sel.pageIndex, yPt: sel.boundingRect.y)
        UIPasteboard.general.string = link
        appState?.showToast("已复制原文链接（第 \(sel.pageIndex + 1) 页）")
        textSelection = nil
    }

    public func markSelectionAsConceptDefinition() {
        guard let sel = textSelection, let ws = appState?.workspaceRepo else { return }
        let clean = sel.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let conceptName = String(clean.split(whereSeparator: { $0.isNewline }).first ?? Substring(clean)).prefix(40)
        let def = ConceptDefinition(
            name: String(conceptName),
            page: sel.pageIndex,
            rects: sel.quads.map(\.rect),
            quote: clean,
            mention: false
        )
        ws.upsertConceptDefinition(sha256: document.sha256, def: def)
        textSelection = nil
        appState?.showToast("已标为名词定义：\(conceptName)")
    }

    public func foldCurrentSelection() {
        guard let sel = textSelection else { return }
        createFold(
            startPage: sel.pageIndex,
            startY: max(0, sel.boundingRect.y - 2),
            endPage: sel.pageIndex,
            endY: sel.boundingRect.bottom + 2,
            collapsed: true
        )
        textSelection = nil
    }

    public func insertBlankGapUnderSelection() {
        guard let sel = textSelection else { return }
        createBlankGap(pageIndex: sel.pageIndex, yPt: sel.boundingRect.bottom + 4, heightPt: 72, text: "")
        textSelection = nil
    }

    public func copyCurrentSelection() {
        guard let sel = textSelection else { return }
        UIPasteboard.general.string = sel.text
        appState?.showToast("已复制所选文本")
        textSelection = nil
    }

    public func lookupCurrentSelection() {
        guard let sel = textSelection else { return }
        appState?.openDictionary(query: sel.text)
        textSelection = nil
    }

    public func sendSelectionToTranslation() {
        guard let sel = textSelection else { return }
        pendingTranslateText = sel.text
        activeRightPanel = .translation
        textSelection = nil
    }

    public func sendSelectionToChat(newThread: Bool = false) {
        guard let sel = textSelection else { return }
        if newThread, let ws = appState?.workspaceRepo {
            let title = String(sel.text.prefix(24)).trimmingCharacters(in: .whitespacesAndNewlines)
            _ = ws.createChatThread(
                sha256: document.sha256,
                title: title.isEmpty ? "第 \(sel.pageIndex + 1) 页对话" : title,
                pageIndex: sel.pageIndex,
                quote: sel.text
            )
            chatPanelReloadToken += 1
        }
        pendingChatQuote = sel.text
        activeRightPanel = .chat
        textSelection = nil
    }

    public func sendSelectionToNotes() {
        guard let sel = textSelection else { return }
        pendingNoteQuote = sel.text
        activeRightPanel = .notes
        textSelection = nil
    }

    // MARK: - Selected Annot Quick Actions

    public func copySelectedAnnot() {
        guard let annot = selectedAnnot else { return }
        if annot.isImageStamp, let assetId = annot.imageAssetId, let img = loadStampImage(assetId: assetId) {
            UIPasteboard.general.image = img
            appState?.showToast("已复制贴图")
            return
        }
        let text = annot.contents.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty && !annot.isInk {
            UIPasteboard.general.string = text
            appState?.showToast("已复制批注文本")
        } else if let q = annot.quads.first, let img = engine?.cropPageImage(at: annot.pageIndex, rectPt: q.rect, scale: 2.0) {
            UIPasteboard.general.image = img
            appState?.showToast("已复制批注截图")
        }
    }

    public func sendSelectedAnnotToChat() {
        guard let annot = selectedAnnot else { return }
        if annot.isImageStamp, let assetId = annot.imageAssetId,
           let img = loadStampImage(assetId: assetId), let png = img.pngData() {
            pendingChatImageBase64 = png.base64EncodedString()
        } else if !annot.isInk && !annot.contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingChatQuote = annot.contents
        } else if let q = annot.quads.first,
                  let img = engine?.cropPageImage(at: annot.pageIndex, rectPt: q.rect, scale: 2.0),
                  let png = img.pngData() {
            pendingChatImageBase64 = png.base64EncodedString()
        }
        activeRightPanel = .chat
        selectedAnnot = nil
    }

    public func sendSelectedAnnotToNotes() {
        guard let annot = selectedAnnot else { return }
        if annot.isImageStamp, let assetId = annot.imageAssetId {
            pendingNoteQuote = "![](mud-img://\(assetId))\n（第 \(annot.pageIndex + 1) 页贴图）"
        } else if !annot.isInk && !annot.contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingNoteQuote = annot.contents
        } else if let q = annot.quads.first,
                  let img = engine?.cropPageImage(at: annot.pageIndex, rectPt: q.rect, scale: 2.0),
                  let png = img.pngData(),
                  let ws = appState?.workspaceRepo {
            let assetId = ws.saveNoteImage(
                sha256: document.sha256,
                mime: "image/png",
                width: Int(img.size.width * img.scale),
                height: Int(img.size.height * img.scale),
                data: png
            )
            pendingNoteQuote = "![](mud-img://\(assetId))\n（第 \(annot.pageIndex + 1) 页批注）"
        }
        activeRightPanel = .notes
        selectedAnnot = nil
    }

    // MARK: - Crop Marquee Actions

    public func sendCropToChat(newThread: Bool = false) {
        guard let capture = cropCapture else { return }
        if newThread, let ws = appState?.workspaceRepo {
            _ = ws.createChatThread(
                sha256: document.sha256,
                title: "第 \(capture.pageIndex + 1) 页截图对话",
                pageIndex: capture.pageIndex,
                quote: ""
            )
            chatPanelReloadToken += 1
        }
        pendingChatImageBase64 = capture.pngBase64
        activeRightPanel = .chat
        cropCapture = nil
    }

    public func sendCropToNotes() {
        guard let capture = cropCapture,
              let pngData = capture.image.pngData(),
              let ws = appState?.workspaceRepo else { return }
        let assetId = ws.saveNoteImage(
            sha256: document.sha256,
            mime: "image/png",
            width: Int(capture.image.size.width * capture.image.scale),
            height: Int(capture.image.size.height * capture.image.scale),
            data: pngData
        )
        let link = makeOriginalJumpLink(pageIndex: capture.pageIndex, yPt: capture.rectPt.y)
        pendingNoteQuote = "![](mud-img://\(assetId))\n[第 \(capture.pageIndex + 1) 页](\(link))"
        activeRightPanel = .notes
        cropCapture = nil
    }

    public func copyCropToPasteboard() {
        guard let capture = cropCapture else { return }
        UIPasteboard.general.image = capture.image
        appState?.showToast("已复制区域截图")
        cropCapture = nil
    }

    public func copyCropOriginalLink() {
        guard let capture = cropCapture else { return }
        let link = makeOriginalJumpLink(pageIndex: capture.pageIndex, yPt: capture.rectPt.y)
        UIPasteboard.general.string = link
        appState?.showToast("已复制原文链接（第 \(capture.pageIndex + 1) 页）")
        cropCapture = nil
    }

    public func markCropAsSquare(filled: Bool, colorOverride: AnnotColorPreset? = nil) {
        guard let capture = cropCapture else { return }
        let r = capture.rectPt
        let quad = QuadPt.fromRect(x0: r.x, y0: r.y, x1: r.right, y1: r.bottom)
        _ = addAnnotation(
            pageIndex: capture.pageIndex,
            type: "Square",
            quads: [quad],
            contents: "",
            squareStyle: filled ? "fill" : "stroke",
            colorOverride: colorOverride
        )
        cropCapture = nil
    }

    public func addCropAsStamp() {
        guard let capture = cropCapture else { return }
        _ = createStampAnnotation(pageIndex: capture.pageIndex, rectPt: capture.rectPt, image: capture.image)
        cropCapture = nil
    }

    public func foldCurrentCrop() {
        guard let capture = cropCapture else { return }
        createFold(
            startPage: capture.pageIndex,
            startY: max(0, capture.rectPt.y),
            endPage: capture.pageIndex,
            endY: capture.rectPt.bottom,
            collapsed: true
        )
        cropCapture = nil
    }

    public func insertBlankGapUnderCrop() {
        guard let capture = cropCapture else { return }
        createBlankGap(pageIndex: capture.pageIndex, yPt: capture.rectPt.bottom + 4, heightPt: 72, text: "")
        cropCapture = nil
    }

    public func translateCurrentCrop() {
        guard let capture = cropCapture, let settings = appState?.settings else { return }
        let pageIndex = capture.pageIndex
        let rect = capture.rectPt
        let base64 = capture.pngBase64
        cropCapture = nil
        isBusyCropAction = true
        appState?.showToast("正在翻译截图区域...", kind: "translate")
        Task { [weak self] in
            defer { self?.isBusyCropAction = false }
            do {
                let translated = try await LlmClient.streamTranslateImage(
                    imageBase64: base64,
                    settings: settings
                )
                guard let self, !translated.isEmpty else { return }
                let fold = FoldMark(
                    startPage: pageIndex,
                    startY: rect.bottom + 4,
                    endPage: pageIndex,
                    endY: rect.bottom + 4,
                    collapsed: false,
                    blank: true,
                    gapHeight: max(56, Double(translated.count) * 0.65),
                    text: translated,
                    boxX: rect.x,
                    boxW: rect.w,
                    blockBBox: [rect.x, rect.y, rect.right, rect.bottom]
                )
                self.folds.append(fold)
                self.persistFolds()
                self.appState?.showToast("截图翻译已插入页面", kind: "translate")
            } catch {
                self?.appState?.showToast("截图翻译失败：\(error.localizedDescription)", kind: "translate", isError: true)
            }
        }
    }

    public func addCropToImageOutline() {
        guard let capture = cropCapture, let pngData = capture.image.pngData(), let repo = readerRepo else { return }
        let imgId = UUID().uuidString.lowercased()
        repo.saveOutlineImageBlob(
            id: imgId,
            sha256: document.sha256,
            pageIndex: capture.pageIndex,
            rect: capture.rectPt,
            data: pngData
        )
        outlineImageCache[imgId] = capture.image
        let node = OutlineNode(
            title: "截图目录（第 \(capture.pageIndex + 1) 页）",
            page: capture.pageIndex,
            y: capture.rectPt.y,
            uri: "mud-img:\(imgId)"
        )
        appendOutlineNode(node)
        cropCapture = nil
        appState?.showToast("已添加到截图目录", kind: "outline")
    }

    public func recognizeCropToTextOutline() {
        guard let capture = cropCapture, let settings = appState?.settings else { return }
        let pageIndex = capture.pageIndex
        let yPt = capture.rectPt.y
        let base64 = capture.pngBase64
        cropCapture = nil
        isBusyCropAction = true
        appState?.showToast("正在识别截图标题...", kind: "outline")
        Task { [weak self] in
            defer { self?.isBusyCropAction = false }
            do {
                let prompt = settings.recognizePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "请只输出图片中的标题或核心文字（单行纯文本，不要任何解释、标点修饰或 Markdown）。"
                    : settings.recognizePrompt
                let recognized = try await LlmClient.streamTranslateImage(
                    imageBase64: base64,
                    prompt: prompt,
                    settings: settings
                )
                guard let self else { return }
                let firstLine = recognized
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? "第 \(pageIndex + 1) 页"
                let cleanTitle = String(firstLine.prefix(100))
                self.appendOutlineNode(OutlineNode(title: cleanTitle, page: pageIndex, y: yPt))
                self.appState?.showToast("已识别并加入目录：\(cleanTitle)", kind: "outline")
            } catch {
                self?.appState?.showToast("识别目录失败：\(error.localizedDescription)", kind: "outline", isError: true)
            }
        }
    }

    // MARK: - Folds & Translation Gaps

    public func createFold(
        startPage: Int,
        startY: Double,
        endPage: Int,
        endY: Double,
        collapsed: Bool = true
    ) {
        let sPage = min(startPage, endPage)
        let ePage = max(startPage, endPage)
        let sY = sPage == ePage ? min(startY, endY) : startY
        let eY = sPage == ePage ? max(startY, endY) : endY
        guard ePage > sPage || eY - sY >= 6 else { return }
        let fold = FoldMark(
            startPage: sPage,
            startY: sY,
            endPage: ePage,
            endY: eY,
            collapsed: collapsed,
            blank: false
        )
        folds.append(fold)
        persistFolds()
    }

    public func createBlankGap(pageIndex: Int, yPt: Double, heightPt: Double = 60, text: String = "") {
        let clampedY = max(0, yPt)
        let fold = FoldMark(
            startPage: pageIndex,
            startY: clampedY,
            endPage: pageIndex,
            endY: clampedY,
            collapsed: false,
            blank: true,
            gapHeight: max(28, heightPt),
            text: text
        )
        folds.append(fold)
        persistFolds()
    }

    public func toggleFoldCollapsed(at index: Int) {
        guard folds.indices.contains(index) else { return }
        folds[index].collapsed.toggle()
        persistFolds()
    }

    public func deleteFold(at index: Int) {
        guard folds.indices.contains(index) else { return }
        folds.remove(at: index)
        if editingFoldIndex == index { editingFoldIndex = nil }
        persistFolds()
    }

    public func updateFold(at index: Int, text: String, gapHeight: Double) {
        guard folds.indices.contains(index) else { return }
        folds[index].text = text
        folds[index].gapHeight = max(28, gapHeight)
        persistFolds()
    }

    public func retranslateFold(at index: Int) async {
        guard folds.indices.contains(index), let settings = appState?.settings else { return }
        let fold = folds[index]
        do {
            let translated: String
            if let bbox = fold.blockBBox, bbox.count == 4,
               let img = engine?.cropPageImage(
                at: fold.endPage,
                rectPt: RectPt(x: bbox[0], y: bbox[1], w: max(4, bbox[2] - bbox[0]), h: max(4, bbox[3] - bbox[1])),
                scale: 2.0
               ),
               let png = img.pngData() {
                translated = try await LlmClient.streamTranslateImage(
                    imageBase64: png.base64EncodedString(),
                    settings: settings
                )
            } else {
                let fallbackText = fold.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (engine?.extractPagePlainText(at: fold.endPage) ?? "")
                    : fold.text
                guard !fallbackText.isEmpty else { return }
                translated = try await LlmClient.translateText(settings: settings, sourceText: fallbackText, onDelta: { _ in })
            }
            guard folds.indices.contains(index), !translated.isEmpty else { return }
            folds[index].text = translated
            persistFolds()
            appState?.showToast("已完成单块重译", kind: "translate")
        } catch {
            appState?.showToast("重译失败：\(error.localizedDescription)", kind: "translate", isError: true)
        }
    }

    public func applyExternalFolds(_ updated: [FoldMark]) {
        folds = updated
        persistFolds()
    }

    public func persistFolds() {
        readerRepo?.saveFolds(sha256: document.sha256, folds: folds)
    }

    // MARK: - Reflow (Original Page Markdown Reflow)

    private func reflowDirURL() -> URL? {
        guard let dataDir = appState?.dataDir else { return nil }
        return dataDir
            .appendingPathComponent("reflow", isDirectory: true)
            .appendingPathComponent(document.sha256, isDirectory: true)
    }

    public func loadAllReflowDrafts() {
        guard let dir = reflowDirURL(),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        var loaded: [Int: ReflowPageDraft] = [:]
        for file in files where file.pathExtension.lowercased() == "json" {
            let stem = file.deletingPathExtension().lastPathComponent
            guard let page = Int(stem),
                  let data = try? Data(contentsOf: file),
                  let raw = String(data: data, encoding: .utf8),
                  let obj = MudJSON.parseDict(raw) else { continue }
            let md = ((obj["markdown"] as? String) ?? (obj["content"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !md.isEmpty else { continue }
            let visible = (obj["visible"] as? Bool) ?? true
            loaded[page] = ReflowPageDraft(markdown: md, visible: visible)
        }
        reflowDrafts = loaded
    }

    private func saveReflowDraft(_ draft: ReflowPageDraft, page: Int) {
        guard let dir = reflowDirURL() else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("\(page).json")
        let payload: [String: Any] = [
            "markdown": draft.markdown,
            "content": draft.markdown,
            "visible": draft.visible,
        ]
        let json = MudJSON.encodeObject(payload)
        try? json.data(using: .utf8)?.write(to: fileURL, options: .atomic)
    }

    public func toggleReflowVisible(page: Int, visible: Bool) {
        guard var draft = reflowDrafts[page] else { return }
        draft.visible = visible
        reflowDrafts[page] = draft
        saveReflowDraft(draft, page: page)
    }

    public func reflowPageWithModel(page: Int) async {
        guard let eng = engine, let settings = appState?.settings, (0..<eng.pageCount).contains(page) else { return }
        guard !reflowBusyPages.contains(page) else { return }
        reflowBusyPages.insert(page)
        defer { reflowBusyPages.remove(page) }

        guard let rendered = eng.renderPage(at: page, scale: 2.0),
              let pngData = rendered.pngData() else {
            appState?.showToast("渲染第 \(page + 1) 页失败", isError: true)
            return
        }

        appState?.showToast("正在重排第 \(page + 1) 页...", kind: "general")
        do {
            let prompt = settings.recognizePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? AppSettings.defaultRecognizePrompt
                : settings.recognizePrompt
            let md = try await LlmClient.streamTranslateImage(
                imageBase64: pngData.base64EncodedString(),
                prompt: prompt,
                settings: settings
            )
            let cleaned = md.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                appState?.showToast("第 \(page + 1) 页未转写出内容", isError: true)
                return
            }
            let draft = ReflowPageDraft(markdown: cleaned, visible: true)
            reflowDrafts[page] = draft
            saveReflowDraft(draft, page: page)
            appState?.showToast("第 \(page + 1) 页重排完成", kind: "general")
        } catch {
            appState?.showToast("重排第 \(page + 1) 页失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func reflowChapter(pages: Range<Int>) {
        Task { [weak self] in
            guard let self else { return }
            let clamped = max(0, pages.lowerBound)..<min(self.pageCount, pages.upperBound)
            guard !clamped.isEmpty else { return }
            for p in clamped.prefix(20) {
                await self.reflowPageWithModel(page: p)
            }
        }
    }

    public func restoreChapterOriginalPages(pages: Range<Int>) {
        let clamped = max(0, pages.lowerBound)..<min(pageCount, pages.upperBound)
        var count = 0
        for p in clamped where reflowDrafts[p]?.visible == true {
            toggleReflowVisible(page: p, visible: false)
            count += 1
        }
        if count > 0 {
            appState?.showToast("已恢复本章 \(count) 页原页显示")
        }
    }

    // MARK: - Cross-Panel Navigation & Document Info

    public func openNoteById(_ noteId: String) {
        if let ws = appState?.workspaceRepo {
            let existingRaw = ws.getSettingRaw("mud.notes.ui")
            var dict = MudJSON.parseDict(existingRaw)
                ?? existingRaw.flatMap { MudJSON.parseDict(MudJSON.decodeSettingString($0)) }
                ?? [:]
            dict["selectedNoteId"] = noteId
            ws.setSettingRaw("mud.notes.ui", value: MudJSON.encodeObject(dict))
        }
        notesPanelReloadToken += 1
        activeRightPanel = .notes
    }

    public func openChatThreadById(_ threadId: String) {
        if let ws = appState?.workspaceRepo {
            let all = ws.listChatThreads(sha256: nil)
            if let target = all.first(where: { $0.id == threadId }) {
                ws.renameChatThread(id: target.id, title: target.title)
            }
        }
        chatPanelReloadToken += 1
        activeRightPanel = .chat
    }

    public func openDocumentAndThread(sha256: String, threadId: String) {
        if sha256 == document.sha256 {
            openChatThreadById(threadId)
        } else {
            if let ws = appState?.workspaceRepo {
                let all = ws.listChatThreads(sha256: nil)
                if let target = all.first(where: { $0.id == threadId }) {
                    ws.renameChatThread(id: target.id, title: target.title)
                }
            }
            appState?.openDocumentBySha(sha256)
        }
    }

    public func buildDocumentInfo() -> DocumentInfoSummary {
        let attrs = engine?.document.documentAttributes ?? [:]
        func attrStr(_ key: PDFDocumentAttribute) -> String {
            (attrs[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let dateStr: String = {
            if let d = attrs[PDFDocumentAttribute.creationDateAttribute] as? Date {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd HH:mm"
                return df.string(from: d)
            }
            return "—"
        }()

        // 轻量水印检测：抽样前 5 页检查高频重复跨页文本或 Watermark 注释
        var watermarkHints: [String] = []
        if let eng = engine {
            let sampleN = min(5, eng.pageCount)
            var watermarkAnnotCount = 0
            var lineFreq: [String: Int] = [:]
            for i in 0..<sampleN {
                if let pdfPage = eng.document.page(at: i) {
                    for ann in pdfPage.annotations where ann.type?.lowercased().contains("watermark") == true {
                        watermarkAnnotCount += 1
                    }
                }
                let lines = Set(
                    eng.extractPagePlainText(at: i)
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { $0.count >= 4 && $0.count <= 48 }
                )
                for l in lines { lineFreq[l, default: 0] += 1 }
            }
            if watermarkAnnotCount > 0 {
                watermarkHints.append("检测到 \(watermarkAnnotCount) 个 Watermark 注释")
            }
            if sampleN >= 3 {
                let repeated = lineFreq.filter { $0.value == sampleN }.keys.sorted()
                if let hit = repeated.first {
                    watermarkHints.append("疑似页眉/水印重复文本：「\(hit.prefix(24))」")
                }
            }
        }
        let wmSummary = watermarkHints.isEmpty ? "未检测到明显水印特征" : watermarkHints.joined(separator: "；")

        return DocumentInfoSummary(
            fileName: document.fileURL.lastPathComponent,
            pageCount: max(pageCount, document.pageCount),
            fileSizeBytes: document.size,
            sha256: document.sha256,
            pdfTitle: attrStr(.titleAttribute).isEmpty ? document.title : attrStr(.titleAttribute),
            pdfAuthor: attrStr(.authorAttribute).isEmpty ? "—" : attrStr(.authorAttribute),
            pdfSubject: attrStr(.subjectAttribute).isEmpty ? "—" : attrStr(.subjectAttribute),
            pdfCreator: attrStr(.creatorAttribute).isEmpty ? "—" : attrStr(.creatorAttribute),
            pdfProducer: attrStr(.producerAttribute).isEmpty ? "—" : attrStr(.producerAttribute),
            creationDateText: dateStr,
            watermarkSummary: wmSummary
        )
    }

    // MARK: - Outlines (with Undo / Redo & Full GPUI Operations)

    private func pushOutlineUndoSnapshot() {
        outlineUndoStack.append(activeOutlineNodes)
        if outlineUndoStack.count > maxUndoDepth {
            outlineUndoStack.removeFirst(outlineUndoStack.count - maxUndoDepth)
        }
        outlineRedoStack.removeAll()
        syncOutlineUndoFlags()
    }

    private func syncOutlineUndoFlags() {
        canUndoOutline = !outlineUndoStack.isEmpty
        canRedoOutline = !outlineRedoStack.isEmpty
    }

    private func ensureEditableOutlineSetIndex() -> Int? {
        if let activeId = activeOutlineSetId,
           let idx = outlineSets.firstIndex(where: { $0.id == activeId }) {
            return idx
        }
        let created = createOutlineSet(name: "自定义目录", copyCurrent: !builtinOutline.isEmpty)
        return outlineSets.firstIndex(where: { $0.id == created.id })
    }

    private func mutateActiveOutline(_ transform: (inout [OutlineNode]) -> Bool) {
        var nodes = activeOutlineNodes
        let snapshot = nodes
        guard transform(&nodes) else { return }
        outlineUndoStack.append(snapshot)
        if outlineUndoStack.count > maxUndoDepth {
            outlineUndoStack.removeFirst(outlineUndoStack.count - maxUndoDepth)
        }
        outlineRedoStack.removeAll()
        syncOutlineUndoFlags()
        guard let idx = ensureEditableOutlineSetIndex() else { return }
        outlineSets[idx].items = nodes
        outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
    }

    public func undoOutline() {
        guard let prev = outlineUndoStack.popLast(),
              let idx = ensureEditableOutlineSetIndex() else { return }
        outlineRedoStack.append(outlineSets[idx].items)
        outlineSets[idx].items = prev
        outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        syncOutlineUndoFlags()
    }

    public func redoOutline() {
        guard let next = outlineRedoStack.popLast(),
              let idx = ensureEditableOutlineSetIndex() else { return }
        outlineUndoStack.append(outlineSets[idx].items)
        outlineSets[idx].items = next
        outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        syncOutlineUndoFlags()
    }

    public func selectOutlineSet(_ setId: String?) {
        activeOutlineSetId = setId
        outlineUndoStack.removeAll()
        outlineRedoStack.removeAll()
        syncOutlineUndoFlags()
        session.outlineSetId = setId
        scheduleSessionSave()
    }

    public func renameOutlineSet(id: String, newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = outlineSets.firstIndex(where: { $0.id == id }) else { return }
        outlineSets[idx].name = clean
        outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        appState?.showToast("已重命名目录方案", kind: "outline")
    }

    public func expandAllOutlineNodes() {
        setAllOutlineOpen(true)
    }

    public func collapseAllOutlineNodes() {
        setAllOutlineOpen(false)
    }

    private func setAllOutlineOpen(_ open: Bool) {
        func apply(_ nodes: [OutlineNode]) -> [OutlineNode] {
            nodes.map { n in
                var copy = n
                if !copy.children.isEmpty {
                    copy.open = open
                    copy.children = apply(copy.children)
                }
                return copy
            }
        }
        if let activeId = activeOutlineSetId,
           let idx = outlineSets.firstIndex(where: { $0.id == activeId }) {
            outlineSets[idx].items = apply(outlineSets[idx].items)
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        } else {
            builtinOutline = apply(builtinOutline)
        }
    }

    public func loadOutlineImage(uri: String?) -> UIImage? {
        guard let uri, uri.hasPrefix("mud-img:") else { return nil }
        let id = String(uri.dropFirst("mud-img:".count))
        if let cached = outlineImageCache[id] { return cached }
        guard let data = readerRepo?.loadOutlineImageBlob(id: id),
              let img = UIImage(data: data) else { return nil }
        outlineImageCache[id] = img
        return img
    }

    public func moveOutlineNodeUp(nodeId: String) {
        mutateActiveOutline { Self.moveNode(id: nodeId, delta: -1, in: &$0) }
    }

    public func moveOutlineNodeDown(nodeId: String) {
        mutateActiveOutline { Self.moveNode(id: nodeId, delta: 1, in: &$0) }
    }

    public func indentOutlineNode(nodeId: String) {
        mutateActiveOutline { Self.indentNode(id: nodeId, in: &$0) }
    }

    public func outdentOutlineNode(nodeId: String) {
        mutateActiveOutline { Self.outdentNode(id: nodeId, in: &$0) }
    }

    public func setOutlineNodeToCurrentPage(nodeId: String) {
        let targetPage = currentPage
        mutateActiveOutline { Self.updateNodePage(id: nodeId, page: targetPage, in: &$0) }
        appState?.showToast("已设为第 \(targetPage + 1) 页", kind: "outline")
    }

    public func copyOutlineSubtree(nodeId: String) {
        guard let node = Self.findNode(id: nodeId, in: activeOutlineNodes) else { return }
        func render(_ n: OutlineNode, depth: Int) -> [String] {
            let prefix = String(repeating: "  ", count: depth)
            var lines = ["\(prefix)- \(n.title) (p.\(n.page + 1))"]
            for c in n.children {
                lines.append(contentsOf: render(c, depth: depth + 1))
            }
            return lines
        }
        UIPasteboard.general.string = render(node, depth: 0).joined(separator: "\n")
        appState?.showToast("已复制目录子树", kind: "outline")
    }

    public func outlineChapterPageRange(for nodeId: String) -> Range<Int> {
        var flat: [OutlineNode] = []
        func flatten(_ list: [OutlineNode]) {
            for n in list {
                flat.append(n)
                flatten(n.children)
            }
        }
        flatten(activeOutlineNodes)
        guard let idx = flat.firstIndex(where: { $0.id == nodeId }) else {
            return currentPage..<min(max(pageCount, 1), currentPage + 1)
        }
        let start = clampPage(flat[idx].page)
        var end = max(pageCount, start + 1)
        if idx + 1 < flat.count {
            for next in flat[(idx + 1)...] {
                if next.page > start {
                    end = min(end, next.page)
                    break
                }
            }
        }
        return start..<max(start + 1, end)
    }

    public func annotationCount(in range: Range<Int>) -> Int {
        let aCount = annotations.filter { range.contains($0.pageIndex) }.count
        let tCount = typesetAnnots.filter { range.contains($0.pageIndex) }.count
        return aCount + tCount
    }

    public func generateSubOutline(for node: OutlineNode) async {
        guard !isGeneratingOutline, let settings = appState?.settings, let pdfEngine = engine else { return }
        let range = outlineChapterPageRange(for: node.id)
        let pages = Array(range.prefix(16))
        guard !pages.isEmpty else { return }
        isGeneratingOutline = true
        outlineError = nil
        defer { isGeneratingOutline = false }

        let repo = readerRepo
        let sha = document.sha256
        let sampled: [(page: Int, text: String)] = await Task.detached(priority: .userInitiated) {
            var collected: [(page: Int, text: String)] = []
            for p in pages {
                var text = pdfEngine.extractPagePlainText(at: p).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty, let ocr = repo?.loadOcrPageText(sha256: sha, pageIndex: p) {
                    text = ocr.lines.map { $0.text }.joined(separator: "\n")
                }
                if !text.isEmpty { collected.append((page: p, text: text)) }
            }
            return collected
        }.value

        guard !sampled.isEmpty else {
            appState?.showToast("该章节未提取到文本", kind: "outline", isError: true)
            return
        }
        do {
            let subNodes = try await LlmClient.generateOutline(settings: settings, sampledPages: sampled)
            mutateActiveOutline { nodes in
                Self.appendChildren(subNodes, toNodeId: node.id, in: &nodes)
            }
            appState?.showToast("已为「\(node.title)」生成 \(subNodes.count) 条子目录", kind: "outline")
        } catch {
            appState?.showToast("生成子目录失败：\(error.localizedDescription)", kind: "outline", isError: true)
        }
    }

    public func extractConceptsForChapter(node: OutlineNode) async {
        guard let settings = appState?.settings, let pdfEngine = engine, let ws = appState?.workspaceRepo else { return }
        let range = outlineChapterPageRange(for: node.id)
        let pages = Array(range.prefix(10))
        guard !pages.isEmpty else { return }
        appState?.showToast("正在提取「\(node.title)」名词...", kind: "general")
        var totalDefs = 0
        for p in pages {
            var text = pdfEngine.extractPagePlainText(at: p).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty, let ocr = readerRepo?.loadOcrPageText(sha256: document.sha256, pageIndex: p) {
                text = ocr.lines.map { $0.text }.joined(separator: "\n")
            }
            guard !text.isEmpty else { continue }
            if let extracted = try? await LlmClient.extractConcepts(settings: settings, pageIndex: p, pageText: text) {
                for def in extracted.definitions {
                    ws.upsertConceptDefinition(sha256: document.sha256, def: def)
                    totalDefs += 1
                }
                for rel in extracted.relations {
                    ws.upsertConceptRelation(sha256: document.sha256, rel: rel)
                }
            }
        }
        appState?.showToast("已为「\(node.title)」提取 \(totalDefs) 个名词", kind: "general")
    }

    public func generateOutlineFromTitleBlocks() {
        guard let repo = readerRepo, pageCount > 0 else { return }
        var nodes: [OutlineNode] = []
        for p in 0..<pageCount {
            let blocks = layoutBlocksByPage[p] ?? repo.loadPageLayoutBlocks(sha256: document.sha256, pageIndex: p)
            for b in blocks where b.category.contains("title") || b.category.contains("heading") {
                let clean = b.text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                nodes.append(OutlineNode(title: String(clean.prefix(100)), page: p, y: b.bbox.y))
            }
        }
        guard !nodes.isEmpty else {
            appState?.showToast("未在版面缓存中找到标题块", kind: "outline", isError: true)
            return
        }
        let created = createOutlineSet(name: "标题块目录（\(nodes.count)）", copyCurrent: false)
        if let idx = outlineSets.firstIndex(where: { $0.id == created.id }) {
            outlineSets[idx].items = nodes
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        }
        appState?.showToast("已按标题块生成 \(nodes.count) 条目录", kind: "outline")
    }

    public func generateOutlineFromTranslatedTitles() {
        var nodes: [OutlineNode] = []
        for fold in folds where fold.blank {
            let trimmed = fold.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let firstLine = trimmed.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if firstLine.hasPrefix("#") || (firstLine.count <= 48 && trimmed.count <= 60) {
                let clean = firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
                guard !clean.isEmpty else { continue }
                nodes.append(OutlineNode(title: String(clean.prefix(100)), page: fold.endPage, y: fold.endY))
            }
        }
        guard !nodes.isEmpty else {
            appState?.showToast("未在译文块中找到标题", kind: "outline", isError: true)
            return
        }
        let created = createOutlineSet(name: "译文标题目录（\(nodes.count)）", copyCurrent: false)
        if let idx = outlineSets.firstIndex(where: { $0.id == created.id }) {
            outlineSets[idx].items = nodes
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        }
        appState?.showToast("已按译文标题生成 \(nodes.count) 条目录", kind: "outline")
    }

    private static func findNode(id: String, in nodes: [OutlineNode]) -> OutlineNode? {
        for n in nodes {
            if n.id == id { return n }
            if let hit = findNode(id: id, in: n.children) { return hit }
        }
        return nil
    }

    private static func moveNode(id: String, delta: Int, in nodes: inout [OutlineNode]) -> Bool {
        if let idx = nodes.firstIndex(where: { $0.id == id }) {
            let target = idx + delta
            guard nodes.indices.contains(target) else { return false }
            nodes.swapAt(idx, target)
            return true
        }
        for i in nodes.indices {
            if moveNode(id: id, delta: delta, in: &nodes[i].children) { return true }
        }
        return false
    }

    private static func indentNode(id: String, in nodes: inout [OutlineNode]) -> Bool {
        if let idx = nodes.firstIndex(where: { $0.id == id }) {
            guard idx > 0 else { return false }
            let item = nodes.remove(at: idx)
            nodes[idx - 1].children.append(item)
            nodes[idx - 1].open = true
            return true
        }
        for i in nodes.indices {
            if indentNode(id: id, in: &nodes[i].children) { return true }
        }
        return false
    }

    private static func outdentNode(id: String, in nodes: inout [OutlineNode]) -> Bool {
        for i in nodes.indices {
            if let childIdx = nodes[i].children.firstIndex(where: { $0.id == id }) {
                let item = nodes[i].children.remove(at: childIdx)
                nodes.insert(item, at: i + 1)
                return true
            }
            if outdentNode(id: id, in: &nodes[i].children) { return true }
        }
        return false
    }

    private static func updateNodePage(id: String, page: Int, in nodes: inout [OutlineNode]) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == id {
                nodes[i].page = page
                nodes[i].y = nil
                return true
            }
            if updateNodePage(id: id, page: page, in: &nodes[i].children) { return true }
        }
        return false
    }

    private static func appendChildren(_ children: [OutlineNode], toNodeId id: String, in nodes: inout [OutlineNode]) -> Bool {
        for i in nodes.indices {
            if nodes[i].id == id {
                nodes[i].children.append(contentsOf: children)
                nodes[i].open = true
                return true
            }
            if appendChildren(children, toNodeId: id, in: &nodes[i].children) { return true }
        }
        return false
    }

    @discardableResult
    public func createOutlineSet(name: String, copyCurrent: Bool = false) -> OutlineSet {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = clean.isEmpty ? "目录方案 \(outlineSets.count + 1)" : clean
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let items = copyCurrent ? activeOutlineNodes : []
        let newSet = OutlineSet(
            id: UUID().uuidString,
            name: title,
            items: items,
            createdAt: now,
            updatedAt: now
        )
        outlineSets.append(newSet)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: newSet)
        selectOutlineSet(newSet.id)
        return newSet
    }

    public func deleteOutlineSet(id: String) {
        readerRepo?.deleteOutlineSet(sha256: document.sha256, id: id)
        outlineSets.removeAll { $0.id == id }
        if activeOutlineSetId == id {
            selectOutlineSet(outlineSets.first?.id)
        }
    }

    func addSelectionToOutline() {
        guard let sel = textSelection, !sel.text.isEmpty else { return }
        let title = sel.text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        appendOutlineNode(OutlineNode(title: String(title.prefix(100)), page: sel.pageIndex, y: sel.boundingRect.y))
        textSelection = nil
        appState?.showToast("已加入目录")
    }

    public func addOutlineNodeAtCurrentPage(title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let nodeTitle = clean.isEmpty ? "第 \(currentPage + 1) 页" : clean
        appendOutlineNode(OutlineNode(title: nodeTitle, page: currentPage))
    }

    private func appendOutlineNode(_ newNode: OutlineNode) {
        mutateActiveOutline { nodes in
            nodes.append(newNode)
            return true
        }
    }

    func applyOutlineEdit(_ edit: OutlineEdit, title: String, page: Int) -> Bool {
        guard edit.setID == activeOutlineSetId, (0..<pageCount).contains(page) else { return false }
        var applied = false
        mutateActiveOutline { nodes in
            applied = edit.apply(to: &nodes, title: title, page: page)
            return applied
        }
        return applied
    }

    public func deleteOutlineNode(nodeId: String) {
        mutateActiveOutline { nodes in
            let next = Self.removingOutlineNode(id: nodeId, from: nodes)
            guard next != nodes else { return false }
            nodes = next
            return true
        }
    }

    public func toggleOutlineNodeOpen(nodeId: String) {
        if let activeId = activeOutlineSetId,
           let idx = outlineSets.firstIndex(where: { $0.id == activeId }) {
            outlineSets[idx].items = Self.togglingOutlineOpen(id: nodeId, in: outlineSets[idx].items)
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        } else {
            builtinOutline = Self.togglingOutlineOpen(id: nodeId, in: builtinOutline)
        }
    }

    public func generateOutline(settings: AppSettings) async {
        guard !isGeneratingOutline, let pdfEngine = engine else { return }
        isGeneratingOutline = true
        outlineError = nil
        defer { isGeneratingOutline = false }

        let total = pdfEngine.pageCount
        var indices: [Int] = []
        if total <= 20 {
            indices = Array(0..<total)
        } else {
            var set = Set<Int>()
            for i in 0..<min(6, total) { set.insert(i) }
            let remaining = 14
            for k in 0..<remaining {
                let p = Int(Double(k + 1) * Double(total - 1) / Double(remaining + 1))
                set.insert(min(max(p, 0), total - 1))
            }
            indices = set.sorted()
        }

        let repo = readerRepo
        let sha = document.sha256
        let sampledIndices = indices
        let sampled: [(page: Int, text: String)] = await Task.detached(priority: .userInitiated) {
            var collected: [(page: Int, text: String)] = []
            for idx in sampledIndices {
                var text = pdfEngine.extractPagePlainText(at: idx).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty, let ocr = repo?.loadOcrPageText(sha256: sha, pageIndex: idx) {
                    text = ocr.lines.map { $0.text }.joined(separator: "\n")
                }
                if !text.isEmpty {
                    collected.append((page: idx, text: text))
                }
            }
            return collected
        }.value

        guard !sampled.isEmpty else {
            outlineError = "当前文档未提取到可用文本，无法生成目录"
            return
        }

        do {
            let nodes = try await LlmClient.generateOutline(settings: settings, sampledPages: sampled)
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm"
            let setName = "生成目录 \(formatter.string(from: Date()))"
            let newSet = OutlineSet(
                id: UUID().uuidString,
                name: setName,
                items: nodes,
                createdAt: now,
                updatedAt: now
            )
            outlineSets.append(newSet)
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: newSet)
            selectOutlineSet(newSet.id)
            appState?.showToast("已生成新目录方案")
        } catch {
            outlineError = error.localizedDescription
            appState?.showToast("生成目录失败：\(error.localizedDescription)")
        }
    }

    private static func togglingOutlineOpen(id: String, in nodes: [OutlineNode]) -> [OutlineNode] {
        nodes.map { node in
            var copy = node
            if copy.id == id {
                copy.open.toggle()
            }
            if !copy.children.isEmpty {
                copy.children = togglingOutlineOpen(id: id, in: copy.children)
            }
            return copy
        }
    }

    private static func removingOutlineNode(id: String, from nodes: [OutlineNode]) -> [OutlineNode] {
        nodes.compactMap { node in
            if node.id == id { return nil }
            var copy = node
            if !copy.children.isEmpty {
                copy.children = removingOutlineNode(id: id, from: copy.children)
            }
            return copy
        }
    }

    // MARK: - Search (In-Doc & Cross-Doc + OCR + History + Tag Filter)

    private func recordSearchHistory(_ query: String) {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var next = searchHistory.filter { $0 != clean }
        next.insert(clean, at: 0)
        if next.count > 12 { next = Array(next.prefix(12)) }
        searchHistory = next
        UserDefaults.standard.set(next, forKey: Self.searchHistoryKey)
    }

    public func clearSearchHistory() {
        searchHistory = []
        UserDefaults.standard.removeObject(forKey: Self.searchHistoryKey)
    }

    public func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }

    public func runInDocSearch(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = rawQuery
        searchTask?.cancel()
        guard !query.isEmpty else {
            inDocHits = []
            activeHitIndex = -1
            isSearching = false
            return
        }
        recordSearchHistory(query)
        guard let pdfEngine = engine, let repo = readerRepo else { return }
        let sha = document.sha256
        isSearching = true

        searchTask = Task { [weak self] in
            let hits: [InDocSearchHit] = await Task.detached(priority: .userInitiated) {
                var results: [InDocSearchHit] = []
                var nativePages = Set<Int>()
                let native = pdfEngine.searchText(query, maxHits: 200)
                for (i, item) in native.enumerated() {
                    if Task.isCancelled { return [] }
                    nativePages.insert(item.pageIndex)
                    results.append(InDocSearchHit(
                        id: "n-\(item.pageIndex)-\(i)",
                        pageIndex: item.pageIndex,
                        snippet: item.snippet,
                        quads: item.quads,
                        isOcr: false
                    ))
                }
                let ocr = repo.searchOcrLayouts(sha256: sha, query: query)
                for (i, item) in ocr.enumerated() {
                    if Task.isCancelled { return [] }
                    if !nativePages.contains(item.pageIndex) {
                        results.append(InDocSearchHit(
                            id: "ocr-\(item.pageIndex)-\(i)",
                            pageIndex: item.pageIndex,
                            snippet: item.snippet,
                            quads: [],
                            isOcr: true
                        ))
                    }
                }
                return results.sorted { $0.pageIndex < $1.pageIndex }
            }.value

            guard !Task.isCancelled, let self else { return }
            self.inDocHits = hits
            self.isSearching = false
            if !hits.isEmpty {
                self.selectSearchHit(at: 0)
            } else {
                self.activeHitIndex = -1
            }
        }
    }

    public func runCrossDocSearch(_ rawQuery: String, documents: [LibraryDoc], requiredTags: Set<String> = []) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = rawQuery
        searchTask?.cancel()
        guard !query.isEmpty else {
            crossDocHits = []
            isSearching = false
            return
        }
        recordSearchHistory(query)
        guard let repo = readerRepo else { return }
        let filteredDocs: [LibraryDoc]
        if requiredTags.isEmpty {
            filteredDocs = documents
        } else {
            filteredDocs = documents.filter { doc in
                let docTags = Set(doc.tags)
                return requiredTags.isSubset(of: docTags)
            }
        }
        isSearching = true

        searchTask = Task { [weak self] in
            let hits: [GlobalSearchHit] = await Task.detached(priority: .userInitiated) {
                var combined: [GlobalSearchHit] = []
                for doc in filteredDocs {
                    if Task.isCancelled || combined.count >= 200 { break }
                    var seenPages = Set<Int>()
                    if let docEngine = PdfEngine(url: doc.fileURL) {
                        let matches = docEngine.searchText(query, maxHits: 15)
                        for m in matches {
                            if seenPages.insert(m.pageIndex).inserted {
                                combined.append(GlobalSearchHit(
                                    doc: doc,
                                    pageIndex: m.pageIndex,
                                    snippet: m.snippet,
                                    isOcr: false
                                ))
                            }
                        }
                    }
                    let ocrMatches = repo.searchOcrLayouts(sha256: doc.sha256, query: query)
                    for m in ocrMatches.prefix(15) {
                        if seenPages.insert(m.pageIndex).inserted {
                            combined.append(GlobalSearchHit(
                                doc: doc,
                                pageIndex: m.pageIndex,
                                snippet: m.snippet,
                                isOcr: true
                            ))
                        }
                    }
                }
                return combined
            }.value

            guard !Task.isCancelled, let self else { return }
            self.crossDocHits = hits
            self.isSearching = false
        }
    }

    public func selectSearchHit(at index: Int) {
        guard inDocHits.indices.contains(index) else { return }
        activeHitIndex = index
        jumpToPage(inDocHits[index].pageIndex)
    }

    public func nextSearchHit() {
        guard !inDocHits.isEmpty else { return }
        let next = (activeHitIndex + 1) % inDocHits.count
        selectSearchHit(at: next)
    }

    public func prevSearchHit() {
        guard !inDocHits.isEmpty else { return }
        let prev = activeHitIndex <= 0 ? (inDocHits.count - 1) : (activeHitIndex - 1)
        selectSearchHit(at: prev)
    }

    public func searchHighlightQuads(for pageIndex: Int) -> [SearchHighlightQuad] {
        var result: [SearchHighlightQuad] = []
        for (idx, hit) in inDocHits.enumerated() where hit.pageIndex == pageIndex {
            let isCur = idx == activeHitIndex
            for q in hit.quads {
                result.append(SearchHighlightQuad(quad: q, isCurrent: isCur))
            }
        }
        return result
    }
}
