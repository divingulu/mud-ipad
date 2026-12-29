import PhotosUI
import SwiftUI
import UIKit

public struct NotesPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let currentPage: Int
    @Binding public var pendingQuote: String?
    public let onJumpToPage: (Int) -> Void
    public let onJumpToPageWithY: ((Int, Double?) -> Void)?
    public let onOpenDocument: ((String, Int, Double?) -> Void)?
    public let onOpenChatThread: ((String) -> Void)?

    @State private var notes: [NoteItem] = []
    @State private var selectedNoteId: String?
    @State private var loadedUpdatedAt: Int64 = 0
    @State private var searchQuery: String = ""
    @State private var sortByCreated: Bool = false
    @State private var showNoteList: Bool = true
    @State private var isPreviewMode: Bool = false
    @State private var hasLoadedUIState: Bool = false

    @State private var draftTitle: String = ""
    @State private var draftContent: String = ""
    @State private var isHydratingDraft: Bool = false
    @State private var hasUnsavedChanges: Bool = false
    @State private var saveDebounceTask: Task<Void, Never>?

    @State private var noteLinks: [NoteLink] = []
    @State private var docBacklinkNotes: [NoteItem] = []
    @State private var isGeneratingTitle: Bool = false
    @State private var titleGenTask: Task<Void, Never>?
    @State private var titleGenRunId: UUID?
    @State private var deletingNote: NoteItem?

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showSlashMenu: Bool = false
    @State private var slashFilterQuery: String = ""
    @State private var lightboxImage: NoteLightboxPayload?

    private static let uiStateKey = "mud.notes.ui"

    public init(
        document: LibraryDoc,
        currentPage: Int,
        pendingQuote: Binding<String?>,
        onJumpToPage: @escaping (Int) -> Void,
        onJumpToPageWithY: ((Int, Double?) -> Void)? = nil,
        onOpenDocument: ((String, Int, Double?) -> Void)? = nil,
        onOpenChatThread: ((String) -> Void)? = nil
    ) {
        self.document = document
        self.currentPage = currentPage
        self._pendingQuote = pendingQuote
        self.onJumpToPage = onJumpToPage
        self.onJumpToPageWithY = onJumpToPageWithY
        self.onOpenDocument = onOpenDocument
        self.onOpenChatThread = onOpenChatThread
    }

    private var isReadonly: Bool {
        appState.settings.notesReadonly
    }

    private var filteredNotes: [NoteItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return notes }
        return notes.filter { item in
            item.title.lowercased().contains(q) || item.contentMd.lowercased().contains(q)
        }
    }

    private var selectedNote: NoteItem? {
        guard let id = selectedNoteId else { return nil }
        return notes.first(where: { $0.id == id })
    }

    private var docTitleMap: [String: String] {
        Dictionary(uniqueKeysWithValues: appState.documents.map { ($0.sha256, $0.title) })
    }

    private var chatLinkIds: [String] {
        NoteTextHelper.extractChatThreadLinks(draftContent)
    }

    public var body: some View {
        VStack(spacing: 0) {
            NotesPanelHeaderBar(
                noteCount: notes.count,
                showNoteList: $showNoteList,
                isPreviewMode: $isPreviewMode,
                isReadonly: isReadonly,
                refsVisible: Binding(
                    get: { appState.settings.notesRefsVisible },
                    set: { val in appState.updateSettings { $0.notesRefsVisible = val } }
                ),
                hasSelectedNote: selectedNote != nil,
                onCreateNote: createNewNote,
                onToggleReadonly: toggleReadonly
            )
            Divider()

            if showNoteList {
                NotesListSectionView(
                    notes: filteredNotes,
                    totalCount: notes.count,
                    selectedNoteId: selectedNoteId,
                    searchQuery: $searchQuery,
                    sortByCreated: $sortByCreated,
                    onSelect: selectNote,
                    onRequestDelete: { deletingNote = $0 }
                )
                Divider()
            }

            if let current = selectedNote {
                NoteEditorSectionView(
                    title: $draftTitle,
                    content: $draftContent,
                    selectedPhotoItem: $selectedPhotoItem,
                    showSlashMenu: $showSlashMenu,
                    slashFilterQuery: $slashFilterQuery,
                    isPreviewMode: isPreviewMode,
                    isReadonly: isReadonly,
                    hasUnsavedChanges: hasUnsavedChanges,
                    isGeneratingTitle: isGeneratingTitle,
                    currentPage: currentPage,
                    imageInverted: appState.settings.imageInverted,
                    imageLoader: loadNoteImage,
                    onGenerateTitle: generateTitleForCurrentNote,
                    onInsertCurrentPageQuote: insertCurrentPageQuote,
                    onInsertCurrentPageLink: insertCurrentPageLink,
                    onPasteClipboardImage: pasteClipboardImage,
                    onApplyFormatSnippet: applyFormatSnippet,
                    onApplySlashCommand: applySlashCommand,
                    onToggleTask: toggleTaskInCurrentNote,
                    onTapImage: { img, caption in
                        lightboxImage = NoteLightboxPayload(image: img, caption: caption)
                    },
                    onOpenChatThread: { threadId in
                        if let onOpenChatThread {
                            onOpenChatThread(threadId)
                        } else {
                            appState.showToast("对话链接：\(threadId.prefix(8))")
                        }
                    },
                    onOpenNoteLink: { targetNoteId in
                        if let matched = notes.first(where: { $0.id == targetNoteId }) {
                            selectNote(matched)
                        }
                    },
                    onDeleteCurrent: { deletingNote = current },
                    onJumpToPage: { page in jumpToPage(page, y: nil) }
                )

                if appState.settings.notesRefsVisible && (!noteLinks.isEmpty || !chatLinkIds.isEmpty || !docBacklinkNotes.isEmpty) {
                    Divider()
                    NoteReferencesFooterBar(
                        currentDocSha: document.sha256,
                        docTitleMap: docTitleMap,
                        links: noteLinks,
                        chatLinkIds: chatLinkIds,
                        backlinkNotes: docBacklinkNotes,
                        onOpenLink: openNoteLink,
                        onOpenChatThread: { threadId in
                            if let onOpenChatThread {
                                onOpenChatThread(threadId)
                            } else {
                                appState.showToast("对话引用：\(threadId.prefix(8))")
                            }
                        },
                        onSelectBacklinkNote: selectNote
                    )
                }
            } else {
                NotesEmptyEditorView(
                    documentTitle: document.title,
                    onCreateNote: createNewNote
                )
            }
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            if !hasLoadedUIState {
                loadPersistedUIState()
                hasLoadedUIState = true
            }
            reloadNotes(keepSelection: true)
            consumePendingQuoteIfNeeded()
        }
        .onDisappear {
            flushPendingSave()
            titleGenRunId = nil
            titleGenTask?.cancel()
            titleGenTask = nil
            isGeneratingTitle = false
        }
        .onChange(of: document.sha256) { _, _ in
            reloadNotes(keepSelection: true)
        }
        .onChange(of: sortByCreated) { _, _ in
            persistUIStateIfReady()
            reloadNotes(keepSelection: true)
        }
        .onChange(of: searchQuery) { _, _ in
            persistUIStateIfReady()
        }
        .onChange(of: selectedNoteId) { _, _ in
            persistUIStateIfReady()
        }
        .onChange(of: pendingQuote) { _, _ in
            consumePendingQuoteIfNeeded()
        }
        .onChange(of: draftTitle) { _, _ in
            scheduleDebouncedSaveIfNeeded()
        }
        .onChange(of: draftContent) { _, newValue in
            detectSlashTrigger(newValue)
            scheduleDebouncedSaveIfNeeded()
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            importPickedPhoto(newItem)
        }
        .alert("确认删除笔记", isPresented: Binding(
            get: { deletingNote != nil },
            set: { if !$0 { deletingNote = nil } }
        )) {
            Button("取消", role: .cancel) { deletingNote = nil }
            Button("删除", role: .destructive) {
                if let target = deletingNote {
                    performSoftDelete(target)
                }
                deletingNote = nil
            }
        } message: {
            Text("确定删除笔记「\(deletingNote?.title ?? "")」？此操作会将其移出笔记列表。")
        }
        .sheet(item: $lightboxImage) { payload in
            NoteImageLightboxSheet(
                image: payload.image,
                caption: payload.caption,
                inverted: appState.settings.imageInverted
            ) {
                lightboxImage = nil
            }
        }
    }

    // MARK: - Actions & Persistence

    private func reloadNotes(keepSelection: Bool) {
        let fetched = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        notes = fetched

        if keepSelection, let curId = selectedNoteId,
           let matched = fetched.first(where: { $0.id == curId }) {
            if !hasUnsavedChanges {
                hydrateDraftWithCrashRecovery(from: matched)
            }
            refreshReferenceBars(for: matched.id)
            return
        }

        if let first = fetched.first {
            selectNote(first)
        } else {
            selectedNoteId = nil
            loadedUpdatedAt = 0
            isHydratingDraft = true
            draftTitle = ""
            draftContent = ""
            isHydratingDraft = false
            hasUnsavedChanges = false
            noteLinks = []
            docBacklinkNotes = queryBacklinkNotes(excluding: nil)
        }
    }

    private func selectNote(_ item: NoteItem) {
        if selectedNoteId == item.id {
            refreshReferenceBars(for: item.id)
            return
        }
        flushPendingSave()
        titleGenRunId = nil
        titleGenTask?.cancel()
        titleGenTask = nil
        isGeneratingTitle = false
        showSlashMenu = false

        selectedNoteId = item.id
        hydrateDraftWithCrashRecovery(from: item)
        refreshReferenceBars(for: item.id)
    }

    private func refreshReferenceBars(for noteId: String) {
        noteLinks = appState.workspaceRepo.listNoteLinks(noteId: noteId)
        docBacklinkNotes = queryBacklinkNotes(excluding: noteId)
    }

    private func queryBacklinkNotes(excluding currentNoteId: String?) -> [NoteItem] {
        guard let rows = try? appState.workspaceRepo.db.conn.query(
            """
            SELECT DISTINCT n.id, n.title, n.content_md, n.created_at, n.updated_at
            FROM note_links l
            JOIN notes n ON n.id = l.note_id
            WHERE l.sha256 = ? AND n.deleted = 0
            ORDER BY n.updated_at DESC
            """,
            params: [.text(document.sha256)]
        ) else { return [] }
        return rows.compactMap { r in
            let id = r.string(0)
            if let currentNoteId, id == currentNoteId { return nil }
            return NoteItem(
                id: id,
                title: r.string(1),
                contentMd: r.string(2),
                createdAt: r.int64(3),
                updatedAt: r.int64(4),
                deleted: false
            )
        }
    }

    private func hydrateDraftWithCrashRecovery(from item: NoteItem) {
        loadedUpdatedAt = item.updatedAt
        if let recovered = NoteDraftStore.loadIfNewer(noteId: item.id, dbUpdatedAt: item.updatedAt) {
            isHydratingDraft = true
            draftTitle = recovered.title.isEmpty ? item.title : recovered.title
            draftContent = recovered.content
            hasUnsavedChanges = true
            isHydratingDraft = false
            appState.showToast("已恢复未保存草稿", kind: "general")
            scheduleDebouncedSaveIfNeeded()
        } else {
            isHydratingDraft = true
            draftTitle = item.title
            draftContent = item.contentMd
            hasUnsavedChanges = false
            isHydratingDraft = false
        }
    }

    private func createNewNote() {
        flushPendingSave()
        let title = "读《\(document.title)》"
        let created = appState.workspaceRepo.createNote(title: title, contentMd: "")
        notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        selectedNoteId = created.id
        loadedUpdatedAt = created.updatedAt
        isHydratingDraft = true
        draftTitle = created.title
        draftContent = created.contentMd
        hasUnsavedChanges = false
        isHydratingDraft = false
        refreshReferenceBars(for: created.id)
        isPreviewMode = false
        if isReadonly {
            appState.updateSettings { $0.notesReadonly = false }
        }
        appState.showToast("已新建笔记「\(title)」")
    }

    private func toggleReadonly() {
        flushPendingSave()
        let next = !isReadonly
        appState.updateSettings { $0.notesReadonly = next }
        appState.showToast(next ? "笔记已锁定为只读" : "笔记已解除只读锁定")
    }

    private func performSoftDelete(_ target: NoteItem) {
        if selectedNoteId == target.id {
            saveDebounceTask?.cancel()
            saveDebounceTask = nil
            hasUnsavedChanges = false
            titleGenRunId = nil
            titleGenTask?.cancel()
            titleGenTask = nil
            isGeneratingTitle = false
        }
        NoteDraftStore.remove(noteId: target.id)
        appState.workspaceRepo.softDeleteNote(id: target.id)
        let refreshed = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        notes = refreshed
        if selectedNoteId == target.id {
            if let next = refreshed.first {
                selectedNoteId = next.id
                hydrateDraftWithCrashRecovery(from: next)
                refreshReferenceBars(for: next.id)
            } else {
                selectedNoteId = nil
                loadedUpdatedAt = 0
                isHydratingDraft = true
                draftTitle = ""
                draftContent = ""
                isHydratingDraft = false
                noteLinks = []
                docBacklinkNotes = queryBacklinkNotes(excluding: nil)
            }
        }
        appState.showToast("已删除笔记「\(target.title)」")
    }

    private func scheduleDebouncedSaveIfNeeded() {
        guard !isHydratingDraft, !isReadonly, let noteId = selectedNoteId else { return }
        hasUnsavedChanges = true
        let titleSnapshot = draftTitle
        let contentSnapshot = draftContent
        // 编辑时同步写入本地防崩溃草稿文件
        NoteDraftStore.write(
            noteId: noteId,
            title: titleSnapshot,
            content: contentSnapshot,
            baseUpdatedAt: loadedUpdatedAt
        )
        saveDebounceTask?.cancel()
        saveDebounceTask = Task {
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                persistNote(id: noteId, title: titleSnapshot, content: contentSnapshot)
            }
        }
    }

    private func flushPendingSave() {
        saveDebounceTask?.cancel()
        saveDebounceTask = nil
        guard hasUnsavedChanges, !isReadonly, let noteId = selectedNoteId else { return }
        persistNote(id: noteId, title: draftTitle, content: draftContent)
    }

    private func persistNote(id: String, title: String, content: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? "未命名笔记" : cleanTitle

        // 并发冲突检测：校验数据库当前 updated_at
        let dbUpdatedAt = (try? appState.workspaceRepo.db.conn.query(
            "SELECT updated_at FROM notes WHERE id = ?",
            params: [.text(id)]
        ).first?.int64(0)) ?? loadedUpdatedAt

        if loadedUpdatedAt > 0 && dbUpdatedAt > loadedUpdatedAt {
            let conflictTitle = "\(finalTitle)（冲突副本）"
            let conflictNote = appState.workspaceRepo.createNote(title: conflictTitle, contentMd: content)
            NoteDraftStore.remove(noteId: id)
            notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
            selectedNoteId = conflictNote.id
            loadedUpdatedAt = conflictNote.updatedAt
            isHydratingDraft = true
            draftTitle = conflictNote.title
            draftContent = conflictNote.contentMd
            hasUnsavedChanges = false
            isHydratingDraft = false
            refreshReferenceBars(for: conflictNote.id)
            appState.showToast("检测到笔记被外部修改，已另存为「\(conflictTitle)」", kind: "general")
            return
        }

        appState.workspaceRepo.updateNote(id: id, title: finalTitle, contentMd: content)
        NoteDraftStore.remove(noteId: id)

        let updatedRowTs = (try? appState.workspaceRepo.db.conn.query(
            "SELECT updated_at FROM notes WHERE id = ?",
            params: [.text(id)]
        ).first?.int64(0)) ?? Int64(Date().timeIntervalSince1970 * 1000)

        if selectedNoteId == id {
            loadedUpdatedAt = updatedRowTs
            if draftTitle == title && draftContent == content {
                hasUnsavedChanges = false
            }
        }
        notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
    }

    private func toggleTaskInCurrentNote(taskIndex: Int, checked: Bool) {
        guard !isReadonly, let noteId = selectedNoteId else {
            if isReadonly {
                appState.showToast("当前处于只读模式，请先解除只读锁定")
            }
            return
        }
        guard let updated = NoteTextHelper.toggleTask(in: draftContent, taskIndex: taskIndex, checked: checked) else {
            return
        }
        isHydratingDraft = true
        draftContent = updated
        isHydratingDraft = false
        persistNote(id: noteId, title: draftTitle, content: updated)
    }

    // MARK: - Images

    private func loadNoteImage(_ key: String) -> UIImage? {
        if let cached = NoteImageMemoryCache.shared.image(forKey: key) {
            return cached
        }
        let cleanId = key.hasPrefix("mud-note-img://")
            ? String(key.dropFirst("mud-note-img://".count)).components(separatedBy: CharacterSet(charactersIn: "?#")).first ?? key
            : key
        guard let asset = appState.workspaceRepo.loadNoteImage(id: cleanId),
              let img = UIImage(data: asset.data) else {
            return nil
        }
        NoteImageMemoryCache.shared.store(img, forKey: key)
        NoteImageMemoryCache.shared.store(img, forKey: cleanId)
        return img
    }

    private func importPickedPhoto(_ item: PhotosPickerItem) {
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            await MainActor.run {
                selectedPhotoItem = nil
                guard let data, let image = UIImage(data: data) else {
                    appState.showToast("读取相册图片失败", kind: "general", isError: true)
                    return
                }
                insertUIImageIntoNote(image)
            }
        }
    }

    private func pasteClipboardImage() {
        guard !isReadonly else {
            appState.showToast("当前处于只读模式，请先解除只读锁定")
            return
        }
        guard let image = UIPasteboard.general.image else {
            appState.showToast("剪贴板中没有图片")
            return
        }
        insertUIImageIntoNote(image)
    }

    private func insertUIImageIntoNote(_ image: UIImage) {
        guard !isReadonly else {
            appState.showToast("当前处于只读模式，请先解除只读锁定")
            return
        }
        guard let pngData = image.pngData() ?? image.jpegData(compressionQuality: 0.9) else {
            appState.showToast("图片编码失败", kind: "general", isError: true)
            return
        }
        let mime = image.pngData() != nil ? "image/png" : "image/jpeg"
        let width = Int((image.size.width * image.scale).rounded())
        let height = Int((image.size.height * image.scale).rounded())
        let imgId = appState.workspaceRepo.saveNoteImage(
            sha256: document.sha256,
            mime: mime,
            width: max(width, 1),
            height: max(height, 1),
            data: pngData
        )
        NoteImageMemoryCache.shared.store(image, forKey: imgId)
        appendMarkdownBlock("![图片](mud-note-img://\(imgId))")
        appState.showToast("已插入图片")
    }

    // MARK: - Formatting & Slash Commands

    private func detectSlashTrigger(_ text: String) {
        guard !isHydratingDraft, !isReadonly else {
            showSlashMenu = false
            return
        }
        let lastLine = text.components(separatedBy: "\n").last ?? ""
        let trimmed = lastLine.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("/") && trimmed.count <= 16 && !trimmed.contains(" ") {
            slashFilterQuery = String(trimmed.dropFirst())
            showSlashMenu = true
        } else if showSlashMenu {
            showSlashMenu = false
            slashFilterQuery = ""
        }
    }

    private func applyFormatSnippet(_ snippet: String) {
        guard !isReadonly else { return }
        if draftContent.isEmpty || draftContent.hasSuffix("\n") {
            draftContent.append(snippet)
        } else if snippet.hasPrefix("\n") {
            draftContent.append(snippet)
        } else if snippet.hasPrefix("#") || snippet.hasPrefix("- ") || snippet.hasPrefix("1. ") || snippet.hasPrefix("> ") || snippet.hasPrefix("```") || snippet.hasPrefix("$$") || snippet.hasPrefix("|") || snippet.hasPrefix("---") {
            draftContent.append("\n" + snippet)
        } else {
            draftContent.append(snippet)
        }
    }

    private func applySlashCommand(_ cmd: NoteSlashCommand) {
        guard !isReadonly else { return }
        // 移除末尾的 `/xxx` 触发词
        var lines = draftContent.components(separatedBy: "\n")
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("/") {
            lines.removeLast()
            draftContent = lines.joined(separator: "\n")
        }
        showSlashMenu = false
        slashFilterQuery = ""

        switch cmd.id {
        case "page":
            insertCurrentPageLink()
        case "paste-img":
            pasteClipboardImage()
        default:
            appendMarkdownBlock(cmd.template)
        }
    }

    private func appendMarkdownBlock(_ block: String) {
        let existingTrimmed = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if existingTrimmed.isEmpty {
            draftContent = block + "\n"
        } else if draftContent.hasSuffix("\n\n") {
            draftContent += block + "\n"
        } else if draftContent.hasSuffix("\n") {
            draftContent += "\n" + block + "\n"
        } else {
            draftContent += "\n\n" + block + "\n"
        }
    }

    // MARK: - Title Generation & Quotes

    private func generateTitleForCurrentNote() {
        guard let targetId = selectedNoteId else { return }
        guard !isReadonly else {
            appState.showToast("当前处于只读模式，无法修改标题")
            return
        }
        let bodyText = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bodyText.isEmpty else {
            appState.showToast("请先填写笔记正文后再拟题")
            return
        }

        flushPendingSave()
        titleGenTask?.cancel()
        let runId = UUID()
        titleGenRunId = runId
        isGeneratingTitle = true
        let settingsSnapshot = appState.settings
        let contentSnapshot = draftContent

        titleGenTask = Task {
            do {
                let generated = try await LlmClient.generateNoteTitle(
                    settings: settingsSnapshot,
                    contentMd: bodyText
                )
                guard !Task.isCancelled else { return }
                let trimmed = generated.trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    guard titleGenRunId == runId else { return }
                    titleGenRunId = nil
                    isGeneratingTitle = false
                    guard !trimmed.isEmpty else {
                        appState.showToast("未能生成有效标题")
                        return
                    }
                    guard selectedNoteId == targetId else { return }
                    isHydratingDraft = true
                    draftTitle = trimmed
                    isHydratingDraft = false
                    persistNote(id: targetId, title: trimmed, content: draftContent.isEmpty ? contentSnapshot : draftContent)
                    appState.showToast("已更新标题：\(trimmed)")
                }
            } catch is CancellationError {
                await MainActor.run {
                    guard titleGenRunId == runId else { return }
                    titleGenRunId = nil
                    isGeneratingTitle = false
                }
            } catch {
                await MainActor.run {
                    guard titleGenRunId == runId else { return }
                    titleGenRunId = nil
                    isGeneratingTitle = false
                    appState.showToast("拟题失败：\(error.localizedDescription)", kind: "general", isError: true)
                }
            }
        }
    }

    private func insertCurrentPageQuote() {
        guard !isReadonly else {
            appState.showToast("当前处于只读模式，请先解除只读锁定")
            return
        }
        let pageNum = currentPage + 1
        let snippet = "《\(document.title)》第 \(pageNum) 页"
        let markdownQuote = "> \(snippet)\n> "
        insertQuoteIntoActiveNote(linkText: snippet, markdownBlock: markdownQuote, allowCreateIfEmpty: false)
    }

    private func insertCurrentPageLink() {
        guard !isReadonly else {
            appState.showToast("当前处于只读模式，请先解除只读锁定")
            return
        }
        let pageNum = currentPage + 1
        let snippet = "《\(document.title)》第 \(pageNum) 页"
        insertQuoteIntoActiveNote(linkText: snippet, markdownBlock: "[第 \(pageNum) 页](#page=\(pageNum))", allowCreateIfEmpty: true)
    }

    private func consumePendingQuoteIfNeeded() {
        guard let rawQuote = pendingQuote else { return }
        let cleaned = rawQuote.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingQuote = nil
        guard !cleaned.isEmpty else { return }

        if isReadonly {
            appState.updateSettings { $0.notesReadonly = false }
        }
        let quotedLines = cleaned
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { "> \($0)" }
            .joined(separator: "\n")
        let pageNum = currentPage + 1
        let markdownBlock = "\(quotedLines)\n> —— 第 \(pageNum) 页"
        insertQuoteIntoActiveNote(linkText: cleaned, markdownBlock: markdownBlock, allowCreateIfEmpty: true)
    }

    private func insertQuoteIntoActiveNote(linkText: String, markdownBlock: String, allowCreateIfEmpty: Bool) {
        var noteId = selectedNoteId
        if noteId == nil {
            guard allowCreateIfEmpty else { return }
            let title = "读《\(document.title)》"
            let created = appState.workspaceRepo.createNote(title: title, contentMd: "")
            notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
            selectedNoteId = created.id
            loadedUpdatedAt = created.updatedAt
            isHydratingDraft = true
            draftTitle = created.title
            draftContent = created.contentMd
            hasUnsavedChanges = false
            isHydratingDraft = false
            noteId = created.id
        }
        guard let activeId = noteId else { return }

        _ = appState.workspaceRepo.addNoteLink(
            noteId: activeId,
            sha256: document.sha256,
            pageIndex: currentPage,
            y: nil,
            text: String(linkText.prefix(240))
        )
        refreshReferenceBars(for: activeId)

        let existingTrimmed = draftContent.trimmingCharacters(in: .whitespacesAndNewlines)
        let appended: String
        if existingTrimmed.isEmpty {
            appended = markdownBlock + "\n"
        } else if draftContent.hasSuffix("\n\n") {
            appended = draftContent + markdownBlock + "\n"
        } else if draftContent.hasSuffix("\n") {
            appended = draftContent + "\n" + markdownBlock + "\n"
        } else {
            appended = draftContent + "\n\n" + markdownBlock + "\n"
        }

        isHydratingDraft = true
        draftContent = appended
        isHydratingDraft = false
        persistNote(id: activeId, title: draftTitle, content: appended)
        appState.showToast("已插入第 \(currentPage + 1) 页引文")
    }

    private func openNoteLink(_ link: NoteLink) {
        if link.sha256 == document.sha256 {
            jumpToPage(link.pageIndex, y: link.y)
        } else if let onOpenDocument {
            onOpenDocument(link.sha256, link.pageIndex, link.y)
        } else {
            appState.openDocumentBySha(link.sha256, page: link.pageIndex)
        }
    }

    private func jumpToPage(_ page: Int, y: Double?) {
        if let onJumpToPageWithY {
            onJumpToPageWithY(page, y)
        } else {
            onJumpToPage(page)
        }
    }

    // MARK: - UI State Persistence (`mud.notes.ui`)

    private func loadPersistedUIState() {
        guard let raw = appState.workspaceRepo.getSettingRaw(Self.uiStateKey),
              let obj = MudJSON.parseDict(raw) ?? MudJSON.parseDict(MudJSON.decodeSettingString(raw)) else {
            return
        }
        if let lastId = obj["selectedNoteId"] as? String, !lastId.isEmpty {
            selectedNoteId = lastId
        }
        if let byCreated = obj["sortByCreated"] as? Bool {
            sortByCreated = byCreated
        } else if let num = obj["sortByCreated"] as? NSNumber {
            sortByCreated = num.boolValue
        }
        if let q = obj["searchQuery"] as? String {
            searchQuery = q
        }
    }

    private func persistUIStateIfReady() {
        guard hasLoadedUIState else { return }
        let payload: [String: Any] = [
            "selectedNoteId": selectedNoteId ?? "",
            "sortByCreated": sortByCreated,
            "searchQuery": searchQuery,
        ]
        appState.workspaceRepo.setSettingRaw(Self.uiStateKey, value: MudJSON.encodeObject(payload))
    }
}

// MARK: - Crash-Safe Draft Store (`Documents/note-drafts/<id>.md`)

private struct RecoveredNoteDraft {
    let title: String
    let content: String
    let savedAt: Int64
}

private enum NoteDraftStore {
    private static var draftsDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("note-drafts", isDirectory: true)
    }

    private static func fileURL(for noteId: String) -> URL {
        let safeId = noteId.replacingOccurrences(of: "/", with: "_")
        return draftsDir.appendingPathComponent("\(safeId).md")
    }

    static func write(noteId: String, title: String, content: String, baseUpdatedAt: Int64) {
        let fm = FileManager.default
        try? fm.createDirectory(at: draftsDir, withIntermediateDirectories: true)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let meta = MudJSON.encodeObject([
            "title": title,
            "baseUpdatedAt": baseUpdatedAt,
            "savedAt": now,
        ])
        let payload = "<!-- mud-draft:\(meta) -->\n\(content)"
        try? payload.write(to: fileURL(for: noteId), atomically: true, encoding: .utf8)
    }

    static func remove(noteId: String) {
        try? FileManager.default.removeItem(at: fileURL(for: noteId))
    }

    static func loadIfNewer(noteId: String, dbUpdatedAt: Int64) -> RecoveredNoteDraft? {
        let url = fileURL(for: noteId)
        guard FileManager.default.fileExists(atPath: url.path),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }

        var title = ""
        var savedAt: Int64 = 0
        var body = raw

        if raw.hasPrefix("<!-- mud-draft:"),
           let endRange = raw.range(of: " -->\n") {
            let metaStart = raw.index(raw.startIndex, offsetBy: "<!-- mud-draft:".count)
            let metaJson = String(raw[metaStart..<endRange.lowerBound])
            if let dict = MudJSON.parseDict(metaJson) {
                title = (dict["title"] as? String) ?? ""
                savedAt = (dict["savedAt"] as? NSNumber)?.int64Value ?? 0
            }
            body = String(raw[endRange.upperBound...])
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let mdate = attrs[.modificationDate] as? Date {
            savedAt = Int64(mdate.timeIntervalSince1970 * 1000)
        }

        if savedAt > dbUpdatedAt {
            return RecoveredNoteDraft(title: title, content: body, savedAt: savedAt)
        }
        remove(noteId: noteId)
        return nil
    }
}

// MARK: - Memory Cache & Helpers

private final class NoteImageMemoryCache {
    static let shared = NoteImageMemoryCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 48
    }

    func image(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

private struct NoteLightboxPayload: Identifiable {
    let id = UUID()
    let image: UIImage
    let caption: String?
}

private struct NoteSlashCommand: Identifiable {
    let id: String
    let trigger: String
    let label: String
    let icon: String
    let template: String

    static let all: [NoteSlashCommand] = [
        NoteSlashCommand(id: "h1", trigger: "h1", label: "一级标题", icon: "textformat.size.larger", template: "# "),
        NoteSlashCommand(id: "h2", trigger: "h2", label: "二级标题", icon: "textformat.size", template: "## "),
        NoteSlashCommand(id: "h3", trigger: "h3", label: "三级标题", icon: "textformat.size.smaller", template: "### "),
        NoteSlashCommand(id: "todo", trigger: "todo", label: "待办任务", icon: "checklist", template: "- [ ] "),
        NoteSlashCommand(id: "bullet", trigger: "list", label: "无序列表", icon: "list.bullet", template: "- "),
        NoteSlashCommand(id: "quote", trigger: "quote", label: "引用块", icon: "text.quote", template: "> "),
        NoteSlashCommand(id: "code", trigger: "code", label: "代码块", icon: "chevron.left.forwardslash.chevron.right", template: "```\n\n```"),
        NoteSlashCommand(id: "math", trigger: "math", label: "数学公式块", icon: "function", template: "$$\n\n$$"),
        NoteSlashCommand(id: "table", trigger: "table", label: "表格", icon: "tablecells", template: "| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |"),
        NoteSlashCommand(id: "divider", trigger: "hr", label: "分割线", icon: "minus", template: "---"),
        NoteSlashCommand(id: "page", trigger: "page", label: "当前页链接", icon: "link", template: ""),
        NoteSlashCommand(id: "paste-img", trigger: "image", label: "粘贴剪贴板图片", icon: "photo", template: ""),
    ]
}

private enum NoteTextHelper {
    /// 统计中文字符数 + 英文/数字词数。
    static func wordCount(_ text: String) -> Int {
        var cjkCount = 0
        var asciiWordCount = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x20000...0x2A6DF).contains(v)
            if isCJK {
                cjkCount += 1
                inWord = false
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inWord {
                    asciiWordCount += 1
                    inWord = true
                }
            } else {
                inWord = false
            }
        }
        return cjkCount + asciiWordCount
    }

    static func toggleTask(in markdown: String, taskIndex: Int, checked: Bool) -> String? {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        var currentIndex = 0
        let pattern = #"^(\s*(?:[-*+]\s+))\[([ xX])\](\s*.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        for i in 0..<lines.count {
            let line = lines[i]
            let range = NSRange(line.startIndex..., in: line)
            if let match = regex.firstMatch(in: line, range: range) {
                if currentIndex == taskIndex {
                    guard let prefixRange = Range(match.range(at: 1), in: line),
                          let suffixRange = Range(match.range(at: 3), in: line) else { return nil }
                    let mark = checked ? "x" : " "
                    lines[i] = "\(line[prefixRange])[\(mark)]\(line[suffixRange])"
                    return lines.joined(separator: "\n")
                }
                currentIndex += 1
            }
        }
        return nil
    }

    static func extractChatThreadLinks(_ markdown: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"mud-chat://([A-Za-z0-9\-_]+)"#) else {
            return []
        }
        let range = NSRange(markdown.startIndex..., in: markdown)
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: markdown, range: range) {
            if let r = Range(match.range(at: 1), in: markdown) {
                let id = String(markdown[r])
                if seen.insert(id).inserted {
                    result.append(id)
                }
            }
        }
        return result
    }
}

// MARK: - Subviews

private struct NotesPanelHeaderBar: View {
    @EnvironmentObject private var appState: AppState

    let noteCount: Int
    @Binding var showNoteList: Bool
    @Binding var isPreviewMode: Bool
    let isReadonly: Bool
    @Binding var refsVisible: Bool
    let hasSelectedNote: Bool
    let onCreateNote: () -> Void
    let onToggleReadonly: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showNoteList.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showNoteList ? "chevron.down" : "list.bullet")
                        .font(.caption.weight(.semibold))
                    Text("笔记")
                        .font(.subheadline.weight(.semibold))
                    Text("\(noteCount)")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(appState.theme.accentBg, in: Capsule())
                        .foregroundStyle(appState.theme.accentText)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(appState.theme.primaryText)

            Spacer(minLength: 4)

            if hasSelectedNote && !isReadonly {
                Picker("", selection: $isPreviewMode) {
                    Text("编辑").tag(false)
                    Text("预览").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 92)
                .controlSize(.small)
            }

            Button {
                refsVisible.toggle()
            } label: {
                Image(systemName: refsVisible ? "link.circle.fill" : "link.circle")
                    .font(.subheadline)
                    .foregroundStyle(refsVisible ? appState.theme.accent : appState.theme.secondaryText)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(refsVisible ? "隐藏底部引用条" : "显示底部引用条")

            Button(action: onToggleReadonly) {
                Image(systemName: isReadonly ? "lock.fill" : "lock.open")
                    .font(.subheadline)
                    .foregroundStyle(isReadonly ? Color.orange : appState.theme.secondaryText)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(isReadonly ? "解除只读锁定" : "锁定为只读")

            Button(action: onCreateNote) {
                Image(systemName: "square.and.pencil")
                    .font(.subheadline)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("新建笔记")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appState.theme.surfaceBackground)
    }
}

private struct NotesListSectionView: View {
    @EnvironmentObject private var appState: AppState

    let notes: [NoteItem]
    let totalCount: Int
    let selectedNoteId: String?
    @Binding var searchQuery: String
    @Binding var sortByCreated: Bool
    let onSelect: (NoteItem) -> Void
    let onRequestDelete: (NoteItem) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索笔记...", text: $searchQuery)
                        .font(.caption)
                        .textFieldStyle(.plain)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(appState.theme.borderColor))

                Menu {
                    Button {
                        sortByCreated = false
                    } label: {
                        HStack {
                            Text("按修改时间")
                            if !sortByCreated {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    Button {
                        sortByCreated = true
                    } label: {
                        HStack {
                            Text("按创建时间")
                            if sortByCreated {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(sortByCreated ? "创建" : "修改")
                    }
                    .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            if notes.isEmpty {
                Text(totalCount == 0 ? "暂无笔记，点击右上角新建" : "没有匹配的笔记")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(notes) { item in
                            NoteListRowView(
                                item: item,
                                isSelected: item.id == selectedNoteId,
                                sortByCreated: sortByCreated,
                                onSelect: { onSelect(item) },
                                onDelete: { onRequestDelete(item) }
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 168)
            }
        }
        .background(appState.theme.canvasBackground.opacity(0.45))
    }
}

private struct NoteListRowView: View {
    @EnvironmentObject private var appState: AppState

    let item: NoteItem
    let isSelected: Bool
    let sortByCreated: Bool
    let onSelect: () -> Void
    let onDelete: () -> Void

    private var previewLine: String {
        let firstLine = item.contentMd
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? ""
        return firstLine.isEmpty ? "无正文内容" : firstLine
    }

    private var wordsCount: Int {
        NoteTextHelper.wordCount(item.contentMd)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title.isEmpty ? "未命名笔记" : item.title)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(appState.theme.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(wordsCount) 字")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText.opacity(0.85))
                }

                HStack(spacing: 6) {
                    Text(previewLine)
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(sortByCreated ? "建" : "改") \(NotesDateFormat.shortString(ms: sortByCreated ? item.createdAt : item.updatedAt))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText.opacity(0.85))
                }
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.caption2)
                    .foregroundStyle(appState.theme.secondaryText)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("删除笔记")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            isSelected ? appState.theme.accentBg : appState.theme.surfaceBackground,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? appState.theme.accent.opacity(0.55) : appState.theme.borderColor, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
    }
}

private struct NoteEditorSectionView: View {
    @EnvironmentObject private var appState: AppState

    @Binding var title: String
    @Binding var content: String
    @Binding var selectedPhotoItem: PhotosPickerItem?
    @Binding var showSlashMenu: Bool
    @Binding var slashFilterQuery: String

    let isPreviewMode: Bool
    let isReadonly: Bool
    let hasUnsavedChanges: Bool
    let isGeneratingTitle: Bool
    let currentPage: Int
    let imageInverted: Bool
    let imageLoader: (String) -> UIImage?
    let onGenerateTitle: () -> Void
    let onInsertCurrentPageQuote: () -> Void
    let onInsertCurrentPageLink: () -> Void
    let onPasteClipboardImage: () -> Void
    let onApplyFormatSnippet: (String) -> Void
    let onApplySlashCommand: (NoteSlashCommand) -> Void
    let onToggleTask: (Int, Bool) -> Void
    let onTapImage: (UIImage, String?) -> Void
    let onOpenChatThread: (String) -> Void
    let onOpenNoteLink: (String) -> Void
    let onDeleteCurrent: () -> Void
    let onJumpToPage: (Int) -> Void

    private var filteredSlashCommands: [NoteSlashCommand] {
        let q = slashFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return NoteSlashCommand.all }
        return NoteSlashCommand.all.filter {
            $0.trigger.lowercased().contains(q) || $0.label.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // 标题行与拟题操作
            HStack(spacing: 8) {
                if isReadonly {
                    Text(title.isEmpty ? "未命名笔记" : title)
                        .font(.headline)
                        .foregroundStyle(appState.theme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                } else {
                    TextField("输入笔记标题...", text: $title)
                        .font(.headline)
                        .foregroundStyle(appState.theme.primaryText)
                        .textFieldStyle(.plain)
                }

                Button(action: onGenerateTitle) {
                    if isGeneratingTitle {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text("拟题")
                            .font(.caption.weight(.medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isReadonly || isGeneratingTitle)
                .help("根据笔记正文生成标题")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // 状态与快捷操作条
            HStack(spacing: 8) {
                Button(action: onInsertCurrentPageQuote) {
                    Label("引文 P\(currentPage + 1)", systemImage: "quote.opening")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isReadonly)

                Spacer()

                Text("\(NoteTextHelper.wordCount(content)) 字")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(appState.theme.secondaryText)

                if isReadonly {
                    Label("只读预览", systemImage: "lock.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else if hasUnsavedChanges {
                    Text("保存中…")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                } else {
                    Text("已保存")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                }

                Button(role: .destructive, action: onDeleteCurrent) {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help("删除当前笔记")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)

            // 富格式编辑工具栏（仅非只读且编辑态）
            if !isReadonly && !isPreviewMode {
                Divider()
                formatToolbar
            }

            Divider()

            // 正文区：只读模式自动渲染 MarkdownView 预览；编辑态支持斜杠命令菜单
            if isPreviewMode || isReadonly {
                ScrollView {
                    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("暂无笔记内容")
                            .font(.callout)
                            .foregroundStyle(appState.theme.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                    } else {
                        MarkdownView(
                            text: content,
                            fontSize: 14,
                            onPageTap: onJumpToPage,
                            onToggleTask: isReadonly ? nil : onToggleTask,
                            imageLoader: imageLoader,
                            imageInverted: imageInverted,
                            onImageTap: onTapImage,
                            onChatLinkTap: onOpenChatThread,
                            onNoteLinkTap: onOpenNoteLink
                        )
                        .padding(14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(appState.theme.elevatedBackground)
            } else {
                ZStack(alignment: .bottomLeading) {
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $content)
                            .font(.system(size: 14))
                            .foregroundStyle(appState.theme.primaryText)
                            .scrollContentBackground(.hidden)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(appState.theme.elevatedBackground)

                        if content.isEmpty {
                            Text("支持 Markdown 语法记录读书笔记，行首输入 / 唤出快捷插块命令…")
                                .font(.system(size: 14))
                                .foregroundStyle(appState.theme.secondaryText.opacity(0.65))
                                .padding(.horizontal, 13)
                                .padding(.vertical, 14)
                                .allowsHitTesting(false)
                        }
                    }

                    if showSlashMenu && !filteredSlashCommands.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("快捷插块 (/ 命令)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(appState.theme.secondaryText)
                                Spacer()
                                Button {
                                    showSlashMenu = false
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2)
                                        .foregroundStyle(appState.theme.secondaryText)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 6)

                            ScrollView {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(filteredSlashCommands) { cmd in
                                        Button {
                                            onApplySlashCommand(cmd)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: cmd.icon)
                                                    .font(.caption)
                                                    .frame(width: 18)
                                                    .foregroundStyle(appState.theme.accent)
                                                Text(cmd.label)
                                                    .font(.caption)
                                                    .foregroundStyle(appState.theme.primaryText)
                                                Spacer()
                                                Text("/\(cmd.trigger)")
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(appState.theme.secondaryText)
                                            }
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.bottom, 6)
                            }
                            .frame(maxHeight: 190)
                        }
                        .frame(width: 240)
                        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(appState.theme.borderColor))
                        .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
                        .padding(10)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var formatToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                fmtBtn("H1") { onApplyFormatSnippet("# ") }
                fmtBtn("H2") { onApplyFormatSnippet("## ") }
                fmtBtn("H3") { onApplyFormatSnippet("### ") }
                fmtBtn("B") { onApplyFormatSnippet("**粗体**") }
                fmtBtn("I") { onApplyFormatSnippet("*斜体*") }
                fmtBtn("S") { onApplyFormatSnippet("~~删除线~~") }
                fmtBtn("`码`") { onApplyFormatSnippet("`代码`") }
                fmtIconBtn("list.bullet", help: "无序列表") { onApplyFormatSnippet("- ") }
                fmtIconBtn("list.number", help: "有序列表") { onApplyFormatSnippet("1. ") }
                fmtIconBtn("checklist", help: "任务列表") { onApplyFormatSnippet("- [ ] ") }
                fmtIconBtn("text.quote", help: "引用") { onApplyFormatSnippet("> ") }
                fmtIconBtn("chevron.left.forwardslash.chevron.right", help: "代码块") { onApplyFormatSnippet("```\n\n```") }
                fmtIconBtn("function", help: "数学公式") { onApplyFormatSnippet("$$\n\n$$") }
                fmtIconBtn("tablecells", help: "表格") { onApplyFormatSnippet("| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |") }
                fmtIconBtn("minus", help: "分割线") { onApplyFormatSnippet("---") }

                Divider().frame(height: 16)

                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    Image(systemName: "photo.badge.plus")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(appState.theme.primaryText)
                .help("从相册插图")

                fmtIconBtn("doc.on.clipboard", help: "粘贴剪贴板图片") { onPasteClipboardImage() }
                fmtIconBtn("link", help: "插入当前页链接") { onInsertCurrentPageLink() }
                fmtBtn("/") {
                    slashFilterQuery = ""
                    showSlashMenu.toggle()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(appState.theme.surfaceBackground)
    }

    private func fmtBtn(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(appState.theme.primaryText)
        }
        .buttonStyle(.plain)
    }

    private func fmtIconBtn(_ systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(appState.theme.primaryText)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

private struct NoteReferencesFooterBar: View {
    @EnvironmentObject private var appState: AppState

    let currentDocSha: String
    let docTitleMap: [String: String]
    let links: [NoteLink]
    let chatLinkIds: [String]
    let backlinkNotes: [NoteItem]
    let onOpenLink: (NoteLink) -> Void
    let onOpenChatThread: (String) -> Void
    let onSelectBacklinkNote: (NoteItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !links.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                    Text("引文定位 (\(links.count))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(appState.theme.secondaryText)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(links) { link in
                            let isSameDoc = link.sha256 == currentDocSha
                            let bookName = docTitleMap[link.sha256] ?? String(link.sha256.prefix(8))
                            Button {
                                onOpenLink(link)
                            } label: {
                                HStack(spacing: 4) {
                                    if !isSameDoc {
                                        Text(String(bookName.prefix(10)))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(appState.theme.secondaryText)
                                    }
                                    Text("第 \(link.pageIndex + 1) 页")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(appState.theme.accentText)
                                    let snippet = link.text
                                        .replacingOccurrences(of: "\n", with: " ")
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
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

            if !chatLinkIds.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("关联对话")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(appState.theme.secondaryText)
                        ForEach(chatLinkIds, id: \.self) { tid in
                            Button {
                                onOpenChatThread(tid)
                            } label: {
                                Label("对话 \(tid.prefix(6))", systemImage: "bubble.left.and.bubble.right")
                                    .font(.caption2)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(appState.theme.accentBg, in: Capsule())
                                    .foregroundStyle(appState.theme.accentText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !backlinkNotes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("本文档反链")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(appState.theme.secondaryText)
                        ForEach(backlinkNotes) { note in
                            Button {
                                onSelectBacklinkNote(note)
                            } label: {
                                Label(note.title.isEmpty ? "未命名笔记" : String(note.title.prefix(14)), systemImage: "arrow.uturn.left")
                                    .font(.caption2)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(appState.theme.elevatedBackground, in: Capsule())
                                    .overlay(Capsule().stroke(appState.theme.borderColor))
                                    .foregroundStyle(appState.theme.primaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appState.theme.surfaceBackground)
    }
}

private struct NoteImageLightboxSheet: View {
    let image: UIImage
    let caption: String?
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
            .navigationTitle(caption?.isEmpty == false ? caption! : "图片预览")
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

private struct NotesEmptyEditorView: View {
    @EnvironmentObject private var appState: AppState

    let documentTitle: String
    let onCreateNote: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "note.text")
                .font(.system(size: 34))
                .foregroundStyle(appState.theme.secondaryText)
            Text("尚未选择笔记")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appState.theme.primaryText)
            Button {
                onCreateNote()
            } label: {
                Label("新建「读《\(String(documentTitle.prefix(14)))》」", systemImage: "plus")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }
}

private enum NotesDateFormat {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static func shortString(ms: Int64) -> String {
        guard ms > 0 else { return "" }
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(ms) / 1000.0))
    }
}
