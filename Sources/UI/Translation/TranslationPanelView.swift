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

    @StateObject private var jobState = TranslationJobController()

    @State private var scope: TranslationScope = .currentPage
    @State private var selectionInputText: String = ""
    @State private var pageRangeInput: String = ""
    @State private var isExportingPDF: Bool = false
    @State private var confirmClearCurrentPage: Bool = false
    @State private var confirmClearAll: Bool = false

    public init(
        document: LibraryDoc,
        engine: PdfEngine?,
        currentPage: Int,
        folds: Binding<[FoldMark]>,
        pendingSelectionText: Binding<String?>,
        onFoldsChanged: @escaping ([FoldMark]) -> Void
    ) {
        self.document = document
        self.engine = engine
        self.currentPage = currentPage
        self._folds = folds
        self._pendingSelectionText = pendingSelectionText
        self.onFoldsChanged = onFoldsChanged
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
                        isTranslating: jobState.isRunning,
                        onStartTranslate: startTranslation,
                        onStopTranslate: stopTranslation
                    )

                    if jobState.isRunning || !jobState.previewText.isEmpty || jobState.errorMessage != nil {
                        TranslationPreviewCardView(
                            isRunning: jobState.isRunning,
                            statusLabel: jobState.statusLabel,
                            completedCount: jobState.completedPages,
                            totalCount: jobState.totalPages,
                            previewText: jobState.previewText,
                            errorMessage: jobState.errorMessage,
                            onClearPreview: { jobState.clearPreview() },
                            onCopyPreview: {
                                UIPasteboard.general.string = jobState.previewText
                                appState.showToast("已复制译文预览")
                            }
                        )
                    }

                    TranslationManagerSectionView(
                        groups: groupedTranslations,
                        totalTranslationCount: translationEntries.count,
                        currentPage: currentPage,
                        currentPageCount: currentPageTranslationCount,
                        isTranslating: jobState.isRunning,
                        canExport: engine != nil && !translationEntries.isEmpty && !isExportingPDF && !jobState.isRunning,
                        isExportingPDF: isExportingPDF,
                        onDeleteSingle: deleteSingleTranslation,
                        onClearCurrentPage: { confirmClearCurrentPage = true },
                        onClearAll: { confirmClearAll = true },
                        onExportPDF: exportTranslatedPDF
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
            consumePendingSelectionIfNeeded()
        }
        .onDisappear {
            _ = jobState.stop()
        }
        .onChange(of: document.sha256) { _, _ in
            _ = jobState.stop()
            jobState.clearPreview()
        }
        .onChange(of: pendingSelectionText) { _, _ in
            consumePendingSelectionIfNeeded()
        }
        .alert("清空本页译文", isPresented: $confirmClearCurrentPage) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                clearCurrentPageTranslations()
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

    // MARK: - Selection Sync

    private func consumePendingSelectionIfNeeded() {
        guard let raw = pendingSelectionText else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingSelectionText = nil
        guard !cleaned.isEmpty else { return }
        selectionInputText = cleaned
        scope = .selection
    }

    // MARK: - Translation Execution

    private func startTranslation() {
        guard !jobState.isRunning else { return }

        var tasks: [PageTranslationTask] = []
        switch scope {
        case .selection:
            let text = selectionInputText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                appState.showToast("请先选中 PDF 文字或粘贴待翻译内容")
                return
            }
            tasks.append(PageTranslationTask(pageIndex: currentPage, sourceText: text))

        case .currentPage:
            let text = extractTextForPage(currentPage)
            guard !text.isEmpty else {
                appState.showToast("第 \(currentPage + 1) 页未提取到可用文本，可改用选区粘贴翻译")
                return
            }
            tasks.append(PageTranslationTask(pageIndex: currentPage, sourceText: text))

        case .pageRange:
            let pages = Self.parsePageRange(pageRangeInput, totalPages: totalPages)
            guard !pages.isEmpty else {
                appState.showToast("请输入有效的页码范围（例如 1-3 或 1,3,5）")
                return
            }
            var skippedEmpty = 0
            for pageIdx in pages {
                let text = extractTextForPage(pageIdx)
                if text.isEmpty {
                    skippedEmpty += 1
                } else {
                    tasks.append(PageTranslationTask(pageIndex: pageIdx, sourceText: text))
                }
            }
            guard !tasks.isEmpty else {
                appState.showToast("所选页码范围内均未提取到可用文本")
                return
            }
            if skippedEmpty > 0 {
                appState.showToast("已跳过 \(skippedEmpty) 个无文本页面")
            }
        }

        let settingsSnapshot = appState.settings
        jobState.start(
            tasks: tasks,
            settings: settingsSnapshot,
            onPageFinished: { pageIndex, translated in
                appendTranslationFold(page: pageIndex, translated: translated)
            },
            onAllFinished: { completedCount in
                if !appState.settings.translateVisible {
                    appState.showToast("已完成 \(completedCount) 项翻译（当前页面译文处于隐藏状态）")
                } else {
                    appState.showToast("已完成 \(completedCount) 项翻译")
                }
            },
            onCancelled: { completedCount in
                if completedCount > 0 {
                    appState.showToast("已停止翻译（已保存 \(completedCount) 页译文）")
                } else {
                    appState.showToast("已停止翻译")
                }
            },
            onFailed: { message in
                appState.showToast("翻译失败：\(message)")
            }
        )
    }

    private func stopTranslation() {
        let result = jobState.stop()
        guard result.wasRunning else { return }
        if result.completedCount > 0 {
            appState.showToast("已停止翻译（已保存 \(result.completedCount) 页译文）")
        } else {
            appState.showToast("已停止翻译")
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

    // MARK: - Manage & Export Translations

    private func deleteSingleTranslation(at index: Int) {
        guard folds.indices.contains(index) else { return }
        var next = folds
        next.remove(at: index)
        folds = next
        onFoldsChanged(next)
        appState.showToast("已删除该条译文")
    }

    private func clearCurrentPageTranslations() {
        let next = folds.filter { fold in
            !(Self.isTranslationFold(fold) && fold.endPage == currentPage)
        }
        folds = next
        onFoldsChanged(next)
        appState.showToast("已清空第 \(currentPage + 1) 页译文")
    }

    private func clearAllTranslations() {
        let next = folds.filter { !Self.isTranslationFold($0) }
        folds = next
        onFoldsChanged(next)
        appState.showToast("已清空本文档全部译文")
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
                _ = appState.libraryRepo.registerFile(outputURL)
                appState.refreshLibrary()
                isExportingPDF = false
                let name = outputURL.deletingPathExtension().lastPathComponent
                appState.showToast("已导出译文 PDF 入书库：《\(name)》")
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
                isExportingPDF = false
                appState.showToast("导出译文 PDF 失败：\(error.localizedDescription)")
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

// MARK: - Job Controller

private struct PageTranslationTask {
    let pageIndex: Int
    let sourceText: String
}

@MainActor
private final class TranslationJobController: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var statusLabel: String = ""
    @Published var completedPages: Int = 0
    @Published var totalPages: Int = 0
    @Published var previewText: String = ""
    @Published var errorMessage: String?

    private var activeRunId: UUID?
    private var jobTask: Task<Void, Never>?
    private var activeConsumerTask: Task<Void, Never>?

    func start(
        tasks: [PageTranslationTask],
        settings: AppSettings,
        onPageFinished: @escaping @MainActor (Int, String) -> Void,
        onAllFinished: @escaping @MainActor (Int) -> Void,
        onCancelled: @escaping @MainActor (Int) -> Void,
        onFailed: @escaping @MainActor (String) -> Void
    ) {
        jobTask?.cancel()
        activeConsumerTask?.cancel()
        let runId = UUID()
        activeRunId = runId
        errorMessage = nil
        previewText = ""
        completedPages = 0
        totalPages = tasks.count
        isRunning = true

        jobTask = Task { [weak self] in
            guard let self else { return }
            var finishedCount = 0
            for (idx, item) in tasks.enumerated() {
                guard self.activeRunId == runId else { return }
                if Task.isCancelled {
                    self.finishRunning()
                    onCancelled(finishedCount)
                    return
                }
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
                    let translated = try await LlmClient.translateText(
                        settings: settings,
                        sourceText: item.sourceText,
                        onDelta: { delta in
                            continuation.yield(delta)
                        }
                    )
                    continuation.finish()
                    await consumer.value

                    guard self.activeRunId == runId else { return }
                    if Task.isCancelled {
                        self.finishRunning()
                        onCancelled(finishedCount)
                        return
                    }
                    self.previewText = translated
                    onPageFinished(item.pageIndex, translated)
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
                    continuation.finish()
                    consumer.cancel()
                    guard self.activeRunId == runId else { return }
                    let msg = error.localizedDescription
                    self.errorMessage = msg
                    self.finishRunning()
                    onFailed(msg)
                    return
                }
            }

            guard self.activeRunId == runId else { return }
            self.statusLabel = "翻译完成"
            self.finishRunning()
            onAllFinished(finishedCount)
        }
    }

    @discardableResult
    func stop() -> (wasRunning: Bool, completedCount: Int) {
        let wasRunning = isRunning || jobTask != nil
        let done = completedPages
        activeRunId = nil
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
        }
    }

    private func finishRunning() {
        activeRunId = nil
        isRunning = false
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
                    .background(appState.theme.accent.opacity(0.12), in: Capsule())
                    .foregroundStyle(appState.theme.accent)
            }

            HStack(spacing: 12) {
                Toggle("保护公式", isOn: $protectFormulas)
                    .font(.caption)
                    .toggleStyle(.switch)
                    .controlSize(.mini)

                Toggle("显示译文", isOn: $translateVisible)
                    .font(.caption)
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
    let isTranslating: Bool
    let onStartTranslate: () -> Void
    let onStopTranslate: () -> Void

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
                            .frame(minHeight: 84, maxHeight: 140)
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
                        Text("自动提取 PDF 原生文本或已有版面识别文本，完成后插入页面插空。")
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

            HStack(spacing: 8) {
                if isTranslating {
                    Button(role: .destructive, action: onStopTranslate) {
                        Label("停止翻译", systemImage: "stop.circle.fill")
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
                }
            }
        }
        .padding(12)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
    }
}

private struct TranslationPreviewCardView: View {
    @EnvironmentObject private var appState: AppState

    let isRunning: Bool
    let statusLabel: String
    let completedCount: Int
    let totalCount: Int
    let previewText: String
    let errorMessage: String?
    let onClearPreview: () -> Void
    let onCopyPreview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: errorMessage == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(errorMessage == nil ? Color.green : Color.red)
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

            if !previewText.isEmpty {
                ScrollView {
                    Text(previewText)
                        .font(.system(size: 13))
                        .foregroundStyle(appState.theme.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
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
    let onDeleteSingle: (Int) -> Void
    let onClearCurrentPage: () -> Void
    let onClearAll: () -> Void
    let onExportPDF: () -> Void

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
                    .background(appState.theme.accent.opacity(0.12), in: Capsule())
                    .foregroundStyle(appState.theme.accent)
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
    let onDeleteSingle: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("第 \(group.pageIndex + 1) 页")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isCurrentPage ? appState.theme.accent : appState.theme.primaryText)
                if isCurrentPage {
                    Text("当前页")
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(appState.theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(appState.theme.accent)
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
    let onDelete: () -> Void

    @State private var expanded: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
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

                VStack(spacing: 6) {
                    Button {
                        UIPasteboard.general.string = entry.fold.text
                        appState.showToast("已复制译文")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("复制译文")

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
        }
        .padding(8)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor.opacity(0.75)))
    }
}
