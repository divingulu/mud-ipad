import Foundation
import SwiftUI
import UIKit

public enum ReaderToolMode: String, CaseIterable, Identifiable {
    case browse
    case highlight
    case underline
    case square
    case ink
    case eraser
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

@MainActor
public final class ReaderViewModel: ObservableObject {
    public let document: LibraryDoc

    @Published public private(set) var engine: PdfEngine?
    @Published public private(set) var loadError: String?
    @Published public private(set) var pageCount: Int = 0
    @Published public var currentPage: Int = 0
    @Published public private(set) var scrollTargetPage: Int?
    @Published public private(set) var scrollTargetToken: Int = 0

    @Published public var session: ReaderSession
    @Published public var zoom: Double = 1.0
    @Published public var fitWidth: Bool = true
    @Published public var cropInsets: CropInsets = CropInsets()

    @Published public var toolMode: ReaderToolMode = .browse
    @Published public var annotColors: [AnnotColorPreset] = []
    @Published public var activeColorId: Int = 1
    @Published public var squareFilled: Bool = false

    @Published public var annotations: [StoredAnnot] = []
    @Published public var selectedAnnot: StoredAnnot?
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false

    @Published public var folds: [FoldMark] = []

    @Published public var builtinOutline: [OutlineNode] = []
    @Published public var outlineSets: [OutlineSet] = []
    @Published public var activeOutlineSetId: String?
    @Published public var isGeneratingOutline: Bool = false
    @Published public var outlineError: String?

    @Published public var pageReferences: [PageReferenceItem] = []
    @Published public var layoutBlocksByPage: [Int: [LayoutBlock]] = [:]

    @Published public var searchQuery: String = ""
    @Published public var inDocHits: [InDocSearchHit] = []
    @Published public var activeHitIndex: Int = -1
    @Published public var crossDocHits: [GlobalSearchHit] = []
    @Published public var isSearching: Bool = false

    @Published public var textSelection: TextSelectionResult?
    @Published public var cropCapture: CropCaptureResult?

    @Published public var pendingNoteQuote: String?
    @Published public var pendingChatQuote: String?
    @Published public var pendingChatImageBase64: String?
    @Published public var pendingTranslateText: String?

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

    private var undoStack: [[StoredAnnot]] = []
    private var redoStack: [[StoredAnnot]] = []
    private let maxUndoDepth: Int = 50
    private var eraseSessionSnapshot: [StoredAnnot]?
    private var eraseSessionDidMutate: Bool = false

    private var saveSessionTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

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
        self.folds = repo.loadFolds(sha256: document.sha256)
        self.outlineSets = repo.loadOutlineSets(sha256: document.sha256)
        if let savedSetId = restored.outlineSetId,
           outlineSets.contains(where: { $0.id == savedSetId }) {
            self.activeOutlineSetId = savedSetId
        } else {
            self.activeOutlineSetId = nil
        }
        self.pageReferences = repo.loadPageReferences(sha256: document.sha256)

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

    public func jumpToPage(_ page: Int) {
        cancelRecognition()
        let clamped = clampPage(page)
        currentPage = clamped
        session.page = clamped
        scrollTargetPage = clamped
        scrollTargetToken += 1
        textSelection = nil
        prefetchLayoutsAround(clamped)
        scheduleSessionSave()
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

    public func selectColor(_ preset: AnnotColorPreset) {
        activeColorId = preset.id
        appState?.updateSettings { settings in
            settings.defaultAnnotColorId = preset.id
        }
    }

    public func setToolMode(_ mode: ReaderToolMode) {
        cancelRecognition()
        toolMode = mode
        if mode != .browse {
            textSelection = nil
        }
        if mode != .cropBox {
            cropCapture = nil
        }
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
        let preset = activeColorPreset
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let draft = StoredAnnot(
            id: 0,
            sha256: document.sha256,
            pageIndex: pageIndex,
            type: "Ink",
            quads: [quad],
            colorRgb: preset.rgb,
            opacity: 0.92,
            colorId: preset.id,
            squareStyle: nil,
            contents: encoded,
            createdAt: now
        )
        let saved = repo.insertAnnotation(draft)
        annotations.append(saved)
        return saved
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
        case .ink, .eraser:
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

    public func highlightCurrentSelection() {
        guard let sel = textSelection else { return }
        _ = addAnnotation(pageIndex: sel.pageIndex, type: "Highlight", quads: sel.quads, contents: sel.text)
        textSelection = nil
    }

    public func underlineCurrentSelection(wavy: Bool = false) {
        guard let sel = textSelection else { return }
        _ = addAnnotation(pageIndex: sel.pageIndex, type: wavy ? "Squiggly" : "Underline", quads: sel.quads, contents: sel.text)
        textSelection = nil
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

    public func sendSelectionToChat() {
        guard let sel = textSelection else { return }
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

    public func sendCropToChat() {
        guard let capture = cropCapture else { return }
        pendingChatImageBase64 = capture.pngBase64
        activeRightPanel = .chat
        cropCapture = nil
    }

    public func copyCropToPasteboard() {
        guard let capture = cropCapture else { return }
        UIPasteboard.general.image = capture.image
        appState?.showToast("已复制区域截图")
        cropCapture = nil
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
        persistFolds()
    }

    public func applyExternalFolds(_ updated: [FoldMark]) {
        folds = updated
        persistFolds()
    }

    public func persistFolds() {
        readerRepo?.saveFolds(sha256: document.sha256, folds: folds)
    }

    // MARK: - Outlines

    public func selectOutlineSet(_ setId: String?) {
        activeOutlineSetId = setId
        session.outlineSetId = setId
        scheduleSessionSave()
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

        let targetId: String
        if let activeId = activeOutlineSetId,
           outlineSets.contains(where: { $0.id == activeId }) {
            targetId = activeId
        } else {
            let created = createOutlineSet(name: "自定义目录", copyCurrent: !builtinOutline.isEmpty)
            targetId = created.id
        }

        if let idx = outlineSets.firstIndex(where: { $0.id == targetId }) {
            outlineSets[idx].items.append(newNode)
            outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
            readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
        }
    }

    func applyOutlineEdit(_ edit: OutlineEdit, title: String, page: Int) -> Bool {
        guard edit.setID == activeOutlineSetId, (0..<pageCount).contains(page) else { return false }
        var nodes = activeOutlineNodes
        guard edit.apply(to: &nodes, title: title, page: page) else { return false }
        let id = activeOutlineSetId ?? createOutlineSet(name: "自定义目录").id
        guard let index = outlineSets.firstIndex(where: { $0.id == id }) else { return false }
        outlineSets[index].items = nodes
        outlineSets[index].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[index])
        return true
    }

    public func deleteOutlineNode(nodeId: String) {
        guard let activeId = activeOutlineSetId,
              let idx = outlineSets.firstIndex(where: { $0.id == activeId }) else { return }
        outlineSets[idx].items = Self.removingOutlineNode(id: nodeId, from: outlineSets[idx].items)
        outlineSets[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        readerRepo?.saveOutlineSet(sha256: document.sha256, set: outlineSets[idx])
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

    // MARK: - Search (In-Doc & Cross-Doc + OCR)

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

    public func runCrossDocSearch(_ rawQuery: String, documents: [LibraryDoc]) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        searchQuery = rawQuery
        searchTask?.cancel()
        guard !query.isEmpty else {
            crossDocHits = []
            isSearching = false
            return
        }
        guard let repo = readerRepo else { return }
        isSearching = true

        searchTask = Task { [weak self] in
            let hits: [GlobalSearchHit] = await Task.detached(priority: .userInitiated) {
                var combined: [GlobalSearchHit] = []
                for doc in documents {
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
