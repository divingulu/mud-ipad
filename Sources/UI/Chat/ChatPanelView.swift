import SwiftUI
import UIKit

public struct ChatPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let currentPage: Int
    @Binding public var pendingQuote: String?
    @Binding public var pendingImageBase64: String?
    public let onJumpToPage: (Int) -> Void

    @StateObject private var streamState = ChatStreamController()

    @State private var scope: ChatThreadScope = .currentDoc
    @State private var threads: [ChatThread] = []
    @State private var selectedThreadId: String?
    @State private var messages: [ChatMessage] = []
    @State private var inputText: String = ""

    @State private var renamingThread: ChatThread?
    @State private var renameInput: String = ""
    @State private var deletingThread: ChatThread?
    @State private var previewImage: UIImage?

    public init(
        document: LibraryDoc,
        currentPage: Int,
        pendingQuote: Binding<String?>,
        pendingImageBase64: Binding<String?>,
        onJumpToPage: @escaping (Int) -> Void
    ) {
        self.document = document
        self.currentPage = currentPage
        self._pendingQuote = pendingQuote
        self._pendingImageBase64 = pendingImageBase64
        self.onJumpToPage = onJumpToPage
    }

    private var selectedThread: ChatThread? {
        guard let id = selectedThreadId else { return nil }
        return threads.first(where: { $0.id == id })
    }

    private var isStreamingCurrentThread: Bool {
        streamState.isStreaming && streamState.streamingThreadId == selectedThreadId
    }

    private var canSend: Bool {
        guard !streamState.isStreaming else { return false }
        let hasText = !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasQuote = !(pendingQuote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasImg = !(pendingImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasText || hasQuote || hasImg
    }

    public var body: some View {
        VStack(spacing: 0) {
            ChatThreadBarView(
                scope: $scope,
                threads: threads,
                selectedThread: selectedThread,
                onSelectThread: selectThread,
                onNewThread: createNewThread,
                onRenameThread: { thread in
                    renameInput = thread.title
                    renamingThread = thread
                },
                onDeleteThread: { deletingThread = $0 },
                onPinToWhiteboard: pinCurrentThreadToWhiteboard
            )

            Divider()

            ChatMessageListView(
                messages: messages,
                isStreaming: isStreamingCurrentThread,
                streamingText: streamState.streamingText,
                streamingReasoning: streamState.streamingReasoning,
                autoScrollMode: appState.settings.chatAutoScroll,
                modelName: appState.settings.chatModel,
                onJumpToPage: onJumpToPage,
                onTapImage: { previewImage = $0 }
            )

            if let errorMsg = streamState.errorMessage, !errorMsg.isEmpty {
                ChatErrorBannerView(
                    message: errorMsg,
                    onDismiss: { streamState.errorMessage = nil }
                )
            }

            Divider()

            ChatComposerView(
                inputText: $inputText,
                pendingQuote: $pendingQuote,
                pendingImageBase64: $pendingImageBase64,
                currentPage: currentPage,
                isStreaming: streamState.isStreaming,
                canSend: canSend,
                onSend: sendCurrentMessage,
                onStop: stopStreaming,
                onTapPendingImage: { previewImage = $0 }
            )
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            reloadThreads(keepSelection: true)
        }
        .onDisappear {
            _ = streamState.stop()
        }
        .onChange(of: document.sha256) { _, _ in
            _ = streamState.stop()
            reloadThreads(keepSelection: false)
        }
        .onChange(of: scope) { _, _ in
            reloadThreads(keepSelection: true)
        }
        .alert("重命名对话", isPresented: Binding(
            get: { renamingThread != nil },
            set: { if !$0 { renamingThread = nil } }
        )) {
            TextField("输入新名称", text: $renameInput)
            Button("取消", role: .cancel) { renamingThread = nil }
            Button("保存") {
                if let target = renamingThread {
                    let clean = renameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty {
                        appState.workspaceRepo.renameChatThread(id: target.id, title: clean)
                        reloadThreads(keepSelection: true)
                    }
                }
                renamingThread = nil
            }
        }
        .alert("确认删除对话", isPresented: Binding(
            get: { deletingThread != nil },
            set: { if !$0 { deletingThread = nil } }
        )) {
            Button("取消", role: .cancel) { deletingThread = nil }
            Button("删除", role: .destructive) {
                if let target = deletingThread {
                    deleteThread(target)
                }
                deletingThread = nil
            }
        } message: {
            Text("确定删除对话「\(deletingThread?.title ?? "")」？")
        }
        .sheet(isPresented: Binding(
            get: { previewImage != nil },
            set: { if !$0 { previewImage = nil } }
        )) {
            if let img = previewImage {
                ChatImagePreviewSheet(image: img) {
                    previewImage = nil
                }
            }
        }
    }

    // MARK: - Thread Operations

    private func reloadThreads(keepSelection: Bool) {
        let shaFilter: String? = (scope == .currentDoc) ? document.sha256 : nil
        let fetched = appState.workspaceRepo.listChatThreads(sha256: shaFilter)
        threads = fetched

        if keepSelection, let curId = selectedThreadId,
           fetched.contains(where: { $0.id == curId }) {
            messages = appState.workspaceRepo.listChatMessages(threadId: curId)
            return
        }

        if let first = fetched.first {
            selectedThreadId = first.id
            messages = appState.workspaceRepo.listChatMessages(threadId: first.id)
        } else {
            selectedThreadId = nil
            messages = []
        }
    }

    private func selectThread(_ thread: ChatThread) {
        selectedThreadId = thread.id
        messages = appState.workspaceRepo.listChatMessages(threadId: thread.id)
        streamState.errorMessage = nil
    }

    private func createNewThread() {
        let defaultTitle = "第 \(currentPage + 1) 页对话"
        let created = appState.workspaceRepo.createChatThread(
            sha256: document.sha256,
            title: defaultTitle,
            pageIndex: currentPage,
            quote: ""
        )
        reloadThreads(keepSelection: false)
        selectedThreadId = created.id
        messages = []
        streamState.errorMessage = nil
    }

    private func deleteThread(_ target: ChatThread) {
        if streamState.streamingThreadId == target.id {
            _ = streamState.stop()
        }
        appState.workspaceRepo.softDeleteChatThread(id: target.id)
        if selectedThreadId == target.id {
            selectedThreadId = nil
        }
        reloadThreads(keepSelection: true)
        appState.showToast("已删除对话")
    }

    private func pinCurrentThreadToWhiteboard() {
        guard let thread = selectedThread else {
            appState.showToast("请先新建或选择一个对话")
            return
        }
        let existing = appState.workspaceRepo.listBoardCards()
        if existing.contains(where: { $0.threadId == thread.id }) {
            appState.showToast("该对话已在白板中")
            return
        }
        let idx = existing.count
        let col = idx % 4
        let row = idx / 4
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let card = BoardCard(
            threadId: thread.id,
            x: 60 + Double(col) * 360,
            y: 60 + Double(row) * 280,
            w: 340,
            h: 260,
            createdAt: now
        )
        appState.workspaceRepo.upsertBoardCard(card)
        appState.showToast("已将「\(thread.title)」加入白板")
    }

    // MARK: - Messaging & Streaming

    private func sendCurrentMessage() {
        guard canSend else { return }

        let rawInput = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawQuote = pendingQuote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawImage = pendingImageBase64.map(ChatImageCodec.stripDataURLPrefix) ?? ""

        let fallbackPrompt = appState.settings.chatExplainPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let promptText: String
        if !rawInput.isEmpty {
            promptText = rawInput
        } else {
            promptText = fallbackPrompt.isEmpty ? "请解释这段内容。" : fallbackPrompt
        }

        // 确保存在当前会话
        let activeThread: ChatThread
        if let existing = selectedThread {
            activeThread = existing
        } else {
            let autoTitle = makeThreadTitle(prompt: promptText, quote: rawQuote)
            activeThread = appState.workspaceRepo.createChatThread(
                sha256: document.sha256,
                title: autoTitle,
                pageIndex: currentPage,
                quote: String(rawQuote.prefix(200))
            )
            selectedThreadId = activeThread.id
        }

        // 若该会话尚无消息且标题仍为默认页码占位名，用首问生成可读标题
        let priorMessages = appState.workspaceRepo.listChatMessages(threadId: activeThread.id)
        if priorMessages.isEmpty && activeThread.title.hasSuffix("页对话") {
            let refined = makeThreadTitle(prompt: promptText, quote: rawQuote)
            appState.workspaceRepo.renameChatThread(id: activeThread.id, title: refined)
        }

        // 构造用户消息部件
        var userParts: [ChatPart] = []
        let composedText: String
        if !rawQuote.isEmpty {
            let quotedBlock = rawQuote
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { "> \($0)" }
                .joined(separator: "\n")
            composedText = "\(quotedBlock)\n（第 \(currentPage + 1) 页）\n\n\(promptText)"
        } else {
            composedText = promptText
        }
        userParts.append(ChatPart(type: "text", text: composedText))
        if !rawImage.isEmpty {
            userParts.append(ChatPart(type: "image", text: "", imageBase64: rawImage))
        }

        // 持久化用户消息与锚点
        let savedUserMsg = appState.workspaceRepo.appendChatMessage(
            threadId: activeThread.id,
            role: "user",
            parts: userParts
        )
        if !rawQuote.isEmpty {
            appState.workspaceRepo.addChatAnchor(
                threadId: activeThread.id,
                messageId: savedUserMsg.id,
                sha256: document.sha256,
                pageIndex: currentPage,
                rects: [],
                quote: String(rawQuote.prefix(240)),
                label: "第 \(currentPage + 1) 页引用",
                kind: "text"
            )
        }
        if !rawImage.isEmpty {
            appState.workspaceRepo.addChatAnchor(
                threadId: activeThread.id,
                messageId: savedUserMsg.id,
                sha256: document.sha256,
                pageIndex: currentPage,
                rects: [],
                quote: rawQuote.isEmpty ? "第 \(currentPage + 1) 页截图" : String(rawQuote.prefix(240)),
                label: "第 \(currentPage + 1) 页截图",
                kind: "image"
            )
        }
        if rawQuote.isEmpty && rawImage.isEmpty && priorMessages.isEmpty {
            appState.workspaceRepo.addChatAnchor(
                threadId: activeThread.id,
                messageId: savedUserMsg.id,
                sha256: document.sha256,
                pageIndex: currentPage,
                rects: [],
                quote: String(promptText.prefix(120)),
                label: "第 \(currentPage + 1) 页",
                kind: "text"
            )
        }

        // 清空待发送输入与附件
        inputText = ""
        pendingQuote = nil
        pendingImageBase64 = nil

        reloadThreads(keepSelection: true)
        let historySnapshot = appState.workspaceRepo.listChatMessages(threadId: activeThread.id)
        let settingsSnapshot = appState.settings
        let targetThreadId = activeThread.id

        streamState.start(
            threadId: targetThreadId,
            settings: settingsSnapshot,
            history: historySnapshot,
            onCompleted: { finalText, finalReasoning in
                var assistantParts: [ChatPart] = []
                let cleanReasoning = finalReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanText = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanReasoning.isEmpty {
                    assistantParts.append(ChatPart(type: "reasoning", text: cleanReasoning))
                }
                if !cleanText.isEmpty {
                    assistantParts.append(ChatPart(type: "text", text: cleanText))
                }
                guard !assistantParts.isEmpty else {
                    streamState.errorMessage = "模型未返回有效内容"
                    appState.showToast("模型未返回有效内容")
                    return
                }
                _ = appState.workspaceRepo.appendChatMessage(
                    threadId: targetThreadId,
                    role: "assistant",
                    parts: assistantParts
                )
                reloadThreads(keepSelection: true)
            },
            onCancelled: {
                appState.showToast("已停止生成")
            },
            onFailed: { message in
                appState.showToast(message)
            }
        )
    }

    private func stopStreaming() {
        if streamState.stop() {
            appState.showToast("已停止生成")
        }
    }

    private func makeThreadTitle(prompt: String, quote: String) -> String {
        let base = prompt.isEmpty ? quote : prompt
        let singleLine = base
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "第 \(currentPage + 1) 页对话" }
        return String(singleLine.prefix(20))
    }
}

// MARK: - Stream Controller

@MainActor
private final class ChatStreamController: ObservableObject {
    @Published var isStreaming: Bool = false
    @Published var streamingThreadId: String?
    @Published var streamingText: String = ""
    @Published var streamingReasoning: String = ""
    @Published var errorMessage: String?

    private var activeRunId: UUID?
    private var streamTask: Task<Void, Never>?
    private var consumerTask: Task<Void, Never>?

    func start(
        threadId: String,
        settings: AppSettings,
        history: [ChatMessage],
        onCompleted: @escaping @MainActor (String, String) -> Void,
        onCancelled: @escaping @MainActor () -> Void,
        onFailed: @escaping @MainActor (String) -> Void
    ) {
        streamTask?.cancel()
        consumerTask?.cancel()
        let runId = UUID()
        activeRunId = runId
        errorMessage = nil
        streamingThreadId = threadId
        streamingText = ""
        streamingReasoning = ""
        isStreaming = true

        var continuationBox: AsyncStream<StreamChunk>.Continuation!
        let chunkStream = AsyncStream<StreamChunk> { continuation in
            continuationBox = continuation
        }
        let continuation = continuationBox!

        let consumer = Task { @MainActor [weak self] in
            for await chunk in chunkStream {
                guard let self, self.activeRunId == runId, !Task.isCancelled else { break }
                if !chunk.reasoningDelta.isEmpty {
                    self.streamingReasoning.append(chunk.reasoningDelta)
                }
                if !chunk.textDelta.isEmpty {
                    self.streamingText.append(chunk.textDelta)
                }
            }
        }
        consumerTask = consumer

        streamTask = Task { [weak self] in
            defer {
                continuation.finish()
            }
            do {
                let result = try await LlmClient.streamChat(
                    settings: settings,
                    history: history,
                    onDelta: { chunk in
                        continuation.yield(chunk)
                    }
                )
                continuation.finish()
                await consumer.value
                guard let self, self.activeRunId == runId else { return }
                if Task.isCancelled {
                    self.resetStreaming()
                    onCancelled()
                    return
                }
                self.resetStreaming()
                onCompleted(result.text, result.reasoning)
            } catch is CancellationError {
                consumer.cancel()
                guard let self, self.activeRunId == runId else { return }
                self.resetStreaming()
                onCancelled()
            } catch {
                consumer.cancel()
                guard let self, self.activeRunId == runId else { return }
                let msg = error.localizedDescription
                self.resetStreaming()
                self.errorMessage = msg
                onFailed(msg)
            }
        }
    }

    @discardableResult
    func stop() -> Bool {
        let wasActive = isStreaming || streamTask != nil
        activeRunId = nil
        streamTask?.cancel()
        consumerTask?.cancel()
        resetStreaming()
        return wasActive
    }

    private func resetStreaming() {
        activeRunId = nil
        isStreaming = false
        streamingThreadId = nil
        streamingText = ""
        streamingReasoning = ""
        streamTask = nil
        consumerTask = nil
    }
}

// MARK: - Subviews & Helpers

private enum ChatThreadScope: String, CaseIterable {
    case currentDoc = "本文档"
    case allDocs = "全部文档"
}

private struct ChatThreadBarView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var scope: ChatThreadScope
    let threads: [ChatThread]
    let selectedThread: ChatThread?
    let onSelectThread: (ChatThread) -> Void
    let onNewThread: () -> Void
    let onRenameThread: (ChatThread) -> Void
    let onDeleteThread: (ChatThread) -> Void
    let onPinToWhiteboard: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("", selection: $scope) {
                    ForEach(ChatThreadScope.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 156)

                Spacer(minLength: 4)

                Button(action: onPinToWhiteboard) {
                    Label("加入白板", systemImage: "rectangle.badge.plus")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(selectedThread == nil)

                Button(action: onNewThread) {
                    Image(systemName: "plus")
                        .font(.subheadline)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("新建对话")
            }

            HStack(spacing: 8) {
                Menu {
                    if threads.isEmpty {
                        Text("暂无历史对话")
                    } else {
                        ForEach(threads) { thread in
                            Button {
                                onSelectThread(thread)
                            } label: {
                                HStack {
                                    Text(thread.title.isEmpty ? "未命名对话" : thread.title)
                                    if thread.id == selectedThread?.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.caption)
                            .foregroundStyle(appState.theme.accent)
                        Text(selectedThread?.title ?? "选择或新建对话")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(appState.theme.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
                }
                .buttonStyle(.plain)

                if let current = selectedThread {
                    Menu {
                        Button {
                            onRenameThread(current)
                        } label: {
                            Label("重命名", systemImage: "pencil")
                        }
                        Button {
                            onPinToWhiteboard()
                        } label: {
                            Label("加入白板", systemImage: "rectangle.3.group")
                        }
                        Divider()
                        Button(role: .destructive) {
                            onDeleteThread(current)
                        } label: {
                            Label("删除对话", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("对话操作")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appState.theme.surfaceBackground)
    }
}

private struct ChatMessageListView: View {
    @EnvironmentObject private var appState: AppState

    let messages: [ChatMessage]
    let isStreaming: Bool
    let streamingText: String
    let streamingReasoning: String
    let autoScrollMode: String
    let modelName: String
    let onJumpToPage: (Int) -> Void
    let onTapImage: (UIImage) -> Void

    private let bottomAnchorId = "chat-bottom-anchor"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if messages.isEmpty && !isStreaming {
                    ChatEmptyStateView(modelName: modelName)
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(messages) { msg in
                            ChatMessageRowView(
                                message: msg,
                                onJumpToPage: onJumpToPage,
                                onTapImage: onTapImage
                            )
                            .id(msg.id)
                        }

                        if isStreaming {
                            StreamingAssistantBubbleView(
                                text: streamingText,
                                reasoning: streamingReasoning,
                                onJumpToPage: onJumpToPage
                            )
                            .id("streaming-assistant")
                        }

                        Color.clear
                            .frame(height: 1)
                            .id(bottomAnchorId)
                    }
                    .padding(12)
                }
            }
            .background(appState.theme.canvasBackground.opacity(0.4))
            .onChange(of: messages.count) { _, _ in
                guard autoScrollMode != "off" else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(bottomAnchorId, anchor: .bottom)
                }
            }
            .onChange(of: streamingText.count) { _, _ in
                guard autoScrollMode == "follow" else { return }
                proxy.scrollTo(bottomAnchorId, anchor: .bottom)
            }
            .onChange(of: streamingReasoning.count) { _, _ in
                guard autoScrollMode == "follow" else { return }
                proxy.scrollTo(bottomAnchorId, anchor: .bottom)
            }
        }
    }
}

private struct ChatEmptyStateView: View {
    @EnvironmentObject private var appState: AppState

    let modelName: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.bubble")
                .font(.system(size: 32))
                .foregroundStyle(appState.theme.secondaryText)
            Text("开始阅读讨论")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appState.theme.primaryText)
            Text("选中 PDF 文字或截取公式区域后，可直接附带到下方输入框提问。")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
                .multilineTextAlignment(.center)
            if !modelName.isEmpty {
                Text("当前模型：\(modelName)")
                    .font(.caption2)
                    .foregroundStyle(appState.theme.secondaryText.opacity(0.85))
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 56)
    }
}

private struct ChatMessageRowView: View {
    @EnvironmentObject private var appState: AppState

    let message: ChatMessage
    let onJumpToPage: (Int) -> Void
    let onTapImage: (UIImage) -> Void

    private var textContent: String {
        message.parts
            .filter { $0.type == "text" }
            .map { $0.text }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private var reasoningContent: String {
        message.parts
            .filter { $0.type == "reasoning" }
            .map { $0.text }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private var images: [UIImage] {
        message.parts
            .compactMap { $0.imageBase64 }
            .compactMap(ChatImageCodec.decodeUIImage)
    }

    var body: some View {
        if message.role == "user" {
            userBubble
        } else {
            assistantBubble
        }
    }

    private var userBubble: some View {
        HStack {
            Spacer(minLength: 28)
            VStack(alignment: .leading, spacing: 8) {
                if !images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 96, height: 72)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
                                    .onTapGesture { onTapImage(img) }
                            }
                        }
                    }
                }
                if !textContent.isEmpty {
                    Text(textContent)
                        .font(.system(size: 14))
                        .foregroundStyle(appState.theme.primaryText)
                        .textSelection(.enabled)
                }
            }
            .padding(10)
            .background(appState.theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.accent.opacity(0.28)))
        }
    }

    private var assistantBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !reasoningContent.isEmpty {
                ChatReasoningBlock(text: reasoningContent, isLive: false)
            }
            if !textContent.isEmpty {
                MarkdownView(
                    text: textContent,
                    fontSize: 14,
                    onPageTap: onJumpToPage
                )
                HStack {
                    Spacer()
                    Button {
                        UIPasteboard.general.string = textContent
                        appState.showToast("已复制回答")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(appState.theme.secondaryText)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.borderColor))
    }
}

private struct StreamingAssistantBubbleView: View {
    @EnvironmentObject private var appState: AppState

    let text: String
    let reasoning: String
    let onJumpToPage: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("正在回复…")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
            }

            if !reasoning.isEmpty {
                ChatReasoningBlock(text: reasoning, isLive: true)
            }

            if !text.isEmpty {
                MarkdownView(
                    text: text,
                    fontSize: 14,
                    onPageTap: onJumpToPage
                )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.accent.opacity(0.45)))
    }
}

private struct ChatReasoningBlock: View {
    @EnvironmentObject private var appState: AppState

    let text: String
    let isLive: Bool
    @State private var isExpanded: Bool

    init(text: String, isLive: Bool) {
        self.text = text
        self.isLive = isLive
        self._isExpanded = State(initialValue: isLive)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                    Text(isLive ? "思考过程（实时）" : "思考过程")
                        .font(.caption.weight(.medium))
                    Text("(\(text.count) 字)")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                    Spacer()
                }
                .foregroundStyle(appState.theme.secondaryText)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        }
        .padding(8)
        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
    }
}

private struct ChatErrorBannerView: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.08))
    }
}

private struct ChatComposerView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var inputText: String
    @Binding var pendingQuote: String?
    @Binding var pendingImageBase64: String?
    let currentPage: Int
    let isStreaming: Bool
    let canSend: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onTapPendingImage: (UIImage) -> Void

    private var cleanPendingQuote: String {
        pendingQuote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var hasPendingImage: Bool {
        !(pendingImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private var pendingUIImage: UIImage? {
        guard let raw = pendingImageBase64, !raw.isEmpty else { return nil }
        return ChatImageCodec.decodeUIImage(raw)
    }

    var body: some View {
        VStack(spacing: 8) {
            if !cleanPendingQuote.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(appState.theme.accent)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("引用 · 第 \(currentPage + 1) 页")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appState.theme.accent)
                        Text(cleanPendingQuote)
                            .font(.caption)
                            .foregroundStyle(appState.theme.primaryText)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 4)
                    Button {
                        pendingQuote = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("移除引用")
                }
                .padding(8)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
            }

            if hasPendingImage {
                HStack(spacing: 8) {
                    if let img = pendingUIImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
                            .onTapGesture { onTapPendingImage(img) }
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(appState.theme.canvasBackground)
                            .frame(width: 64, height: 48)
                            .overlay {
                                Image(systemName: "photo")
                                    .foregroundStyle(appState.theme.secondaryText)
                            }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("待发送截图 · 第 \(currentPage + 1) 页")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(appState.theme.primaryText)
                        Text("留空直接发送将使用默认解释提示词")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    Spacer(minLength: 4)
                    Button {
                        pendingImageBase64 = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("移除截图")
                }
                .padding(8)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    (cleanPendingQuote.isEmpty && !hasPendingImage) ? "输入问题..." : "补充问题（留空直接解释）...",
                    text: $inputText,
                    axis: .vertical
                )
                .font(.system(size: 14))
                .lineLimit(1...5)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))

                if isStreaming {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.subheadline)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .help("停止生成")
                } else {
                    Button(action: onSend) {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
                    .help("发送")
                }
            }
        }
        .padding(10)
        .background(appState.theme.surfaceBackground)
    }
}

private struct ChatImagePreviewSheet: View {
    let image: UIImage
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
            }
            .navigationTitle("图片预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭", action: onClose)
                }
            }
        }
    }
}

private enum ChatImageCodec {
    static func stripDataURLPrefix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: ";base64,") {
            return String(trimmed[range.upperBound...])
                .replacingOccurrences(of: "\n", with: "")
                .replacingOccurrences(of: "\r", with: "")
        }
        return trimmed
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
    }

    static func decodeUIImage(_ raw: String) -> UIImage? {
        let clean = stripDataURLPrefix(raw)
        guard !clean.isEmpty,
              let data = Data(base64Encoded: clean, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }
}
