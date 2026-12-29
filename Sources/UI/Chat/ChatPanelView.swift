import PhotosUI
import SwiftUI
import UIKit

public struct ChatPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let currentPage: Int
    @Binding public var pendingQuote: String?
    @Binding public var pendingImageBase64: String?
    public let onJumpToPage: (Int) -> Void
    public let onAddToNotes: ((String) -> Void)?
    public let onOpenDocument: ((String, Int) -> Void)?
    public let onJumpToPageWithY: ((Int, Double?) -> Void)?

    @StateObject private var streamState = ChatStreamController()

    @State private var scope: ChatThreadScope = .currentDoc
    @State private var threads: [ChatThread] = []
    @State private var threadMessageCounts: [String: Int] = [:]
    @State private var selectedThreadId: String?
    @State private var messages: [ChatMessage] = []
    @State private var threadAnchors: [ChatAnchor] = []
    @State private var inputText: String = ""
    @State private var pendingImages: [String] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []

    // 历史、设置、选字、灯箱
    @State private var showHistorySheet: Bool = false
    @State private var showChatSettingsSheet: Bool = false
    @State private var includeQuoteOnSelect: Bool = true
    @State private var refsExpanded: Bool = true
    @State private var availableModels: [String] = []
    @State private var isLoadingModels: Bool = false
    @State private var showCustomModelAlert: Bool = false
    @State private var customModelInput: String = ""

    // 编辑/重发与截断确认
    @State private var editingMessageTarget: ChatMessage?
    @State private var pendingTruncateAction: PendingTruncateAction?

    // 线程管理 & 预览弹窗
    @State private var renamingThread: ChatThread?
    @State private var renameInput: String = ""
    @State private var deletingThread: ChatThread?
    @State private var previewImage: UIImage?
    @State private var textSelectPayload: ChatTextSelectPayload?
    @State private var savedScrollMessageId: String?

    private static let includeQuoteKey = "mud.chat.includeQuote"

    public init(
        document: LibraryDoc,
        currentPage: Int,
        pendingQuote: Binding<String?>,
        pendingImageBase64: Binding<String?>,
        onJumpToPage: @escaping (Int) -> Void,
        onAddToNotes: ((String) -> Void)? = nil,
        onOpenDocument: ((String, Int) -> Void)? = nil,
        onJumpToPageWithY: ((Int, Double?) -> Void)? = nil
    ) {
        self.document = document
        self.currentPage = currentPage
        self._pendingQuote = pendingQuote
        self._pendingImageBase64 = pendingImageBase64
        self.onJumpToPage = onJumpToPage
        self.onAddToNotes = onAddToNotes
        self.onOpenDocument = onOpenDocument
        self.onJumpToPageWithY = onJumpToPageWithY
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
        let hasImg = !pendingImages.isEmpty || !(pendingImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasText || hasQuote || hasImg
    }

    private var docTitleBySha: [String: String] {
        Dictionary(uniqueKeysWithValues: appState.documents.map { ($0.sha256, $0.title) })
    }

    public var body: some View {
        VStack(spacing: 0) {
            ChatThreadBarView(
                scope: $scope,
                threadCount: threads.count,
                selectedThread: selectedThread,
                onOpenHistory: { showHistorySheet = true },
                onOpenSettings: { showChatSettingsSheet = true },
                onNewThread: createNewThread,
                onRenameThread: { thread in
                    renameInput = thread.title
                    renamingThread = thread
                },
                onDeleteThread: { deletingThread = $0 },
                onPinToWhiteboard: pinCurrentThreadToWhiteboard
            )

            if appState.settings.chatRefsVisible && !threadAnchors.isEmpty {
                Divider()
                ChatAnchorsCollapsibleBar(
                    anchors: threadAnchors,
                    currentDocSha: document.sha256,
                    docTitleBySha: docTitleBySha,
                    isExpanded: $refsExpanded,
                    onTapAnchor: openAnchor
                )
            }

            Divider()

            ChatMessageListView(
                messages: messages,
                isStreaming: isStreamingCurrentThread,
                streamingText: streamState.streamingText,
                streamingReasoning: streamState.streamingReasoning,
                streamingStartedAt: streamState.startedAt,
                streamingModelName: streamState.activeModelName,
                autoScrollMode: appState.settings.chatAutoScroll,
                modelName: appState.settings.chatModel,
                savedScrollMessageId: savedScrollMessageId,
                imageInverted: appState.settings.imageInverted,
                onJumpToPage: onJumpToPage,
                onTapImage: { previewImage = $0 },
                onCopyMessage: { text in
                    UIPasteboard.general.string = text
                    appState.showToast("已复制内容", kind: "chat")
                },
                onAddToNotes: addTextToNotes,
                onEditUserMessage: requestEditUserMessage,
                onResendUserMessage: requestResendUserMessage,
                onRegenerateAssistantMessage: requestRegenerateAssistantMessage,
                onOpenTextSelect: { text in
                    textSelectPayload = ChatTextSelectPayload(text: text)
                },
                onVisibleMessageChanged: { msgId in
                    persistThreadScrollPosition(messageId: msgId)
                }
            )

            if let errorMsg = streamState.errorMessage, !errorMsg.isEmpty {
                ChatErrorBannerView(
                    message: errorMsg,
                    onDismiss: { streamState.errorMessage = nil }
                )
            }

            if editingMessageTarget != nil {
                HStack(spacing: 8) {
                    Image(systemName: "pencil.circle.fill")
                        .foregroundStyle(appState.theme.accent)
                        .font(.caption)
                    Text("正在修改历史提问（发送后将替换该轮次）")
                        .font(.caption)
                        .foregroundStyle(appState.theme.primaryText)
                    Spacer()
                    Button("取消") {
                        editingMessageTarget = nil
                        inputText = ""
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(appState.theme.accentBg)
            }

            Divider()

            ChatComposerView(
                inputText: $inputText,
                pendingQuote: $pendingQuote,
                pendingImages: $pendingImages,
                selectedPhotoItems: $selectedPhotoItems,
                currentPage: currentPage,
                isStreaming: streamState.isStreaming,
                canSend: canSend,
                currentModel: appState.settings.chatModel,
                currentReasoning: appState.settings.chatReasoning,
                availableModels: availableModels,
                isLoadingModels: isLoadingModels,
                onSend: sendCurrentMessage,
                onStop: stopStreaming,
                onExplainCurrentPage: explainCurrentPage,
                onInsertPageRef: insertCurrentPageReference,
                onPasteClipboardImage: pasteClipboardImage,
                onSelectModel: { model in
                    appState.updateSettings { $0.chatModel = model }
                    appState.showToast("已切换对话模型：\(ChatFormatting.shortModelName(model))", kind: "models")
                },
                onOpenCustomModel: {
                    customModelInput = appState.settings.chatModel
                    showCustomModelAlert = true
                },
                onRefreshModels: refreshModelList,
                onSelectReasoning: { level in
                    appState.updateSettings { $0.chatReasoning = level }
                },
                onTapPendingImage: { previewImage = $0 }
            )
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            loadPersistedChatPrefs()
            ingestExternalPendingImageIfNeeded()
            reloadThreads(keepSelection: true)
            restoreDraftForCurrentDoc()
        }
        .onDisappear {
            savePartialIfStreaming()
            persistDraftForCurrentDoc()
        }
        .onChange(of: document.sha256) { _, _ in
            savePartialIfStreaming()
            reloadThreads(keepSelection: false)
            restoreDraftForCurrentDoc()
        }
        .onChange(of: scope) { _, _ in
            reloadThreads(keepSelection: true)
        }
        .onChange(of: inputText) { _, _ in
            persistDraftForCurrentDoc()
        }
        .onChange(of: pendingImageBase64) { _, _ in
            ingestExternalPendingImageIfNeeded()
        }
        .onChange(of: selectedPhotoItems) { _, items in
            guard !items.isEmpty else { return }
            importPickedPhotos(items)
        }
        .sheet(isPresented: $showHistorySheet) {
            ChatHistorySheetView(
                threads: threads,
                selectedThreadId: selectedThreadId,
                docTitleBySha: docTitleBySha,
                messageCounts: threadMessageCounts,
                onSelect: { thread in
                    selectThread(thread)
                    showHistorySheet = false
                },
                onRename: { thread in
                    showHistorySheet = false
                    renameInput = thread.title
                    renamingThread = thread
                },
                onDelete: { thread in
                    showHistorySheet = false
                    deletingThread = thread
                }
            )
            .environmentObject(appState)
        }
        .sheet(isPresented: $showChatSettingsSheet) {
            ChatSettingsSheetView(
                includeQuoteOnSelect: $includeQuoteOnSelect,
                onSaveIncludeQuote: { val in
                    appState.workspaceRepo.setSettingRaw(Self.includeQuoteKey, value: val ? "1" : "0")
                }
            )
            .environmentObject(appState)
        }
        .sheet(item: $textSelectPayload) { payload in
            ChatTextSelectSheet(
                text: payload.text,
                onCopy: { str in
                    UIPasteboard.general.string = str
                    appState.showToast("已复制选中文本", kind: "chat")
                },
                onLookupDict: { str in
                    textSelectPayload = nil
                    appState.openDictionary(query: str)
                },
                onExplainFollowUp: { str in
                    textSelectPayload = nil
                    pendingQuote = includeQuoteOnSelect ? str : nil
                    let prompt = appState.settings.chatExplainPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    inputText = prompt.isEmpty ? "请进一步解释这段内容。" : prompt
                },
                onQuoteFollowUp: { str in
                    textSelectPayload = nil
                    pendingQuote = str
                },
                onAddToNotes: { str in
                    textSelectPayload = nil
                    addTextToNotes(str)
                }
            )
            .environmentObject(appState)
        }
        .alert("确认截断后续轮次", isPresented: Binding(
            get: { pendingTruncateAction != nil },
            set: { if !$0 { pendingTruncateAction = nil } }
        )) {
            Button("取消", role: .cancel) { pendingTruncateAction = nil }
            Button("继续并截断", role: .destructive) {
                if let action = pendingTruncateAction {
                    executeTruncateAction(action)
                }
                pendingTruncateAction = nil
            }
        } message: {
            if let action = pendingTruncateAction {
                Text("此操作会删除该轮次之后的 \(action.affectedCount) 条后续消息，确定继续？")
            }
        }
        .alert("自定义模型名称", isPresented: $showCustomModelAlert) {
            TextField("例如：deepseek-reasoner / gpt-4o", text: $customModelInput)
            Button("取消", role: .cancel) {}
            Button("使用") {
                let clean = customModelInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    appState.updateSettings { $0.chatModel = clean }
                    appState.showToast("已切换对话模型：\(ChatFormatting.shortModelName(clean))", kind: "models")
                }
            }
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
                ChatImagePreviewSheet(image: img, inverted: appState.settings.imageInverted) {
                    previewImage = nil
                }
            }
        }
    }

    // MARK: - Thread & Anchor Loading

    private func reloadThreads(keepSelection: Bool) {
        let shaFilter: String? = (scope == .currentDoc) ? document.sha256 : nil
        let fetched = appState.workspaceRepo.listChatThreads(sha256: shaFilter)
        threads = fetched
        threadMessageCounts = queryThreadMessageCounts()

        if keepSelection, let curId = selectedThreadId,
           fetched.contains(where: { $0.id == curId }) {
            messages = appState.workspaceRepo.listChatMessages(threadId: curId)
            threadAnchors = queryAnchors(threadId: curId)
            savedScrollMessageId = loadThreadScrollPosition(threadId: curId)
            return
        }

        if let first = fetched.first {
            selectedThreadId = first.id
            messages = appState.workspaceRepo.listChatMessages(threadId: first.id)
            threadAnchors = queryAnchors(threadId: first.id)
            savedScrollMessageId = loadThreadScrollPosition(threadId: first.id)
        } else {
            selectedThreadId = nil
            messages = []
            threadAnchors = []
            savedScrollMessageId = nil
        }
    }

    private func selectThread(_ thread: ChatThread) {
        if streamState.isStreaming && streamState.streamingThreadId != thread.id {
            savePartialIfStreaming()
        }
        editingMessageTarget = nil
        selectedThreadId = thread.id
        messages = appState.workspaceRepo.listChatMessages(threadId: thread.id)
        threadAnchors = queryAnchors(threadId: thread.id)
        savedScrollMessageId = loadThreadScrollPosition(threadId: thread.id)
        streamState.errorMessage = nil
    }

    private func createNewThread() {
        editingMessageTarget = nil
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
        threadAnchors = []
        savedScrollMessageId = nil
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
        appState.showToast("已删除对话", kind: "chat")
    }

    private func pinCurrentThreadToWhiteboard() {
        guard let thread = selectedThread else {
            appState.showToast("请先新建或选择一个对话", kind: "chat")
            return
        }
        let existing = appState.workspaceRepo.listBoardCards()
        if existing.contains(where: { $0.threadId == thread.id }) {
            appState.showToast("该对话已在白板中", kind: "chat")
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
        appState.showToast("已将「\(thread.title)」加入白板", kind: "chat")
    }

    private func queryThreadMessageCounts() -> [String: Int] {
        var map: [String: Int] = [:]
        if let rows = try? appState.workspaceRepo.db.conn.query(
            "SELECT thread_id, COUNT(*) FROM chat_messages GROUP BY thread_id"
        ) {
            for r in rows {
                map[r.string(0)] = r.int(1)
            }
        }
        return map
    }

    private func queryAnchors(threadId: String) -> [ChatAnchor] {
        guard let rows = try? appState.workspaceRepo.db.conn.query(
            """
            SELECT id, thread_id, message_id, sha256, page_index, rects_json, quote, label, kind, created_at, image_id
            FROM chat_anchors WHERE thread_id = ? ORDER BY seq, created_at
            """,
            params: [.text(threadId)]
        ) else { return [] }
        return rows.map { r in
            ChatAnchor(
                id: r.string(0),
                threadId: r.string(1),
                messageId: r.optionalString(2),
                sha256: r.string(3),
                pageIndex: r.int(4),
                rects: WorkspaceRepo.parseRects(r.string(5)),
                quote: r.string(6),
                label: r.string(7),
                kind: r.string(8, default: "text"),
                createdAt: r.int64(9),
                imageId: r.optionalString(10)
            )
        }
    }

    private func openAnchor(_ anchor: ChatAnchor) {
        if anchor.sha256 == document.sha256 {
            let y = anchor.rects.first?.y
            if let onJumpToPageWithY {
                onJumpToPageWithY(anchor.pageIndex, y)
            } else {
                onJumpToPage(anchor.pageIndex)
            }
        } else if let onOpenDocument {
            onOpenDocument(anchor.sha256, anchor.pageIndex)
        } else {
            appState.openDocumentBySha(anchor.sha256, page: anchor.pageIndex)
        }
    }

    // MARK: - Messaging, Partial Save & Streaming

    private func sendCurrentMessage() {
        guard canSend else { return }
        ingestExternalPendingImageIfNeeded()

        let rawInput = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawQuote = pendingQuote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let imagesToSend = pendingImages.map(ChatImageCodec.stripDataURLPrefix).filter { !$0.isEmpty }

        let fallbackPrompt = appState.settings.chatExplainPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let promptText: String
        if !rawInput.isEmpty {
            promptText = rawInput
        } else {
            promptText = fallbackPrompt.isEmpty ? "请解释这段内容。" : fallbackPrompt
        }

        // 若处于编辑历史提问模式，先截断该消息及后续轮次
        if let editTarget = editingMessageTarget {
            truncateMessages(threadId: editTarget.threadId, fromSeqInclusive: editTarget.seq)
            editingMessageTarget = nil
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

        let priorMessages = appState.workspaceRepo.listChatMessages(threadId: activeThread.id)
        if priorMessages.isEmpty && activeThread.title.hasSuffix("页对话") {
            let refined = makeThreadTitle(prompt: promptText, quote: rawQuote)
            appState.workspaceRepo.renameChatThread(id: activeThread.id, title: refined)
        }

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
        for img in imagesToSend {
            userParts.append(ChatPart(type: "image", text: "", imageBase64: img))
        }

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
        if !imagesToSend.isEmpty {
            appState.workspaceRepo.addChatAnchor(
                threadId: activeThread.id,
                messageId: savedUserMsg.id,
                sha256: document.sha256,
                pageIndex: currentPage,
                rects: [],
                quote: rawQuote.isEmpty ? "第 \(currentPage + 1) 页附图（\(imagesToSend.count) 张）" : String(rawQuote.prefix(240)),
                label: "第 \(currentPage + 1) 页附图",
                kind: "image"
            )
        }
        if rawQuote.isEmpty && imagesToSend.isEmpty && priorMessages.isEmpty {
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

        inputText = ""
        pendingQuote = nil
        pendingImageBase64 = nil
        pendingImages = []
        persistDraftForCurrentDoc()

        reloadThreads(keepSelection: true)
        launchAssistantStream(for: activeThread.id)
    }

    private func launchAssistantStream(for targetThreadId: String) {
        let historySnapshot = appState.workspaceRepo.listChatMessages(threadId: targetThreadId)
        let settingsSnapshot = appState.settings
        let modelUsed = LlmClient.resolveModel(override: settingsSnapshot.chatModel, fallback: "deepseek-chat")

        streamState.start(
            threadId: targetThreadId,
            modelName: modelUsed,
            settings: settingsSnapshot,
            history: historySnapshot,
            onCompleted: { finalText, finalReasoning, elapsedMs in
                persistAssistantReply(
                    threadId: targetThreadId,
                    text: finalText,
                    reasoning: finalReasoning,
                    model: modelUsed,
                    elapsedMs: elapsedMs,
                    emptyError: true
                )
            },
            onCancelled: {
                appState.showToast("已停止生成", kind: "chat")
            },
            onFailed: { message in
                appState.showToast(message, kind: "chat", isError: true)
            }
        )
    }

    /// 停止流式生成并强制保留已生成的半截文本与思考过程（绝不丢弃）。
    private func stopStreaming() {
        guard let partial = streamState.stopReturningPartial() else { return }
        let hasText = !partial.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasReason = !partial.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasText || hasReason {
            persistAssistantReply(
                threadId: partial.threadId,
                text: partial.text,
                reasoning: partial.reasoning,
                model: partial.modelName,
                elapsedMs: partial.elapsedMs,
                emptyError: false
            )
            appState.showToast("已停止生成（已保留已生成内容）", kind: "chat")
        } else {
            appState.showToast("已停止生成", kind: "chat")
        }
    }

    private func savePartialIfStreaming() {
        guard let partial = streamState.stopReturningPartial() else { return }
        let hasText = !partial.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasReason = !partial.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasText || hasReason {
            persistAssistantReply(
                threadId: partial.threadId,
                text: partial.text,
                reasoning: partial.reasoning,
                model: partial.modelName,
                elapsedMs: partial.elapsedMs,
                emptyError: false
            )
        }
    }

    private func persistAssistantReply(
        threadId: String,
        text: String,
        reasoning: String,
        model: String,
        elapsedMs: Int,
        emptyError: Bool
    ) {
        var assistantParts: [ChatPart] = []
        let cleanReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanReasoning.isEmpty {
            let meta = MudJSON.encodeObject([
                "type": "reasoning",
                "text": cleanReasoning,
                "model": model,
                "elapsedMs": elapsedMs,
            ])
            assistantParts.append(ChatPart(type: "reasoning", text: cleanReasoning, rawJson: meta))
        }
        if !cleanText.isEmpty {
            let meta = MudJSON.encodeObject([
                "type": "text",
                "text": cleanText,
                "model": model,
                "elapsedMs": elapsedMs,
            ])
            assistantParts.append(ChatPart(type: "text", text: cleanText, rawJson: meta))
        }
        guard !assistantParts.isEmpty else {
            if emptyError {
                streamState.errorMessage = "模型未返回有效内容"
                appState.showToast("模型未返回有效内容", kind: "chat", isError: true)
            }
            return
        }
        _ = appState.workspaceRepo.appendChatMessage(
            threadId: threadId,
            role: "assistant",
            parts: assistantParts
        )
        reloadThreads(keepSelection: true)
    }

    // MARK: - Message-Level Actions (Edit / Resend / Regenerate / Notes)

    private enum PendingTruncateKind {
        case editUser(ChatMessage)
        case resendUser(ChatMessage)
        case regenerateAssistant(ChatMessage)
    }

    private struct PendingTruncateAction {
        let kind: PendingTruncateKind
        let affectedCount: Int
    }

    private func requestEditUserMessage(_ msg: ChatMessage) {
        guard !streamState.isStreaming else { return }
        let trailingCount = messages.filter { $0.seq > msg.seq }.count
        let isLastUser = messages.last(where: { $0.role == "user" })?.id == msg.id
        if !isLastUser && trailingCount > 0 {
            pendingTruncateAction = PendingTruncateAction(kind: .editUser(msg), affectedCount: trailingCount)
        } else {
            beginEditingUserMessage(msg)
        }
    }

    private func requestResendUserMessage(_ msg: ChatMessage) {
        guard !streamState.isStreaming else { return }
        let trailingCount = messages.filter { $0.seq > msg.seq }.count
        let isLastUser = messages.last(where: { $0.role == "user" })?.id == msg.id
        if !isLastUser && trailingCount > 0 {
            pendingTruncateAction = PendingTruncateAction(kind: .resendUser(msg), affectedCount: trailingCount)
        } else {
            resendUserMessage(msg)
        }
    }

    private func requestRegenerateAssistantMessage(_ msg: ChatMessage) {
        guard !streamState.isStreaming else { return }
        let trailingCount = messages.filter { $0.seq > msg.seq }.count
        if trailingCount > 0 {
            pendingTruncateAction = PendingTruncateAction(kind: .regenerateAssistant(msg), affectedCount: trailingCount)
        } else {
            regenerateAssistantMessage(msg)
        }
    }

    private func executeTruncateAction(_ action: PendingTruncateAction) {
        switch action.kind {
        case .editUser(let msg):
            beginEditingUserMessage(msg)
        case .resendUser(let msg):
            resendUserMessage(msg)
        case .regenerateAssistant(let msg):
            regenerateAssistantMessage(msg)
        }
    }

    private func beginEditingUserMessage(_ msg: ChatMessage) {
        editingMessageTarget = msg
        inputText = msg.parts.filter { $0.type == "text" }.map(\.text).joined(separator: "\n")
        pendingImages = msg.parts.compactMap(\.imageBase64)
    }

    private func resendUserMessage(_ msg: ChatMessage) {
        truncateMessages(threadId: msg.threadId, fromSeqInclusive: msg.seq + 1)
        reloadThreads(keepSelection: true)
        launchAssistantStream(for: msg.threadId)
    }

    private func regenerateAssistantMessage(_ msg: ChatMessage) {
        truncateMessages(threadId: msg.threadId, fromSeqInclusive: msg.seq)
        reloadThreads(keepSelection: true)
        launchAssistantStream(for: msg.threadId)
    }

    private func truncateMessages(threadId: String, fromSeqInclusive: Int) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        _ = try? appState.workspaceRepo.db.conn.transaction {
            try appState.workspaceRepo.db.conn.execute(
                "DELETE FROM chat_messages WHERE thread_id = ? AND seq >= ?",
                params: [.text(threadId), .int(Int64(fromSeqInclusive))]
            )
            try appState.workspaceRepo.db.conn.execute(
                "UPDATE chat_threads SET updated_at = ? WHERE id = ?",
                params: [.int(now), .text(threadId)]
            )
        }
    }

    private func addTextToNotes(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let onAddToNotes {
            onAddToNotes(clean)
            appState.showToast("已添加到笔记", kind: "chat")
            return
        }
        // 无外部回调时直接写入最新笔记或新建「读《文档名》」
        let existing = appState.workspaceRepo.listNotes(sortByCreated: false)
        let threadLink = selectedThread.map { "\n\n[来源对话](mud-chat://\($0.id))" } ?? ""
        let block = "\n\n\(clean)\(threadLink)\n"
        if let latest = existing.first {
            appState.workspaceRepo.updateNote(
                id: latest.id,
                title: latest.title,
                contentMd: latest.contentMd + block
            )
            appState.showToast("已追加到笔记「\(latest.title)」", kind: "chat")
        } else {
            let title = "读《\(document.title)》"
            _ = appState.workspaceRepo.createNote(title: title, contentMd: clean + threadLink)
            appState.showToast("已新建笔记「\(title)」并写入内容", kind: "chat")
        }
    }

    // MARK: - Composer Quick Actions & Images

    private func explainCurrentPage() {
        guard !streamState.isStreaming else { return }
        let pageNum = currentPage + 1
        var pageText = ""
        if let engine = PdfEngine(url: document.fileURL) {
            pageText = engine.extractPagePlainText(at: currentPage).trimmingCharacters(in: .whitespacesAndNewlines)
            if pageText.isEmpty, let img = engine.renderPage(at: currentPage, scale: 1.5),
               let png = img.pngData() {
                pendingImages.append(png.base64EncodedString())
            }
        }
        if !pageText.isEmpty {
            pendingQuote = String(pageText.prefix(2400))
        }
        let prompt = appState.settings.chatExplainPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        inputText = prompt.isEmpty ? "请解释第 \(pageNum) 页的核心内容。" : "\(prompt)（第 \(pageNum) 页）"
        sendCurrentMessage()
    }

    private func insertCurrentPageReference() {
        let ref = "第 \(currentPage + 1) 页"
        if inputText.isEmpty {
            inputText = "请结合\(ref)的内容说明："
        } else {
            inputText += (inputText.hasSuffix(" ") ? "" : " ") + ref + " "
        }
    }

    private func ingestExternalPendingImageIfNeeded() {
        guard let raw = pendingImageBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return }
        let clean = ChatImageCodec.stripDataURLPrefix(raw)
        if !clean.isEmpty && !pendingImages.contains(clean) {
            pendingImages.append(clean)
        }
        pendingImageBase64 = nil
    }

    private func importPickedPhotos(_ items: [PhotosPickerItem]) {
        Task {
            var added: [String] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data),
                   let jpeg = img.jpegData(compressionQuality: 0.85) {
                    added.append(jpeg.base64EncodedString())
                }
            }
            await MainActor.run {
                selectedPhotoItems = []
                pendingImages.append(contentsOf: added)
                if !added.isEmpty {
                    appState.showToast("已添加 \(added.count) 张附图", kind: "chat")
                }
            }
        }
    }

    private func pasteClipboardImage() {
        guard let img = UIPasteboard.general.image,
              let data = img.jpegData(compressionQuality: 0.88) ?? img.pngData() else {
            appState.showToast("剪贴板中没有图片", kind: "chat")
            return
        }
        pendingImages.append(data.base64EncodedString())
        appState.showToast("已粘贴剪贴板图片", kind: "chat")
    }

    private func refreshModelList() {
        guard !isLoadingModels else { return }
        let baseUrl = appState.settings.apiBaseUrl
        let apiKey = appState.settings.apiKey
        isLoadingModels = true
        Task {
            do {
                let models = try await LlmClient.listModels(baseUrl: baseUrl, apiKey: apiKey)
                await MainActor.run {
                    availableModels = models
                    isLoadingModels = false
                    appState.showToast("已获取 \(models.count) 个可用模型", kind: "models")
                }
            } catch {
                await MainActor.run {
                    isLoadingModels = false
                    appState.showToast("获取模型列表失败：\(error.localizedDescription)", kind: "models", isError: true)
                }
            }
        }
    }

    // MARK: - Persistence Helpers

    private func loadPersistedChatPrefs() {
        if let raw = appState.workspaceRepo.getSettingRaw(Self.includeQuoteKey) {
            includeQuoteOnSelect = raw != "0" && raw != "false"
        }
    }

    private func draftStorageKey(for sha: String) -> String {
        "mud.chat.draft.\(sha.prefix(16))"
    }

    private func restoreDraftForCurrentDoc() {
        let raw = appState.workspaceRepo.getSettingRaw(draftStorageKey(for: document.sha256)) ?? ""
        if inputText.isEmpty && !raw.isEmpty {
            inputText = raw
        }
    }

    private func persistDraftForCurrentDoc() {
        let key = draftStorageKey(for: document.sha256)
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            appState.workspaceRepo.deleteSetting(key)
        } else {
            appState.workspaceRepo.setSettingRaw(key, value: inputText)
        }
    }

    private func scrollKey(for threadId: String) -> String {
        "mud.chat.scroll.\(threadId)"
    }

    private func loadThreadScrollPosition(threadId: String) -> String? {
        let val = appState.workspaceRepo.getSettingRaw(scrollKey(for: threadId))
        return (val?.isEmpty == false) ? val : nil
    }

    private func persistThreadScrollPosition(messageId: String) {
        guard let threadId = selectedThreadId else { return }
        appState.workspaceRepo.setSettingRaw(scrollKey(for: threadId), value: messageId)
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

private struct StoppedPartialReply {
    let threadId: String
    let modelName: String
    let text: String
    let reasoning: String
    let elapsedMs: Int
}

@MainActor
private final class ChatStreamController: ObservableObject {
    @Published var isStreaming: Bool = false
    @Published var streamingThreadId: String?
    @Published var activeModelName: String = ""
    @Published var startedAt: Date?
    @Published var streamingText: String = ""
    @Published var streamingReasoning: String = ""
    @Published var errorMessage: String?

    private var activeRunId: UUID?
    private var streamTask: Task<Void, Never>?
    private var consumerTask: Task<Void, Never>?

    func start(
        threadId: String,
        modelName: String,
        settings: AppSettings,
        history: [ChatMessage],
        onCompleted: @escaping @MainActor (String, String, Int) -> Void,
        onCancelled: @escaping @MainActor () -> Void,
        onFailed: @escaping @MainActor (String) -> Void
    ) {
        streamTask?.cancel()
        consumerTask?.cancel()
        let runId = UUID()
        let startDate = Date()
        activeRunId = runId
        errorMessage = nil
        streamingThreadId = threadId
        activeModelName = modelName
        startedAt = startDate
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
                let elapsed = Int(Date().timeIntervalSince(startDate) * 1000)
                if Task.isCancelled {
                    self.resetStreaming()
                    onCancelled()
                    return
                }
                self.resetStreaming()
                onCompleted(result.text, result.reasoning, elapsed)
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

    func stopReturningPartial() -> StoppedPartialReply? {
        guard isStreaming, let tid = streamingThreadId else { return nil }
        let elapsed = startedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? 0
        let snapshot = StoppedPartialReply(
            threadId: tid,
            modelName: activeModelName,
            text: streamingText,
            reasoning: streamingReasoning,
            elapsedMs: elapsed
        )
        activeRunId = nil
        streamTask?.cancel()
        consumerTask?.cancel()
        resetStreaming()
        return snapshot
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
        activeModelName = ""
        startedAt = nil
        streamingText = ""
        streamingReasoning = ""
        streamTask = nil
        consumerTask = nil
    }
}

// MARK: - Formatting & Metadata Helpers

private enum ChatFormatting {
    static func shortModelName(_ model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.components(separatedBy: "/").last ?? trimmed
    }

    static func durationString(ms: Int) -> String {
        guard ms > 0 else { return "" }
        let sec = Double(ms) / 1000.0
        if sec < 60 {
            return String(format: "%.1fs", sec)
        }
        let m = Int(sec) / 60
        let rem = Int(sec) % 60
        return "\(m)m\(rem)s"
    }

    static func extractAssistantMeta(from parts: [ChatPart]) -> (model: String, elapsedMs: Int) {
        for part in parts {
            if let dict = MudJSON.parseDict(part.rawJson) {
                let model = (dict["model"] as? String) ?? ""
                let elapsed = (dict["elapsedMs"] as? NSNumber)?.intValue ?? 0
                if !model.isEmpty || elapsed > 0 {
                    return (model, elapsed)
                }
            }
        }
        return ("", 0)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static func shortDate(ms: Int64) -> String {
        guard ms > 0 else { return "" }
        return dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0))
    }
}

private struct ChatTextSelectPayload: Identifiable {
    let id = UUID()
    let text: String
}

private enum ChatThreadScope: String, CaseIterable {
    case currentDoc = "本文档"
    case allDocs = "全部文档"
}

// MARK: - Top Thread Bar & Anchors Bar

private struct ChatThreadBarView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var scope: ChatThreadScope
    let threadCount: Int
    let selectedThread: ChatThread?
    let onOpenHistory: () -> Void
    let onOpenSettings: () -> Void
    let onNewThread: () -> Void
    let onRenameThread: (ChatThread) -> Void
    let onDeleteThread: (ChatThread) -> Void
    let onPinToWhiteboard: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Picker("", selection: $scope) {
                    ForEach(ChatThreadScope.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(maxWidth: 148)

                Spacer(minLength: 4)

                Button(action: onPinToWhiteboard) {
                    Image(systemName: "rectangle.badge.plus")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(selectedThread == nil)
                .help("加入白板")

                Button(action: onOpenSettings) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("对话设置")

                Button(action: onNewThread) {
                    Image(systemName: "plus")
                        .font(.subheadline)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("新建对话")
            }

            HStack(spacing: 8) {
                Button(action: onOpenHistory) {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption)
                            .foregroundStyle(appState.theme.accent)
                        Text(selectedThread?.title ?? "选择或新建对话")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(appState.theme.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(threadCount)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(appState.theme.secondaryText)
                        Image(systemName: "chevron.down")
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

private struct ChatAnchorsCollapsibleBar: View {
    @EnvironmentObject private var appState: AppState

    let anchors: [ChatAnchor]
    let currentDocSha: String
    let docTitleBySha: [String: String]
    @Binding var isExpanded: Bool
    let onTapAnchor: (ChatAnchor) -> Void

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
                    Image(systemName: "link")
                        .font(.caption2)
                    Text("原文引用锚点 (\(anchors.count))")
                        .font(.caption2.weight(.medium))
                    Spacer()
                }
                .foregroundStyle(appState.theme.secondaryText)
            }
            .buttonStyle(.plain)

            if isExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(anchors) { anchor in
                            let sameDoc = anchor.sha256 == currentDocSha
                            let bookName = docTitleBySha[anchor.sha256] ?? String(anchor.sha256.prefix(8))
                            Button {
                                onTapAnchor(anchor)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: anchor.kind == "image" ? "photo" : "doc.text")
                                        .font(.caption2)
                                        .foregroundStyle(appState.theme.accent)
                                    if !sameDoc {
                                        Text(String(bookName.prefix(8)))
                                            .font(.caption2)
                                            .foregroundStyle(appState.theme.secondaryText)
                                    }
                                    Text("P\(anchor.pageIndex + 1)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(appState.theme.accentText)
                                    let snippet = anchor.quote.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                                    if !snippet.isEmpty {
                                        Text(String(snippet.prefix(14)))
                                            .font(.caption2)
                                            .foregroundStyle(appState.theme.primaryText)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(appState.theme.elevatedBackground, in: Capsule())
                                .overlay(Capsule().stroke(appState.theme.borderColor))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(appState.theme.surfaceBackground)
    }
}

// MARK: - Message List & Bubbles

private struct ChatMessageListView: View {
    @EnvironmentObject private var appState: AppState

    let messages: [ChatMessage]
    let isStreaming: Bool
    let streamingText: String
    let streamingReasoning: String
    let streamingStartedAt: Date?
    let streamingModelName: String
    let autoScrollMode: String
    let modelName: String
    let savedScrollMessageId: String?
    let imageInverted: Bool
    let onJumpToPage: (Int) -> Void
    let onTapImage: (UIImage) -> Void
    let onCopyMessage: (String) -> Void
    let onAddToNotes: (String) -> Void
    let onEditUserMessage: (ChatMessage) -> Void
    let onResendUserMessage: (ChatMessage) -> Void
    let onRegenerateAssistantMessage: (ChatMessage) -> Void
    let onOpenTextSelect: (String) -> Void
    let onVisibleMessageChanged: (String) -> Void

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
                                isStreaming: isStreaming,
                                imageInverted: imageInverted,
                                onJumpToPage: onJumpToPage,
                                onTapImage: onTapImage,
                                onCopy: onCopyMessage,
                                onAddToNotes: onAddToNotes,
                                onEditUser: { onEditUserMessage(msg) },
                                onResendUser: { onResendUserMessage(msg) },
                                onRegenerate: { onRegenerateAssistantMessage(msg) },
                                onOpenTextSelect: onOpenTextSelect
                            )
                            .id(msg.id)
                            .onAppear {
                                onVisibleMessageChanged(msg.id)
                            }
                        }

                        if isStreaming {
                            StreamingAssistantBubbleView(
                                text: streamingText,
                                reasoning: streamingReasoning,
                                startedAt: streamingStartedAt ?? Date(),
                                modelName: streamingModelName,
                                imageInverted: imageInverted,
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
            .onAppear {
                if let saved = savedScrollMessageId,
                   messages.contains(where: { $0.id == saved }) {
                    DispatchQueue.main.async {
                        proxy.scrollTo(saved, anchor: .center)
                    }
                }
            }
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
            Text("选中 PDF 文字或截取公式区域后，可直接附带到下方输入框提问；也可一键「解释当前页」。")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
                .multilineTextAlignment(.center)
            if !modelName.isEmpty {
                Text("当前模型：\(ChatFormatting.shortModelName(modelName))")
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
    let isStreaming: Bool
    let imageInverted: Bool
    let onJumpToPage: (Int) -> Void
    let onTapImage: (UIImage) -> Void
    let onCopy: (String) -> Void
    let onAddToNotes: (String) -> Void
    let onEditUser: () -> Void
    let onResendUser: () -> Void
    let onRegenerate: () -> Void
    let onOpenTextSelect: (String) -> Void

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

    private var assistantMeta: (model: String, elapsedMs: Int) {
        ChatFormatting.extractAssistantMeta(from: message.parts)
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
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 8) {
                if !images.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(images.enumerated()), id: \.offset) { _, img in
                                Group {
                                    if imageInverted {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .colorInvert()
                                    } else {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                    }
                                }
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

                // 用户消息操作栏
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    msgActionBtn("复制", icon: "doc.on.doc") { onCopy(textContent) }
                    msgActionBtn("入笔记", icon: "note.text.badge.plus") { onAddToNotes(textContent) }
                    msgActionBtn("修改", icon: "pencil") { onEditUser() }
                        .disabled(isStreaming)
                    msgActionBtn("重发", icon: "arrow.clockwise") { onResendUser() }
                        .disabled(isStreaming)
                }
            }
            .padding(10)
            .background(appState.theme.accentBg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.accent.opacity(0.28)))
        }
    }

    private var assistantBubble: some View {
        let meta = assistantMeta
        let shortModel = ChatFormatting.shortModelName(meta.model)
        let dur = ChatFormatting.durationString(ms: meta.elapsedMs)
        return VStack(alignment: .leading, spacing: 8) {
            if !shortModel.isEmpty || !dur.isEmpty {
                HStack(spacing: 6) {
                    if !shortModel.isEmpty {
                        Text(shortModel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appState.theme.accentText)
                    }
                    if !shortModel.isEmpty && !dur.isEmpty {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    if !dur.isEmpty {
                        Text(dur)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    Spacer()
                }
            }

            if !reasoningContent.isEmpty {
                ChatReasoningBlock(
                    text: reasoningContent,
                    isLive: false,
                    elapsedSeconds: nil,
                    imageInverted: imageInverted,
                    onJumpToPage: onJumpToPage
                )
            }

            if !textContent.isEmpty {
                MarkdownView(
                    text: textContent,
                    fontSize: 14,
                    onPageTap: onJumpToPage,
                    imageInverted: imageInverted
                )
            }

            // 助手消息操作栏
            HStack(spacing: 10) {
                msgActionBtn("复制", icon: "doc.on.doc") { onCopy(textContent) }
                msgActionBtn("入笔记", icon: "note.text.badge.plus") { onAddToNotes(textContent) }
                msgActionBtn("选字", icon: "text.cursor") { onOpenTextSelect(textContent) }
                msgActionBtn("重生成", icon: "arrow.triangle.2.circlepath") { onRegenerate() }
                    .disabled(isStreaming)
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.borderColor))
    }

    private func msgActionBtn(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption2)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(appState.theme.secondaryText)
    }
}

private struct StreamingAssistantBubbleView: View {
    @EnvironmentObject private var appState: AppState

    let text: String
    let reasoning: String
    let startedAt: Date
    let modelName: String
    let imageInverted: Bool
    let onJumpToPage: (Int) -> Void

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 0.25)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(startedAt))
            let secText = String(format: "%.1fs", elapsed)
            let isThinkingPhase = text.isEmpty
            let charCount = isThinkingPhase ? reasoning.count : text.count

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    if !modelName.isEmpty {
                        Text(ChatFormatting.shortModelName(modelName))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(appState.theme.accentText)
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    Text(isThinkingPhase ? "思考中 \(secText)（\(charCount) 字）" : "回复中 \(secText)（\(charCount) 字）")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText)
                    Spacer()
                }

                if !reasoning.isEmpty {
                    ChatReasoningBlock(
                        text: reasoning,
                        isLive: true,
                        elapsedSeconds: elapsed,
                        imageInverted: imageInverted,
                        onJumpToPage: onJumpToPage
                    )
                }

                if !text.isEmpty {
                    MarkdownView(
                        text: text,
                        fontSize: 14,
                        onPageTap: onJumpToPage,
                        imageInverted: imageInverted
                    )
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.accent.opacity(0.45)))
        }
    }
}

private struct ChatReasoningBlock: View {
    @EnvironmentObject private var appState: AppState

    let text: String
    let isLive: Bool
    let elapsedSeconds: Double?
    let imageInverted: Bool
    let onJumpToPage: (Int) -> Void
    @State private var isExpanded: Bool

    init(
        text: String,
        isLive: Bool,
        elapsedSeconds: Double?,
        imageInverted: Bool,
        onJumpToPage: @escaping (Int) -> Void
    ) {
        self.text = text
        self.isLive = isLive
        self.elapsedSeconds = elapsedSeconds
        self.imageInverted = imageInverted
        self.onJumpToPage = onJumpToPage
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
                    if isLive, let sec = elapsedSeconds {
                        Text(String(format: "思考中 %.0fs（%d 字）", sec, text.count))
                            .font(.caption.weight(.medium).monospacedDigit())
                    } else {
                        Text("思考过程（\(text.count) 字）")
                            .font(.caption.weight(.medium))
                    }
                    Spacer()
                }
                .foregroundStyle(appState.theme.secondaryText)
            }
            .buttonStyle(.plain)

            if isExpanded {
                MarkdownView(
                    text: text,
                    fontSize: 12.5,
                    onPageTap: onJumpToPage,
                    imageInverted: imageInverted
                )
                .opacity(0.88)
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

// MARK: - Composer

private struct ChatComposerView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var inputText: String
    @Binding var pendingQuote: String?
    @Binding var pendingImages: [String]
    @Binding var selectedPhotoItems: [PhotosPickerItem]

    let currentPage: Int
    let isStreaming: Bool
    let canSend: Bool
    let currentModel: String
    let currentReasoning: String
    let availableModels: [String]
    let isLoadingModels: Bool
    let onSend: () -> Void
    let onStop: () -> Void
    let onExplainCurrentPage: () -> Void
    let onInsertPageRef: () -> Void
    let onPasteClipboardImage: () -> Void
    let onSelectModel: (String) -> Void
    let onOpenCustomModel: () -> Void
    let onRefreshModels: () -> Void
    let onSelectReasoning: (String) -> Void
    let onTapPendingImage: (UIImage) -> Void

    private static let reasoningOptions: [(id: String, label: String)] = [
        ("off", "关"),
        ("low", "低"),
        ("high", "高"),
        ("xhigh", "最高"),
    ]

    private var cleanPendingQuote: String {
        pendingQuote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var reasoningLabel: String {
        Self.reasoningOptions.first(where: { $0.id == currentReasoning })?.label
            ?? (currentReasoning == "medium" ? "中" : "关")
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
                            .foregroundStyle(appState.theme.accentText)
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

            if !pendingImages.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(pendingImages.enumerated()), id: \.offset) { idx, b64 in
                            ZStack(alignment: .topTrailing) {
                                if let img = ChatImageCodec.decodeUIImage(b64) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 64, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
                                        .onTapGesture { onTapPendingImage(img) }
                                } else {
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(appState.theme.elevatedBackground)
                                        .frame(width: 64, height: 48)
                                        .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                                }
                                Button {
                                    pendingImages.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.white, Color.black.opacity(0.65))
                                }
                                .buttonStyle(.plain)
                                .offset(x: 4, y: -4)
                            }
                            .padding(.top, 4)
                            .padding(.trailing, 4)
                        }
                    }
                }
            }

            // 快捷动作条：解释当前页、+ 引用页、选图、贴图
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button(action: onExplainCurrentPage) {
                        Label("解释当前页", systemImage: "doc.text.magnifyingglass")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isStreaming)

                    Button(action: onInsertPageRef) {
                        Label("+ 引用页 (P\(currentPage + 1))", systemImage: "bookmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    PhotosPicker(selection: $selectedPhotoItems, maxSelectionCount: 6, matching: .images) {
                        Label("附图", systemImage: "photo.on.rectangle.angled")
                            .font(.caption2)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(appState.theme.primaryText)

                    Button(action: onPasteClipboardImage) {
                        Label("贴图", systemImage: "doc.on.clipboard")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            // 输入框与发送/停止按钮
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    (cleanPendingQuote.isEmpty && pendingImages.isEmpty) ? "输入问题..." : "补充问题（留空直接解释）...",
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
                    .help("停止生成（保留已生成内容）")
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

            // 底部模型与 4 档思考强度快捷切换条
            HStack(spacing: 8) {
                Menu {
                    let presets = Array(Set(["deepseek-chat", "deepseek-reasoner", currentModel] + availableModels))
                        .filter { !$0.isEmpty }
                        .sorted()
                    ForEach(presets, id: \.self) { m in
                        Button {
                            onSelectModel(m)
                        } label: {
                            HStack {
                                Text(m)
                                if m == currentModel {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("自定义模型名…", action: onOpenCustomModel)
                    Button(isLoadingModels ? "正在刷新模型列表…" : "刷新接口模型列表", action: onRefreshModels)
                        .disabled(isLoadingModels)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu")
                            .font(.caption2)
                        Text(ChatFormatting.shortModelName(currentModel))
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(appState.theme.elevatedBackground, in: Capsule())
                    .overlay(Capsule().stroke(appState.theme.borderColor))
                    .foregroundStyle(appState.theme.primaryText)
                }
                .buttonStyle(.plain)

                Menu {
                    ForEach(Self.reasoningOptions, id: \.id) { opt in
                        Button {
                            onSelectReasoning(opt.id)
                        } label: {
                            HStack {
                                Text("思考强度：\(opt.label)")
                                if currentReasoning == opt.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "brain.head.profile")
                            .font(.caption2)
                        Text("思考：\(reasoningLabel)")
                            .font(.caption2.weight(.medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        currentReasoning == "off" ? appState.theme.elevatedBackground : appState.theme.accentBg,
                        in: Capsule()
                    )
                    .overlay(Capsule().stroke(appState.theme.borderColor))
                    .foregroundStyle(currentReasoning == "off" ? appState.theme.secondaryText : appState.theme.accentText)
                }
                .buttonStyle(.plain)

                Spacer()
            }
        }
        .padding(10)
        .background(appState.theme.surfaceBackground)
    }
}

// MARK: - History, Settings, Text-Select & Image Lightbox Sheets

private struct ChatHistorySheetView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let threads: [ChatThread]
    let selectedThreadId: String?
    let docTitleBySha: [String: String]
    let messageCounts: [String: Int]
    let onSelect: (ChatThread) -> Void
    let onRename: (ChatThread) -> Void
    let onDelete: (ChatThread) -> Void

    @State private var query: String = ""
    @State private var sortByCreated: Bool = false

    private var filtered: [ChatThread] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = threads.filter { t in
            guard !q.isEmpty else { return true }
            let book = (docTitleBySha[t.sha256] ?? "").lowercased()
            return t.title.lowercased().contains(q)
                || t.anchorQuote.lowercased().contains(q)
                || book.contains(q)
        }
        return matched.sorted { a, b in
            sortByCreated ? (a.createdAt > b.createdAt) : (a.updatedAt > b.updatedAt)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text(threads.isEmpty ? "暂无历史对话" : "没有匹配的对话")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filtered) { thread in
                        let book = docTitleBySha[thread.sha256] ?? "SHA:\(thread.sha256.prefix(8))"
                        let count = messageCounts[thread.id] ?? 0
                        let rounds = max(count / 2, count > 0 ? 1 : 0)
                        Button {
                            onSelect(thread)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(thread.title.isEmpty ? "未命名对话" : thread.title)
                                            .font(.subheadline.weight(thread.id == selectedThreadId ? .semibold : .medium))
                                            .foregroundStyle(appState.theme.primaryText)
                                            .lineLimit(1)
                                        if thread.id == selectedThreadId {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(appState.theme.accent)
                                        }
                                    }
                                    HStack(spacing: 8) {
                                        Text(book)
                                            .lineLimit(1)
                                        Text("· \(rounds) 轮")
                                        Spacer()
                                        Text(ChatFormatting.shortDate(ms: sortByCreated ? thread.createdAt : thread.updatedAt))
                                            .monospacedDigit()
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(appState.theme.secondaryText)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                onDelete(thread)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                onRename(thread)
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜索标题、书名或摘录")
            .navigationTitle("历史对话 (\(threads.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            sortByCreated = false
                        } label: {
                            HStack {
                                Text("按修改时间")
                                if !sortByCreated { Image(systemName: "checkmark") }
                            }
                        }
                        Button {
                            sortByCreated = true
                        } label: {
                            HStack {
                                Text("按创建时间")
                                if sortByCreated { Image(systemName: "checkmark") }
                            }
                        }
                    } label: {
                        Label(sortByCreated ? "创建时间" : "修改时间", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ChatSettingsSheetView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @Binding var includeQuoteOnSelect: Bool
    let onSaveIncludeQuote: (Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("滚动与引用") {
                    Picker("流式自动滚动", selection: Binding(
                        get: { appState.settings.chatAutoScroll },
                        set: { val in appState.updateSettings { $0.chatAutoScroll = val } }
                    )) {
                        Text("关闭").tag("off")
                        Text("仅新消息").tag("top")
                        Text("实时跟随").tag("follow")
                    }

                    Toggle("显示原文引用锚点条", isOn: Binding(
                        get: { appState.settings.chatRefsVisible },
                        set: { val in appState.updateSettings { $0.chatRefsVisible = val } }
                    ))

                    Toggle("选字追问时附带原文引用", isOn: $includeQuoteOnSelect)
                        .onChange(of: includeQuoteOnSelect) { _, newValue in
                            onSaveIncludeQuote(newValue)
                        }
                }

                Section("默认解释提示词") {
                    TextField("留空使用默认「解释」", text: Binding(
                        get: { appState.settings.chatExplainPrompt },
                        set: { val in appState.updateSettings { $0.chatExplainPrompt = val } }
                    ), axis: .vertical)
                    .lineLimit(2...5)
                }
            }
            .navigationTitle("对话设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ChatTextSelectSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let text: String
    let onCopy: (String) -> Void
    let onLookupDict: (String) -> Void
    let onExplainFollowUp: (String) -> Void
    let onQuoteFollowUp: (String) -> Void
    let onAddToNotes: (String) -> Void

    @State private var editableSelection: String

    init(
        text: String,
        onCopy: @escaping (String) -> Void,
        onLookupDict: @escaping (String) -> Void,
        onExplainFollowUp: @escaping (String) -> Void,
        onQuoteFollowUp: @escaping (String) -> Void,
        onAddToNotes: @escaping (String) -> Void
    ) {
        self.text = text
        self.onCopy = onCopy
        self.onLookupDict = onLookupDict
        self.onExplainFollowUp = onExplainFollowUp
        self.onQuoteFollowUp = onQuoteFollowUp
        self.onAddToNotes = onAddToNotes
        self._editableSelection = State(initialValue: text)
    }

    private var targetText: String {
        let trimmed = editableSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text : trimmed
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("可自由编辑或截取下方文本后执行快捷操作：")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                TextEditor(text: $editableSelection)
                    .font(.system(size: 14))
                    .padding(8)
                    .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))

                HStack(spacing: 8) {
                    Button {
                        onCopy(targetText)
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onLookupDict(String(targetText.prefix(64)))
                    } label: {
                        Label("查词", systemImage: "character.book.closed")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onExplainFollowUp(targetText)
                    } label: {
                        Label("解释", systemImage: "questionmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onQuoteFollowUp(targetText)
                    } label: {
                        Label("引用追问", systemImage: "quote.bubble")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        onAddToNotes(targetText)
                    } label: {
                        Label("入笔记", systemImage: "note.text.badge.plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(14)
            .navigationTitle("选字与快捷操作")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ChatImagePreviewSheet: View {
    let image: UIImage
    let inverted: Bool
    let onClose: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Group {
                        if inverted {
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
                    .frame(
                        width: max(geo.size.width, geo.size.width * scale),
                        height: max(geo.size.height, geo.size.height * scale)
                    )
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1.0), 5.0)
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            scale = scale > 1.2 ? 1.0 : 2.5
                            lastScale = scale
                        }
                    }
                }
            }
            .background(Color.black.opacity(0.92))
            .navigationTitle("图片预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("重置") {
                        withAnimation {
                            scale = 1.0
                            lastScale = 1.0
                        }
                    }
                }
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
