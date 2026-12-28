import SwiftUI
import UIKit

public struct NotesPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let currentPage: Int
    @Binding public var pendingQuote: String?
    public let onJumpToPage: (Int) -> Void

    @State private var notes: [NoteItem] = []
    @State private var selectedNoteId: String?
    @State private var searchQuery: String = ""
    @State private var sortByCreated: Bool = false
    @State private var showNoteList: Bool = true
    @State private var isPreviewMode: Bool = false

    @State private var draftTitle: String = ""
    @State private var draftContent: String = ""
    @State private var isHydratingDraft: Bool = false
    @State private var hasUnsavedChanges: Bool = false
    @State private var saveDebounceTask: Task<Void, Never>?

    @State private var noteLinks: [NoteLink] = []
    @State private var isGeneratingTitle: Bool = false
    @State private var titleGenTask: Task<Void, Never>?
    @State private var titleGenRunId: UUID?
    @State private var deletingNote: NoteItem?

    public init(
        document: LibraryDoc,
        currentPage: Int,
        pendingQuote: Binding<String?>,
        onJumpToPage: @escaping (Int) -> Void
    ) {
        self.document = document
        self.currentPage = currentPage
        self._pendingQuote = pendingQuote
        self.onJumpToPage = onJumpToPage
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

    private var docLinks: [NoteLink] {
        noteLinks.filter { $0.sha256 == document.sha256 }
    }

    public var body: some View {
        VStack(spacing: 0) {
            NotesPanelHeaderBar(
                noteCount: notes.count,
                showNoteList: $showNoteList,
                isPreviewMode: $isPreviewMode,
                isReadonly: isReadonly,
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
                    isPreviewMode: isPreviewMode,
                    isReadonly: isReadonly,
                    hasUnsavedChanges: hasUnsavedChanges,
                    isGeneratingTitle: isGeneratingTitle,
                    currentPage: currentPage,
                    onGenerateTitle: generateTitleForCurrentNote,
                    onInsertCurrentPageQuote: insertCurrentPageQuote,
                    onDeleteCurrent: { deletingNote = current },
                    onJumpToPage: onJumpToPage
                )

                if !docLinks.isEmpty {
                    Divider()
                    NoteLinksChipBar(
                        links: docLinks,
                        onJumpToPage: onJumpToPage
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
            reloadNotes(keepSelection: true)
        }
        .onChange(of: pendingQuote) { _, _ in
            consumePendingQuoteIfNeeded()
        }
        .onChange(of: draftTitle) { _, _ in
            scheduleDebouncedSaveIfNeeded()
        }
        .onChange(of: draftContent) { _, _ in
            scheduleDebouncedSaveIfNeeded()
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
    }

    // MARK: - Actions

    private func reloadNotes(keepSelection: Bool) {
        let fetched = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        notes = fetched

        if keepSelection, let curId = selectedNoteId,
           let matched = fetched.first(where: { $0.id == curId }) {
            if !hasUnsavedChanges {
                hydrateDraft(from: matched)
            }
            noteLinks = appState.workspaceRepo.listNoteLinks(noteId: matched.id)
            return
        }

        if let first = fetched.first {
            selectNote(first)
        } else {
            selectedNoteId = nil
            isHydratingDraft = true
            draftTitle = ""
            draftContent = ""
            isHydratingDraft = false
            hasUnsavedChanges = false
            noteLinks = []
        }
    }

    private func selectNote(_ item: NoteItem) {
        if selectedNoteId == item.id {
            noteLinks = appState.workspaceRepo.listNoteLinks(noteId: item.id)
            return
        }
        flushPendingSave()
        titleGenRunId = nil
        titleGenTask?.cancel()
        titleGenTask = nil
        isGeneratingTitle = false

        selectedNoteId = item.id
        hydrateDraft(from: item)
        noteLinks = appState.workspaceRepo.listNoteLinks(noteId: item.id)
    }

    private func hydrateDraft(from item: NoteItem) {
        isHydratingDraft = true
        draftTitle = item.title
        draftContent = item.contentMd
        hasUnsavedChanges = false
        isHydratingDraft = false
    }

    private func createNewNote() {
        flushPendingSave()
        let title = "读《\(document.title)》"
        let created = appState.workspaceRepo.createNote(title: title, contentMd: "")
        notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        selectedNoteId = created.id
        hydrateDraft(from: created)
        noteLinks = []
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
        appState.workspaceRepo.softDeleteNote(id: target.id)
        let refreshed = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
        notes = refreshed
        if selectedNoteId == target.id {
            if let next = refreshed.first {
                selectedNoteId = next.id
                hydrateDraft(from: next)
                noteLinks = appState.workspaceRepo.listNoteLinks(noteId: next.id)
            } else {
                selectedNoteId = nil
                isHydratingDraft = true
                draftTitle = ""
                draftContent = ""
                isHydratingDraft = false
                noteLinks = []
            }
        }
        appState.showToast("已删除笔记「\(target.title)」")
    }

    private func scheduleDebouncedSaveIfNeeded() {
        guard !isHydratingDraft, !isReadonly, let noteId = selectedNoteId else { return }
        hasUnsavedChanges = true
        saveDebounceTask?.cancel()
        let titleSnapshot = draftTitle
        let contentSnapshot = draftContent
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
        appState.workspaceRepo.updateNote(id: id, title: finalTitle, contentMd: content)
        if selectedNoteId == id && draftTitle == title && draftContent == content {
            hasUnsavedChanges = false
        }
        notes = appState.workspaceRepo.listNotes(sortByCreated: sortByCreated)
    }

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
                    appState.showToast("拟题失败：\(error.localizedDescription)")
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
            hydrateDraft(from: created)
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
        noteLinks = appState.workspaceRepo.listNoteLinks(noteId: activeId)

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
}

// MARK: - Subviews

private struct NotesPanelHeaderBar: View {
    @EnvironmentObject private var appState: AppState

    let noteCount: Int
    @Binding var showNoteList: Bool
    @Binding var isPreviewMode: Bool
    let isReadonly: Bool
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
                        .background(appState.theme.accent.opacity(0.14), in: Capsule())
                        .foregroundStyle(appState.theme.accent)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(appState.theme.primaryText)

            Spacer(minLength: 4)

            if hasSelectedNote {
                Picker("", selection: $isPreviewMode) {
                    Text("编辑").tag(false)
                    Text("预览").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 96)
                .controlSize(.small)
            }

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

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "未命名笔记" : item.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(appState.theme.primaryText)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(previewLine)
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(NotesDateFormat.shortString(ms: sortByCreated ? item.createdAt : item.updatedAt))
                        .font(.caption2)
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
            isSelected ? appState.theme.accent.opacity(0.14) : appState.theme.surfaceBackground,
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
    let isPreviewMode: Bool
    let isReadonly: Bool
    let hasUnsavedChanges: Bool
    let isGeneratingTitle: Bool
    let currentPage: Int
    let onGenerateTitle: () -> Void
    let onInsertCurrentPageQuote: () -> Void
    let onDeleteCurrent: () -> Void
    let onJumpToPage: (Int) -> Void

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

            // 编辑器工具条
            HStack(spacing: 8) {
                Button(action: onInsertCurrentPageQuote) {
                    Label("当前页引文 (P\(currentPage + 1))", systemImage: "quote.opening")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isReadonly)

                Spacer()

                if isReadonly {
                    Label("只读", systemImage: "lock.fill")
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
            .padding(.bottom, 8)

            Divider()

            // 正文区：编辑模式 / 预览模式无损切换
            if isPreviewMode {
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
                            onPageTap: onJumpToPage
                        )
                        .padding(14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(appState.theme.elevatedBackground)
            } else if isReadonly {
                ScrollView {
                    Text(content.isEmpty ? "暂无笔记内容" : content)
                        .font(.system(size: 14))
                        .foregroundStyle(appState.theme.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(appState.theme.elevatedBackground)
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $content)
                        .font(.system(size: 14))
                        .foregroundStyle(appState.theme.primaryText)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(appState.theme.elevatedBackground)

                    if content.isEmpty {
                        Text("支持 Markdown 语法记录读书笔记，选中 PDF 文字可直接插入引文…")
                            .font(.system(size: 14))
                            .foregroundStyle(appState.theme.secondaryText.opacity(0.65))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 14)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct NoteLinksChipBar: View {
    @EnvironmentObject private var appState: AppState

    let links: [NoteLink]
    let onJumpToPage: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "link")
                    .font(.caption2)
                    .foregroundStyle(appState.theme.secondaryText)
                Text("本文档引文定位 (\(links.count))")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(appState.theme.secondaryText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(links) { link in
                        Button {
                            onJumpToPage(link.pageIndex)
                        } label: {
                            HStack(spacing: 4) {
                                Text("第 \(link.pageIndex + 1) 页")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(appState.theme.accent)
                                let snippet = link.text
                                    .replacingOccurrences(of: "\n", with: " ")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                if !snippet.isEmpty {
                                    Text(String(snippet.prefix(16)))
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(appState.theme.surfaceBackground)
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
