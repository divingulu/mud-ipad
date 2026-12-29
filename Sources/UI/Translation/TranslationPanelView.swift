import SwiftUI
import UIKit

public struct TranslationPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let engine: PdfEngine?
    public let currentPage: Int
    @Binding public var folds: [FoldMark]
    @Binding public var pendingSelectionText: String?
    public let onFoldsChanged: ([FoldMark]) -> Void
    public let onJumpToPage: ((Int) -> Void)?

    @StateObject private var jobState = TranslationJobController()

    @State private var scope: TranslationScope = .currentPage
    @State private var selectionInputText: String = ""
    @State private var pageRangeInput: String = ""
    @State private var isExportingPDF: Bool = false
    @State private var lastExportedDoc: LibraryDoc?
    @State private var confirmClearCurrentPage: Bool = false
    @State private var confirmClearAll: Bool = false

    // 热力网格与单页详情
    @State private var heatmapChunkIndex: Int = 0
    @State private var inspectedPageIndex: Int?

    // 单条译文编辑弹窗
    @State private var editingEntry: IndexedTranslationFold?
    @State private var editingText: String = ""

    public init(
        document: LibraryDoc,
        engine: PdfEngine?,
        currentPage: Int,
        folds: Binding<[FoldMark]>,
        pendingSelectionText: Binding<String?>,
        onFoldsChanged: @escaping ([FoldMark]) -> Void,
        onJumpToPage: ((Int) -> Void)? = nil
    ) {
        self.document = document
        self.engine = engine
        self.currentPage = currentPage
        self._folds = folds
        self._pendingSelectionText = pendingSelectionText
        self.onFoldsChanged = onFoldsChanged
        self.onJumpToPage = onJumpToPage
    }

    private var totalPages: Int {
        max(engine?.pageCount ?? document.pageCount, 1)
    }

    private var translationEntries: [IndexedTranslationFold] {
        folds.enumerated().compactMap { idx, fold in
            guard Self.isTranslationFold(fold) else { return nil }
            return IndexedTranslationFold(index: idx, fold: fold)
        }
    }

    private var translatedPagesSet: Set<Int> {
        Set(translationEntries.map { $0.fold.endPage })
    }

    private var groupedTranslations: [TranslationPageGroup] {
        let dict = Dictionary(grouping: translationEntries) { $0.fold.endPage }
        return dict.keys.sorted().map { page in
            let items = (dict[page] ?? []).sorted { a, b in
                if a.fold.endY != b.fold.endY { return a.fold.endY < b.fold.endY }
                return a.index < b.index
            }
            return TranslationPageGroup(pageIndex: page, items: items)
        }
    }

    private var currentPageTranslationCount: Int {
        translationEntries.filter { $0.fold.endPage == currentPage }.count
    }

    public var body: some View {
        VStack(spacing: 0) {
            TranslationSettingsHeaderView(
                protectFormulas: Binding(
                    get: { appState.settings.protectFormulas },
                    set: { val in appState.updateSettings { $0.protectFormulas = val } }
                ),
                translateVisible: Binding(
                    get: { appState.settings.translateVisible },
                    set: { val in appState.updateSettings { $0.translateVisible = val } }
                ),
                translateFoldLinesVisible: Binding(
                    get: { appState.settings.translateFoldLinesVisible },
                    set: { val in appState.updateSettings { $0.translateFoldLinesVisible = val } }
                ),
                targetLanguage: appState.settings.translateTargetLang
            )

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TranslationControlCardView(
                        scope: $scope,
                        selectionInputText: $selectionInputText,
                        pageRangeInput: $pageRangeInput,
                        currentPage: currentPage,
                        totalPages: totalPages,
                        translatedPageCount: translatedPagesSet.count,
                        isTranslating: jobState.isRunning,
                        isPaused: jobState.isPaused,
                        failedCount: jobState.failedPages.count,
                        hasEngine: engine != nil,
                        onStartTranslate: startTranslation,
                        onTranslateWholeBook: startWholeBookTranslation,
                        onTranslateCurrentPageImage: translateCurrentPageByImage,
                        onTranslateClipboardImage: translateClipboardImage,
                        onTogglePause: { jobState.togglePause() },
                        onStopTranslate: stopTranslation,
                        onRetryFailed: retryFailedPages
                    )

                    if jobState.isRunning || !jobState.previewText.isEmpty || jobState.errorMessage != nil || !jobState.failedPages.isEmpty {
                        TranslationPreviewCardView(
                            isRunning: jobState.isRunning,
                            isPaused: jobState.isPaused,
                            statusLabel: jobState.statusLabel,
                            completedCount: jobState.completedPages,
                            totalCount: jobState.totalPages,
                            previewText: jobState.previewText,
                            errorMessage: jobState.errorMessage,
                            failedPages: jobState.failedPages,
                            onRetryFailed: retryFailedPages,
                            onClearPreview: { jobState.clearPreview() },
                            onCopyPreview: {
                                UIPasteboard.general.string = jobState.previewText
                                appState.showToast("已复制译文预览", kind: "translate")
                            }
                        )
                    }

                    // 全书页码热力网格与单页详情
                    TranslationHeatmapCardView(
                        totalPages: totalPages,
                        currentPage: currentPage,
                        translatedPages: translatedPagesSet,
                        activePageIndex: jobState.currentTranslatingPage,
                        failedPages: Set(jobState.failedPages.map(\.pageIndex)),
                        chunkIndex: $heatmapChunkIndex,
                        inspectedPage: $inspectedPageIndex,
                        entriesForInspectedPage: inspectedPageIndex.map { p in
                            translationEntries.filter { $0.fold.endPage == p }
                        } ?? [],
                        isTranslating: jobState.isRunning,
                        onJumpToPage: jumpToPage,
                        onRetranslatePage: retranslatePage,
                        onDeletePageTranslations: clearPageTranslations
                    )

                    TranslationManagerSectionView(
                        groups: groupedTranslations,
                        totalTranslationCount: translationEntries.count,
                        currentPage: currentPage,
                        currentPageCount: currentPageTranslationCount,
                        isTranslating: jobState.isRunning,
                        canExport: engine != nil && !translationEntries.isEmpty && !isExportingPDF && !jobState.isRunning,
                        isExportingPDF: isExportingPDF,
                        lastExportedDoc: lastExportedDoc,
                        onJumpToPage: jumpToPage,
                        onEditSingle: { entry in
                            editingEntry = entry
                            editingText = entry.fold.text
                        },
                        onRetranslateSingle: { entry in
                            retranslateSingleEntry(entry)
                        },
                        onDeleteSingle: deleteSingleTranslation,
                        onClearCurrentPage: { confirmClearCurrentPage = true },
                        onClearAll: { confirmClearAll = true },
                        onExportPDF: exportTranslatedPDF,
                        onOpenExportedDoc: { doc in
                            appState.openDocument(doc)
                        }
                    )
                }
                .padding(12)
            }
            .background(appState.theme.canvasBackground.opacity(0.4))
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            if pageRangeInput.isEmpty {
                let p = currentPage + 1
                pageRangeInput = "\(p)-\(min(totalPages, p + 1))"
            }
            heatmapChunkIndex = currentPage / 100
            consumePendingSelectionIfNeeded()
        }
        .onDisappear {
            _ = jobState.stop()
        }
        .onChange(of: document.sha256) { _, _ in
            _ = jobState.stop()
            jobState.clearPreview()
            lastExportedDoc = nil
            inspectedPageIndex = nil
            heatmapChunkIndex = 0
        }
        .onChange(of: pendingSelectionText) { _, _ in
            consumePendingSelectionIfNeeded()
        }
        .sheet(item: $editingEntry) { entry in
            NavigationStack {
                VStack(alignment: .leading, spacing: 10) {
                    Text("第 \(entry.fold.endPage + 1) 页译文")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(appState.theme.secondaryText)
                    TextEditor(text: $editingText)
                        .font(.system(size: 14))
                        .padding(8)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
                }
                .padding(14)
                .navigationTitle("编辑译文")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { editingEntry = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            saveEditedTranslation(entry: entry, newText: editingText)
                            editingEntry = nil
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .alert("清空本页译文", isPresented: $confirmClearCurrentPage) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                clearPageTranslations(currentPage)
            }
        } message: {
            Text("确定删除第 \(currentPage + 1) 页的全部 \(currentPageTranslationCount) 条译文？")
        }
        .alert("清空全部译文", isPresented: $confirmClearAll) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                clearAllTranslations()
            }
        } message: {
            Text("确定删除本文档全部 \(translationEntries.count) 条译文？普通折叠标记将被保留。")
        }
    }

    // MARK: - Selection Sync & Navigation

    private func consumePendingSelectionIfNeeded() {
        guard let raw = pendingSelectionText else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingSelectionText = nil
        guard !cleaned.isEmpty else { return }
        selectionInputText = cleaned
        scope = .selection
    }

    private func jumpToPage(_ page: Int) {
        if let onJumpToPage {
            onJumpToPage(page)
        } else {
            appState.openDocument(document, page: page)
        }
    }

    // MARK: - Translation Execution

    private func startTranslation() {
        guard !jobState.isRunning else { return }

        var tasks: [PageTranslationTask] = []
        switch scope {
        case .selection:
            let text = selectionInputText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                appState.showToast("请先选中 PDF 文字或粘贴待翻译内容", kind: "translate")
                return
            }
            tasks.append(PageTranslationTask(pageIndex: currentPage, source: .text(text), replaceFoldIndex: nil))

        case .currentPage:
            guard let task = buildPageTask(for: currentPage, forceImage: false) else {
                appState.showToast("第 \(currentPage + 1) 页未提取到可用文本，可尝试「图片直译本页」", kind: "translate")
                return
            }
            tasks.append(task)

        case .pageRange:
            let pages = Self.parsePageRange(pageRangeInput, totalPages: totalPages)
            guard !pages.isEmpty else {
                appState.showToast("请输入有效的页码范围（例如 1-3 或 1,3,5）", kind: "translate")
                return
            }
            var skippedEmpty = 0
            for pageIdx in pages {
                if let task = buildPageTask(for: pageIdx, forceImage: false) {
                    tasks.append(task)
                } else {
                    skippedEmpty += 1
                }
            }
            guard !tasks.isEmpty else {
                appState.showToast("所选页码范围内均未提取到可用内容", kind: "translate")
                return
            }
            if skippedEmpty > 0 {
                appState.showToast("已跳过 \(skippedEmpty) 个无内容页面", kind: "translate")
            }
        }

        runTranslationTasks(tasks)
    }

    private func startWholeBookTranslation() {
        guard !jobState.isRunning else { return }
        let existing = translatedPagesSet
        var tasks: [PageTranslationTask] = []
        var skippedExisting = 0
        var skippedEmpty = 0

        for pageIdx in 0..<totalPages {
            if existing.contains(pageIdx) {
                skippedExisting += 1
                continue
            }
            if let task = buildPageTask(for: pageIdx, forceImage: false) {
                tasks.append(task)
            } else {
                skippedEmpty += 1
            }
        }

        guard !tasks.isEmpty else {
            if skippedExisting == totalPages {
                appState.showToast("全书 \(totalPages) 页均已有译文", kind: "translate")
            } else {
                appState.showToast("未找到可翻译的剩余页面", kind: "translate")
            }
            return
        }
        if skippedExisting > 0 || skippedEmpty > 0 {
            appState.showToast("开始翻译全书：待译 \(tasks.count) 页（跳过已译 \(skippedExisting) 页）", kind: "translate")
        }
        runTranslationTasks(tasks)
    }

    private func translateCurrentPageByImage() {
        guard !jobState.isRunning else { return }
        guard let task = buildPageTask(for: currentPage, forceImage: true) else {
            appState.showToast("无法渲染第 \(currentPage + 1) 页图像", kind: "translate", isError: true)
            return
        }
        runTranslationTasks([task])
    }

    private func translateClipboardImage() {
        guard !jobState.isRunning else { return }
        guard let img = UIPasteboard.general.image,
              let data = img.jpegData(compressionQuality: 0.88) ?? img.pngData() else {
            appState.showToast("剪贴板中没有图片", kind: "translate")
            return
        }
        let task = PageTranslationTask(
            pageIndex: currentPage,
            source: .image(data.base64EncodedString()),
            replaceFoldIndex: nil
        )
        runTranslationTasks([task])
    }

    private func retranslatePage(_ pageIndex: Int) {
        guard !jobState.isRunning else { return }
        clearPageTranslations(pageIndex, silent: true)
        guard let task = buildPageTask(for: pageIndex, forceImage: false) else {
            appState.showToast("第 \(pageIndex + 1) 页未提取到可用文本", kind: "translate")
            return
        }
        runTranslationTasks([task])
    }

    private func retranslateSingleEntry(_ entry: IndexedTranslationFold) {
        guard !jobState.isRunning else { return }
        guard let baseTask = buildPageTask(for: entry.fold.endPage, forceImage: false) else {
            appState.showToast("第 \(entry.fold.endPage + 1) 页无法重新提取原文", kind: "translate")
            return
        }
        let task = PageTranslationTask(
            pageIndex: entry.fold.endPage,
            source: baseTask.source,
            replaceFoldIndex: entry.index
        )
        runTranslationTasks([task])
    }

    private func retryFailedPages() {
        guard !jobState.isRunning else { return }
        let failed = jobState.failedPages
        guard !failed.isEmpty else { return }
        var tasks: [PageTranslationTask] = []
        for item in failed {
            if let task = buildPageTask(for: item.pageIndex, forceImage: item.wasImageMode) {
                tasks.append(task)
            }
        }
        guard !tasks.isEmpty else {
            appState.showToast("没有可重试的失败页", kind: "translate")
            return
        }
        runTranslationTasks(tasks)
    }

    private func buildPageTask(for pageIndex: Int, forceImage: Bool) -> PageTranslationTask? {
        if forceImage || appState.settings.translateMode == "image" {
            if let engine,
               let img = engine.renderPage(at: pageIndex, scale: 1.6),
               let data = img.jpegData(compressionQuality: 0.85) ?? img.pngData() {
                return PageTranslationTask(
                    pageIndex: pageIndex,
                    source: .image(data.base64EncodedString()),
                    replaceFoldIndex: nil
                )
            }
            if forceImage { return nil }
        }
        let text = extractTextForPage(pageIndex)
        guard !text.isEmpty else { return nil }
        return PageTranslationTask(pageIndex: pageIndex, source: .text(text), replaceFoldIndex: nil)
    }

    private func runTranslationTasks(_ tasks: [PageTranslationTask]) {
        let settingsSnapshot = appState.settings
        jobState.start(
            tasks: tasks,
            settings: settingsSnapshot,
            onPageFinished: { pageIndex, translated, replaceIndex in
                if let replaceIndex, folds.indices.contains(replaceIndex) {
                    updateTranslationFold(at: replaceIndex, newText: translated)
                } else {
                    appendTranslationFold(page: pageIndex, translated: translated)
                }
            },
            onAllFinished: { completedCount, failedCount in
                if failedCount > 0 {
                    appState.showToast("翻译结束：成功 \(completedCount) 页，失败 \(failedCount) 页（可一键重试）", kind: "translate")
                } else if !appState.settings.translateVisible {
                    appState.showToast("已完成 \(completedCount) 项翻译（当前页面译文处于隐藏状态）", kind: "translate")
                } else {
                    appState.showToast("已完成 \(completedCount) 项翻译", kind: "translate")
                }
            },
            onCancelled: { completedCount in
                if completedCount > 0 {
                    appState.showToast("已停止翻译（已保存 \(completedCount) 页译文）", kind: "translate")
                } else {
                    appState.showToast("已停止翻译", kind: "translate")
                }
            }
        )
    }

    private func stopTranslation() {
        let result = jobState.stop()
        guard result.wasRunning else { return }
        if result.completedCount > 0 {
            appState.showToast("已停止翻译（已保存 \(result.completedCount) 页译文）", kind: "translate")
        } else {
            appState.showToast("已停止翻译", kind: "translate")
        }
    }

    private func extractTextForPage(_ pageIndex: Int) -> String {
        let nativeText = (engine?.extractPagePlainText(at: pageIndex) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ocrText = loadOcrPlainText(pageIndex: pageIndex)

        switch appState.settings.textSource {
        case "mineru":
            return ocrText.isEmpty ? nativeText : ocrText
        case "native":
            return nativeText.isEmpty ? ocrText : nativeText
        default:
            return nativeText.isEmpty ? ocrText : nativeText
        }
    }

    private func loadOcrPlainText(pageIndex: Int) -> String {
        let blocks = appState.readerRepo.loadPageLayoutBlocks(sha256: document.sha256, pageIndex: pageIndex)
        if !blocks.isEmpty {
            let joined = blocks
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            if !joined.isEmpty {
                return joined
            }
        }
        if let model = appState.readerRepo.loadOcrPageText(sha256: document.sha256, pageIndex: pageIndex) {
            return model.lines
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }
        return ""
    }

    private func appendTranslationFold(page: Int, translated: String) {
        let cleaned = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let size = engine?.pageSize(at: page) ?? PageSizePt(width: 595, height: 842)
        let y = max(24.0, size.height - 24.0)
        let probe = FoldMark(
            startPage: page,
            startY: y,
            endPage: page,
            endY: y,
            collapsed: false,
            blank: true,
            gapHeight: 0,
            text: cleaned
        )
        let estimated = FoldFlowLayout.estimateGapHeight(fold: probe, pdfWidth: size.width)
        let newFold = FoldMark(
            startPage: page,
            startY: y,
            endPage: page,
            endY: y,
            collapsed: false,
            blank: true,
            gapHeight: estimated,
            text: cleaned
        )
        var next = folds
        next.append(newFold)
        folds = next
        onFoldsChanged(next)
    }

    private func updateTranslationFold(at index: Int, newText: String) {
        guard folds.indices.contains(index) else { return }
        let cleaned = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var next = folds
        var updated = next[index]
        updated.text = cleaned
        let size = engine?.pageSize(at: updated.endPage) ?? PageSizePt(width: 595, height: 842)
        updated.gapHeight = FoldFlowLayout.estimateGapHeight(fold: updated, pdfWidth: size.width)
        next[index] = updated
        folds = next
        onFoldsChanged(next)
    }

    private func saveEditedTranslation(entry: IndexedTranslationFold, newText: String) {
        updateTranslationFold(at: entry.index, newText: newText)
        appState.showToast("已更新第 \(entry.fold.endPage + 1) 页译文", kind: "translate")
    }

    // MARK: - Manage & Export Translations

    private func deleteSingleTranslation(at index: Int) {
        guard folds.indices.contains(index) else { return }
        var next = folds
        next.remove(at: index)
        folds = next
        onFoldsChanged(next)
        appState.showToast("已删除该条译文", kind: "translate")
    }

    private func clearPageTranslations(_ pageIndex: Int, silent: Bool = false) {
        let next = folds.filter { fold in
            !(Self.isTranslationFold(fold) && fold.endPage == pageIndex)
        }
        folds = next
        onFoldsChanged(next)
        if !silent {
            appState.showToast("已清空第 \(pageIndex + 1) 页译文", kind: "translate")
        }
    }

    private func clearAllTranslations() {
        let next = folds.filter { !Self.isTranslationFold($0) }
        folds = next
        onFoldsChanged(next)
        appState.showToast("已清空本文档全部译文", kind: "translate")
    }

    private func exportTranslatedPDF() {
        guard let engine, !isExportingPDF else { return }
        let foldsSnapshot = folds
        let outputURL = appState.libraryRepo.allocateExportedPDFURL(baseTitle: document.title)
        isExportingPDF = true

        Task { @MainActor in
            do {
                try await Task.detached(priority: .userInitiated) {
                    try engine.exportTranslatedPDF(folds: foldsSnapshot, to: outputURL)
                }.value
                let exportedSha = appState.libraryRepo.registerFile(outputURL)
                appState.refreshLibrary()
                lastExportedDoc = appState.documents.first(where: { $0.sha256 == exportedSha || $0.fileURL == outputURL })
                isExportingPDF = false
                let name = outputURL.deletingPathExtension().lastPathComponent
                appState.showToast("已导出译文 PDF 入书库：《\(name)》", kind: "translate")
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                isExportingPDF = false
                appState.showToast("导出译文 PDF 失败：\(error.localizedDescription)", kind: "translate", isError: true)
            }
        }
    }

    // MARK: - Static Utilities

    private static func isTranslationFold(_ fold: FoldMark) -> Bool {
        fold.blank && !fold.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func parsePageRange(_ raw: String, totalPages: Int) -> [Int] {
        guard totalPages > 0 else { return [] }
        let normalized = raw
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "~", with: "-")
            .replacingOccurrences(of: "～", with: "-")
            .replacingOccurrences(of: " ", with: "")

        let tokens = normalized.split(separator: ",")
        var pageSet = Set<Int>()
        for token in tokens {
            let part = String(token)
            if part.contains("-") {
                let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2,
                      let a = Int(bounds[0]),
                      let b = Int(bounds[1]) else { continue }
                let low = max(1, min(a, b))
                let high = min(totalPages, max(a, b))
                if low <= high {
                    for p in low...high {
                        pageSet.insert(p - 1)
                    }
                }
            } else if let single = Int(part), single >= 1 && single <= totalPages {
                pageSet.insert(single - 1)
            }
        }
        return pageSet.sorted()
    }
}

// MARK: - Job Controller (Pause/Resume + Fault-Tolerant Failed Pages)

private enum PageTranslationSource {
    case text(String)
    case image(String)
}

private struct PageTranslationTask {
    let pageIndex: Int
    let source: PageTranslationSource
    let replaceFoldIndex: Int?
}

private struct FailedTranslationPage: Identifiable, Hashable {
    var id: Int { pageIndex }
    let pageIndex: Int
    let reason: String
    let wasImageMode: Bool
}

@MainActor
private final class TranslationJobController: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var isPaused: Bool = false
    @Published var currentTranslatingPage: Int?
    @Published var statusLabel: String = ""
    @Published var completedPages: Int = 0
    @Published var totalPages: Int = 0
    @Published var previewText: String = ""
    @Published var errorMessage: String?
    @Published var failedPages: [FailedTranslationPage] = []

    private var activeRunId: UUID?
    private var jobTask: Task<Void, Never>?
    private var activeConsumerTask: Task<Void, Never>?

    func start(
        tasks: [PageTranslationTask],
        settings: AppSettings,
        onPageFinished: @escaping @MainActor (Int, String, Int?) -> Void,
        onAllFinished: @escaping @MainActor (Int, Int) -> Void,
        onCancelled: @escaping @MainActor (Int) -> Void
    ) {
        jobTask?.cancel()
        activeConsumerTask?.cancel()
        let runId = UUID()
        activeRunId = runId
        errorMessage = nil
        previewText = ""
        failedPages = []
        completedPages = 0
        totalPages = tasks.count
        isPaused = false
        isRunning = true

        jobTask = Task { [weak self] in
            guard let self else { return }
            var finishedCount = 0

            for (idx, item) in tasks.enumerated() {
                // 暂停等待循环
                while self.isPaused && self.activeRunId == runId && !Task.isCancelled {
                    self.statusLabel = "已暂停（已完成 \(finishedCount)/\(tasks.count)）"
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }

                guard self.activeRunId == runId else { return }
                if Task.isCancelled {
                    self.finishRunning()
                    onCancelled(finishedCount)
                    return
                }

                self.currentTranslatingPage = item.pageIndex
                self.statusLabel = tasks.count > 1
                    ? "正在翻译第 \(item.pageIndex + 1) 页（\(idx + 1)/\(tasks.count)）"
                    : "正在翻译第 \(item.pageIndex + 1) 页…"
                self.previewText = ""

                var continuationBox: AsyncStream<String>.Continuation!
                let deltaStream = AsyncStream<String> { continuation in
                    continuationBox = continuation
                }
                let continuation = continuationBox!

                let consumer = Task { @MainActor [weak self] in
                    for await delta in deltaStream {
                        guard let self, self.activeRunId == runId, !Task.isCancelled else { break }
                        self.previewText.append(delta)
                    }
                }
                self.activeConsumerTask = consumer

                do {
                    let translated: String
                    switch item.source {
                    case .text(let sourceText):
                        translated = try await LlmClient.translateText(
                            settings: settings,
                            sourceText: sourceText,
                            onDelta: { delta in
                                continuation.yield(delta)
                            }
                        )
                    case .image(let imgB64):
                        translated = try await LlmClient.streamTranslateImage(
                            imageBase64: imgB64,
                            targetLang: settings.translateTargetLang,
                            prompt: settings.translatePrompt,
                            settings: settings,
                            onDelta: { delta in
                                continuation.yield(delta)
                            }
                        )
                    }
                    continuation.finish()
                    await consumer.value

                    guard self.activeRunId == runId else { return }
                    if Task.isCancelled {
                        self.finishRunning()
                        onCancelled(finishedCount)
                        return
                    }
                    self.previewText = translated
                    onPageFinished(item.pageIndex, translated, item.replaceFoldIndex)
                    finishedCount += 1
                    self.completedPages = finishedCount
                } catch is CancellationError {
                    continuation.finish()
                    consumer.cancel()
                    guard self.activeRunId == runId else { return }
                    self.finishRunning()
                    onCancelled(finishedCount)
                    return
                } catch {
                    // 单页报错不中止整批，记录失败页后继续下一页
                    continuation.finish()
                    consumer.cancel()
                    guard self.activeRunId == runId else { return }
                    let msg = error.localizedDescription
                    self.errorMessage = "第 \(item.pageIndex + 1) 页失败：\(msg)"
                    let isImg: Bool
                    if case .image = item.source { isImg = true } else { isImg = false }
                    self.failedPages.append(FailedTranslationPage(
                        pageIndex: item.pageIndex,
                        reason: msg,
                        wasImageMode: isImg
                    ))
                    continue
                }
            }

            guard self.activeRunId == runId else { return }
            self.statusLabel = self.failedPages.isEmpty ? "翻译完成" : "翻译结束（\(self.failedPages.count) 页失败）"
            let failCount = self.failedPages.count
            self.finishRunning()
            onAllFinished(finishedCount, failCount)
        }
    }

    func togglePause() {
        guard isRunning else { return }
        isPaused.toggle()
    }

    @discardableResult
    func stop() -> (wasRunning: Bool, completedCount: Int) {
        let wasRunning = isRunning || jobTask != nil
        let done = completedPages
        activeRunId = nil
        isPaused = false
        jobTask?.cancel()
        activeConsumerTask?.cancel()
        finishRunning()
        if wasRunning {
            statusLabel = "已停止"
        }
        return (wasRunning, done)
    }

    func clearPreview() {
        previewText = ""
        errorMessage = nil
        if !isRunning {
            statusLabel = ""
            failedPages = []
        }
    }

    private func finishRunning() {
        activeRunId = nil
        isRunning = false
        isPaused = false
        currentTranslatingPage = nil
        jobTask = nil
        activeConsumerTask = nil
    }
}

// MARK: - Subviews

private enum TranslationScope: String, CaseIterable {
    case selection = "选区翻译"
    case currentPage = "本页翻译"
    case pageRange = "页码范围"
}

private struct IndexedTranslationFold: Identifiable {
    let index: Int
    let fold: FoldMark
    var id: String { "\(index)-\(fold.endPage)-\(Int(fold.endY))-\(fold.text.prefix(16))" }
}

private struct TranslationPageGroup: Identifiable {
    let pageIndex: Int
    let items: [IndexedTranslationFold]
    var id: Int { pageIndex }
}

private struct TranslationSettingsHeaderView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var protectFormulas: Bool
    @Binding var translateVisible: Bool
    @Binding var translateFoldLinesVisible: Bool
    let targetLanguage: String

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Label("翻译", systemImage: "character.book.closed")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Spacer()
                Text("目标：\(targetLanguage)")
                    .font(.caption2)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(appState.theme.accentBg, in: Capsule())
                    .foregroundStyle(appState.theme.accentText)
            }

            HStack(spacing: 10) {
                Toggle("保护公式", isOn: $protectFormulas)
                    .font(.caption2)
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                Toggle("显示译文", isOn: $translateVisible)
                    .font(.caption2)
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                Toggle("译文边线", isOn: $translateFoldLinesVisible)
                    .font(.caption2)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appState.theme.surfaceBackground)
    }
}

private struct TranslationControlCardView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var scope: TranslationScope
    @Binding var selectionInputText: String
    @Binding var pageRangeInput: String
    let currentPage: Int
    let totalPages: Int
    let translatedPageCount: Int
    let isTranslating: Bool
    let isPaused: Bool
    let failedCount: Int
    let hasEngine: Bool
    let onStartTranslate: () -> Void
    let onTranslateWholeBook: () -> Void
    let onTranslateCurrentPageImage: () -> Void
    let onTranslateClipboardImage: () -> Void
    let onTogglePause: () -> Void
    let onStopTranslate: () -> Void
    let onRetryFailed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("翻译范围", selection: $scope) {
                ForEach(TranslationScope.allCases, id: \.self) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .disabled(isTranslating)

            switch scope {
            case .selection:
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("待翻译原文（写入第 \(currentPage + 1) 页插空）")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                        Spacer()
                        Button("粘贴") {
                            if let pasted = UIPasteboard.general.string, !pasted.isEmpty {
                                selectionInputText = pasted
                            }
                        }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                        .disabled(isTranslating)

                        if !selectionInputText.isEmpty {
                            Button("清空") {
                                selectionInputText = ""
                            }
                            .font(.caption2)
                            .buttonStyle(.borderless)
                            .disabled(isTranslating)
                        }
                    }

                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $selectionInputText)
                            .font(.system(size: 13))
                            .foregroundStyle(appState.theme.primaryText)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 80, maxHeight: 130)
                            .padding(6)
                            .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
                            .disabled(isTranslating)

                        if selectionInputText.isEmpty {
                            Text("在左侧 PDF 中划选文字会自动填入，或直接在此粘贴原文…")
                                .font(.caption)
                                .foregroundStyle(appState.theme.secondaryText.opacity(0.7))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 13)
                                .allowsHitTesting(false)
                        }
                    }
                }

            case .currentPage:
                HStack(spacing: 8) {
                    Image(systemName: "doc.plaintext")
                        .foregroundStyle(appState.theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("翻译当前第 \(currentPage + 1) 页（共 \(totalPages) 页）")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appState.theme.primaryText)
                        Text("自动提取文本或按设置走视觉直译，完成后插入页面插空。")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))

            case .pageRange:
                VStack(alignment: .leading, spacing: 6) {
                    Text("页码范围（1-\(totalPages)，支持如 1-3 或 1,3,5）")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                    TextField("例如：1-3", text: $pageRangeInput)
                        .font(.subheadline.monospacedDigit())
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
                        .disabled(isTranslating)
                }
            }

            // 主动作按钮行
            HStack(spacing: 8) {
                if isTranslating {
                    Button(action: onTogglePause) {
                        Label(isPaused ? "继续" : "暂停", systemImage: isPaused ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(role: .destructive, action: onStopTranslate) {
                        Label("停止", systemImage: "stop.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                } else {
                    Button(action: onStartTranslate) {
                        Label("开始翻译", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(action: onTranslateWholeBook) {
                        Label("翻译全书", systemImage: "books.vertical")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("跳过已有译文的页面（当前已译 \(translatedPageCount)/\(totalPages) 页）")
                }
            }

            // 视觉直译与失败重试快捷行
            if !isTranslating {
                HStack(spacing: 6) {
                    Button(action: onTranslateCurrentPageImage) {
                        Label("图片直译本页", systemImage: "photo")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!hasEngine)

                    Button(action: onTranslateClipboardImage) {
                        Label("贴图直译", systemImage: "doc.on.clipboard")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Spacer()

                    if failedCount > 0 {
                        Button(action: onRetryFailed) {
                            Label("重试失败 (\(failedCount))", systemImage: "arrow.clockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(12)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
    }
}

private struct TranslationHeatmapCardView: View {
    @EnvironmentObject private var appState: AppState

    let totalPages: Int
    let currentPage: Int
    let translatedPages: Set<Int>
    let activePageIndex: Int?
    let failedPages: Set<Int>
    @Binding var chunkIndex: Int
    @Binding var inspectedPage: Int?
    let entriesForInspectedPage: [IndexedTranslationFold]
    let isTranslating: Bool
    let onJumpToPage: (Int) -> Void
    let onRetranslatePage: (Int) -> Void
    let onDeletePageTranslations: (Int, Bool) -> Void

    private var chunkCount: Int {
        max(1, (totalPages + 99) / 100)
    }

    private var chunkPages: [Int] {
        let start = min(chunkIndex, chunkCount - 1) * 100
        let end = min(totalPages, start + 100)
        guard start < end else { return [] }
        return Array(start..<end)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 10)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("全书译文进度")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Text("\(translatedPages.count)/\(totalPages) 页")
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(appState.theme.accentBg, in: Capsule())
                    .foregroundStyle(appState.theme.accentText)
                Spacer()
                if chunkCount > 1 {
                    Menu {
                        ForEach(0..<chunkCount, id: \.self) { idx in
                            let s = idx * 100 + 1
                            let e = min(totalPages, (idx + 1) * 100)
                            Button("\(s)-\(e) 页") {
                                chunkIndex = idx
                            }
                        }
                    } label: {
                        let s = min(chunkIndex, chunkCount - 1) * 100 + 1
                        let e = min(totalPages, (min(chunkIndex, chunkCount - 1) + 1) * 100)
                        Text("\(s)-\(e) ▾")
                            .font(.caption2.monospacedDigit())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(chunkPages, id: \.self) { page in
                    let isDone = translatedPages.contains(page)
                    let isActive = activePageIndex == page
                    let isFailed = failedPages.contains(page)
                    let isCurrent = page == currentPage
                    let isInspected = inspectedPage == page

                    Button {
                        inspectedPage = (inspectedPage == page) ? nil : page
                    } label: {
                        Text("\(page + 1)")
                            .font(.system(size: 10, weight: isCurrent ? .bold : .medium).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .frame(height: 22)
                            .background(cellBg(isDone: isDone, isActive: isActive, isFailed: isFailed), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(cellFg(isDone: isDone, isActive: isActive, isFailed: isFailed))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(
                                        isInspected ? appState.theme.accent : (isCurrent ? appState.theme.primaryText : Color.clear),
                                        lineWidth: isInspected ? 2 : 1.2
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            if let page = inspectedPage {
                let charCount = entriesForInspectedPage.reduce(0) { $0 + $1.fold.text.count }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("第 \(page + 1) 页详情")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(appState.theme.primaryText)
                        Text("\(entriesForInspectedPage.count) 段 · \(charCount) 字")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(appState.theme.secondaryText)
                        Spacer()
                        Button("跳页") {
                            onJumpToPage(page)
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("重译") {
                            onRetranslatePage(page)
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isTranslating)

                        if !entriesForInspectedPage.isEmpty {
                            Button("删除", role: .destructive) {
                                onDeletePageTranslations(page, false)
                            }
                            .font(.caption2)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isTranslating)
                        }
                    }

                    if let first = entriesForInspectedPage.first {
                        Text(first.fold.text)
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                            .lineLimit(3)
                    } else {
                        Text("该页尚无译文")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                }
                .padding(8)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
            }
        }
        .padding(12)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
    }

    private func cellBg(isDone: Bool, isActive: Bool, isFailed: Bool) -> Color {
        if isActive { return appState.theme.accent }
        if isFailed { return Color.red.opacity(0.24) }
        if isDone { return Color.green.opacity(0.22) }
        return appState.theme.elevatedBackground
    }

    private func cellFg(isDone: Bool, isActive: Bool, isFailed: Bool) -> Color {
        if isActive { return appState.theme.onAccent }
        if isFailed { return Color.red }
        if isDone { return Color.green }
        return appState.theme.secondaryText
    }
}

private struct TranslationPreviewCardView: View {
    @EnvironmentObject private var appState: AppState

    let isRunning: Bool
    let isPaused: Bool
    let statusLabel: String
    let completedCount: Int
    let totalCount: Int
    let previewText: String
    let errorMessage: String?
    let failedPages: [FailedTranslationPage]
    let onRetryFailed: () -> Void
    let onClearPreview: () -> Void
    let onCopyPreview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if isRunning && !isPaused {
                    ProgressView()
                        .controlSize(.mini)
                } else if isPaused {
                    Image(systemName: "pause.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Image(systemName: (errorMessage == nil && failedPages.isEmpty) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle((errorMessage == nil && failedPages.isEmpty) ? Color.green : Color.orange)
                }
                Text(statusLabel.isEmpty ? "译文预览" : statusLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(appState.theme.primaryText)

                Spacer()

                if !previewText.isEmpty {
                    Button(action: onCopyPreview) {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("复制预览译文")
                }

                if !isRunning {
                    Button(action: onClearPreview) {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isRunning && totalCount > 1 {
                ProgressView(value: Double(completedCount), total: Double(max(totalCount, 1)))
                    .tint(appState.theme.accent)
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if !failedPages.isEmpty && !isRunning {
                HStack(spacing: 8) {
                    let pageNums = failedPages.map { "P\($0.pageIndex + 1)" }.joined(separator: ", ")
                    Text("失败页：\(pageNums)")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("一键重试", action: onRetryFailed)
                        .font(.caption2.weight(.medium))
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.mini)
                }
            }

            if !previewText.isEmpty {
                ScrollView {
                    Text(previewText)
                        .font(.system(size: 13))
                        .foregroundStyle(appState.theme.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(8)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
    }
}

private struct TranslationManagerSectionView: View {
    @EnvironmentObject private var appState: AppState

    let groups: [TranslationPageGroup]
    let totalTranslationCount: Int
    let currentPage: Int
    let currentPageCount: Int
    let isTranslating: Bool
    let canExport: Bool
    let isExportingPDF: Bool
    let lastExportedDoc: LibraryDoc?
    let onJumpToPage: (Int) -> Void
    let onEditSingle: (IndexedTranslationFold) -> Void
    let onRetranslateSingle: (IndexedTranslationFold) -> Void
    let onDeleteSingle: (Int) -> Void
    let onClearCurrentPage: () -> Void
    let onClearAll: () -> Void
    let onExportPDF: () -> Void
    let onOpenExportedDoc: (LibraryDoc) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("译文管理")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Text("\(totalTranslationCount) 条 / \(groups.count) 页")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(appState.theme.accentBg, in: Capsule())
                    .foregroundStyle(appState.theme.accentText)
                Spacer()
            }

            HStack(spacing: 8) {
                Button("清空本页 (\(currentPageCount))", role: .destructive, action: onClearCurrentPage)
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(currentPageCount == 0 || isTranslating)

                Button("清空全部", role: .destructive, action: onClearAll)
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(totalTranslationCount == 0 || isTranslating)

                Spacer()
            }

            HStack(spacing: 8) {
                Button(action: onExportPDF) {
                    HStack(spacing: 6) {
                        if isExportingPDF {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.doc")
                        }
                        Text(isExportingPDF ? "正在导出译文 PDF…" : "导出译文 PDF 入书库")
                    }
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!canExport)

                if let exported = lastExportedDoc {
                    Button {
                        onOpenExportedDoc(exported)
                    } label: {
                        Label("打开生成的文档", systemImage: "book.open")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }

            Divider()

            if groups.isEmpty {
                Text("当前文档尚无译文插空")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups) { group in
                        TranslationPageGroupCardView(
                            group: group,
                            isCurrentPage: group.pageIndex == currentPage,
                            isTranslating: isTranslating,
                            onJumpToPage: { onJumpToPage(group.pageIndex) },
                            onEditSingle: onEditSingle,
                            onRetranslateSingle: onRetranslateSingle,
                            onDeleteSingle: onDeleteSingle
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
    }
}

private struct TranslationPageGroupCardView: View {
    @EnvironmentObject private var appState: AppState

    let group: TranslationPageGroup
    let isCurrentPage: Bool
    let isTranslating: Bool
    let onJumpToPage: () -> Void
    let onEditSingle: (IndexedTranslationFold) -> Void
    let onRetranslateSingle: (IndexedTranslationFold) -> Void
    let onDeleteSingle: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button(action: onJumpToPage) {
                    HStack(spacing: 4) {
                        Text("第 \(group.pageIndex + 1) 页")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isCurrentPage ? appState.theme.accentText : appState.theme.primaryText)
                        Image(systemName: "arrow.up.right.square")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.accent)
                    }
                }
                .buttonStyle(.plain)

                if isCurrentPage {
                    Text("当前页")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(appState.theme.accentBg, in: Capsule())
                        .foregroundStyle(appState.theme.accentText)
                }
                Spacer()
                Text("\(group.items.count) 条")
                    .font(.caption2)
                    .foregroundStyle(appState.theme.secondaryText)
            }

            ForEach(group.items) { entry in
                TranslationFoldItemRow(
                    entry: entry,
                    isTranslating: isTranslating,
                    onEdit: { onEditSingle(entry) },
                    onRetranslate: { onRetranslateSingle(entry) },
                    onDelete: { onDeleteSingle(entry.index) }
                )
            }
        }
        .padding(8)
        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
    }
}

private struct TranslationFoldItemRow: View {
    @EnvironmentObject private var appState: AppState

    let entry: IndexedTranslationFold
    let isTranslating: Bool
    let onEdit: () -> Void
    let onRetranslate: () -> Void
    let onDelete: () -> Void

    @State private var expanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.fold.text)
                .font(.caption)
                .foregroundStyle(appState.theme.primaryText)
                .lineLimit(expanded ? nil : 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        expanded.toggle()
                    }
                }

            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = entry.fold.text
                    appState.showToast("已复制译文", kind: "translate")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(appState.theme.secondaryText)

                Button(action: onEdit) {
                    Label("编辑", systemImage: "pencil")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(appState.theme.secondaryText)
                .disabled(isTranslating)

                Button(action: onRetranslate) {
                    Label("重译", systemImage: "arrow.clockwise")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(appState.theme.secondaryText)
                .disabled(isTranslating)

                Spacer()

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .disabled(isTranslating)
                .help("删除此条译文")
            }
        }
        .padding(8)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor.opacity(0.75)))
    }
}
