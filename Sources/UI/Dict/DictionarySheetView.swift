import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

public struct DictionarySheetView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public let initialQuery: String
    public let onInsertToNotes: ((String) -> Void)?
    public let onAskChat: ((String) -> Void)?

    // 目录与检索状态
    @State private var catalogRevision: Int = 0
    @State private var queryText: String = ""
    @State private var activeWord: String = ""
    @State private var searchMode: DictSearchMode = .title
    @State private var scope: DictScope = .all
    @State private var wordGroups: [DictWordGroup] = []
    @State private var selectedGroupIndex: Int = 0
    @State private var selectedSourceIndex: Int? = nil // nil 表示合并展示该词头下全部词典
    @State private var sections: [DictArticleSection] = []
    @State private var articleError: String?

    // 历史栈（前进 / 后退 / 下拉搜索）
    @State private var history: [String] = []
    @State private var historyPosition: Int? = nil
    @State private var showHistoryPopover: Bool = false
    @State private var historySearchText: String = ""

    // 词典范围与管理弹窗
    @State private var showScopePopover: Bool = false
    @State private var scopeSearchText: String = ""
    @State private var showManageSheet: Bool = false
    @State private var showImporter: Bool = false

    // 外观、页内查找、选词与音频
    @State private var fontDelta: Double = 0 // -4...12
    @State private var showInPageFind: Bool = false
    @State private var inPageFindQuery: String = ""
    @State private var inPageFindToken: Int = 0
    @State private var inPageFindDirection: Int = 0 // 0=search, 1=next, -1=prev
    @State private var inPageMatchCurrent: Int = 0
    @State private var inPageMatchTotal: Int = 0
    @State private var selectedWebText: String = ""
    @State private var showSidebarCandidates: Bool = true
    @State private var didRestoreState: Bool = false

    @StateObject private var audioPlayer = DictAudioPlayer()

    public init(
        initialQuery: String = "",
        onInsertToNotes: ((String) -> Void)? = nil,
        onAskChat: ((String) -> Void)? = nil
    ) {
        self.initialQuery = initialQuery
        self.onInsertToNotes = onInsertToNotes
        self.onAskChat = onAskChat
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchToolbar
                if showInPageFind && !sections.isEmpty {
                    inPageFindBar
                }
                Divider()
                contentBody
            }
            .background(appState.theme.bg)
            .navigationTitle("离线词典")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    scopeSelectorButton
                    fontScaleControls
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !sections.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showInPageFind.toggle()
                                if !showInPageFind {
                                    inPageFindQuery = ""
                                    inPageMatchCurrent = 0
                                    inPageMatchTotal = 0
                                }
                            }
                        } label: {
                            Image(systemName: "doc.text.magnifyingglass")
                        }
                        .help("页内查找")

                        Button {
                            copyCurrentArticlePlainText()
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .help("复制释义")
                    }

                    Button {
                        showManageSheet = true
                    } label: {
                        Label("词典(\(sourceEntries.count))", systemImage: "books.vertical")
                            .font(.caption.weight(.medium))
                    }

                    Button("关闭") {
                        persistDictState()
                        appState.showDictionary = false
                        dismiss()
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.data, .item],
            allowsMultipleSelection: true
        ) { result in
            handleImportResult(result)
        }
        .sheet(isPresented: $showManageSheet) {
            DictManagementSheet(
                sources: sourceEntries,
                failedFiles: failedFiles,
                onImport: {
                    showManageSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        showImporter = true
                    }
                },
                onReload: { reloadCatalogAndRefresh() },
                onDeleteSource: { dictId in
                    deleteDictSource(dictId)
                },
                onDeleteFailed: { failed in
                    deleteFailedDictFile(failed)
                }
            )
            .environmentObject(appState)
        }
        .onAppear {
            catalogRevision += 1
            restoreStateIfNeeded()
            let trimmed = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                queryText = trimmed
                performSearch(trimmed, pushHistory: true)
            } else if !activeWord.isEmpty && sections.isEmpty && !sourceEntries.isEmpty {
                queryText = activeWord
                performSearch(activeWord, pushHistory: false)
            }
        }
        .onChange(of: initialQuery) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed.lowercased() != activeWord.lowercased() {
                queryText = trimmed
                performSearch(trimmed, pushHistory: true)
            }
        }
        .onDisappear {
            audioPlayer.stop()
            persistDictState()
        }
    }

    // MARK: - Toolbar Controls

    private var scopeSelectorButton: some View {
        Button {
            showScopePopover = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.caption)
                Text(scopeDisplayTitle)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: 140)
        }
        .popover(isPresented: $showScopePopover) {
            scopeFilterPopover
        }
    }

    private var fontScaleControls: some View {
        HStack(spacing: 2) {
            Button {
                adjustFontDelta(-1)
            } label: {
                Text("A-")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
            .disabled(fontDelta <= -4)

            Button {
                adjustFontDelta(1)
            } label: {
                Text("A+")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
            }
            .disabled(fontDelta >= 12)
        }
    }

    private var searchToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                // 历史后退 / 前进 / 下拉
                HStack(spacing: 2) {
                    Button {
                        navigateHistory(delta: -1)
                    } label: {
                        Image(systemName: "chevron.backward")
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canGoBack)
                    .help("后退")

                    Button {
                        navigateHistory(delta: 1)
                    } label: {
                        Image(systemName: "chevron.forward")
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canGoForward)
                    .help("前进")

                    Button {
                        showHistoryPopover = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(history.isEmpty)
                    .help("查询历史")
                    .popover(isPresented: $showHistoryPopover) {
                        historyPopover
                    }
                }

                // 搜索框
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(appState.theme.secondaryText)
                    TextField(
                        searchMode == .title ? "输入词头查询（支持大小写变体）..." : "输入全文关键词搜索...",
                        text: $queryText
                    )
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit {
                        performSearch(queryText, pushHistory: true)
                    }
                    .onChange(of: queryText) { _, newValue in
                        if searchMode == .title {
                            updateTitleSuggestions(for: newValue)
                        }
                    }

                    if !queryText.isEmpty {
                        Button {
                            queryText = ""
                            wordGroups = []
                            selectedGroupIndex = 0
                            selectedSourceIndex = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(appState.theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(appState.theme.borderColor))

                // 词头 / 全文双模式切换
                Picker("搜索模式", selection: $searchMode) {
                    ForEach(DictSearchMode.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 108)
                .onChange(of: searchMode) { _, _ in
                    persistDictState()
                    let trimmed = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        performSearch(trimmed, pushHistory: false)
                    }
                }

                Button("查询") {
                    performSearch(queryText, pushHistory: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sourceEntries.isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(appState.theme.surfaceBackground)
    }

    private var inPageFindBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
            TextField("页内查找关键词...", text: $inPageFindQuery)
                .textFieldStyle(.plain)
                .font(.callout)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit {
                    triggerInPageFind(direction: 1)
                }
                .onChange(of: inPageFindQuery) { _, _ in
                    triggerInPageFind(direction: 0)
                }

            if !inPageFindQuery.isEmpty {
                Text(inPageMatchTotal > 0 ? "\(inPageMatchCurrent)/\(inPageMatchTotal)" : "0/0")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(appState.theme.secondaryText)
            }

            Button {
                triggerInPageFind(direction: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(inPageMatchTotal == 0)

            Button {
                triggerInPageFind(direction: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(inPageMatchTotal == 0)

            Button {
                showInPageFind = false
                inPageFindQuery = ""
                triggerInPageFind(direction: 0)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(appState.theme.elevatedBackground)
    }

    // MARK: - Main Content Body

    @ViewBuilder
    private var contentBody: some View {
        if sourceEntries.isEmpty {
            emptyCatalogGuide
        } else if activeWord.isEmpty && wordGroups.isEmpty {
            idleSearchGuide
        } else {
            GeometryReader { geo in
                let isWide = geo.size.width >= 640
                HStack(spacing: 0) {
                    if isWide && showSidebarCandidates && !wordGroups.isEmpty {
                        candidateListSidebar
                            .frame(width: 220)
                        Divider()
                    }
                    VStack(spacing: 0) {
                        if !isWide && !wordGroups.isEmpty {
                            compactCandidateStrip
                            Divider()
                        }
                        if let activeGroup, activeGroup.entries.count > 1 {
                            sourceSwitchStrip(group: activeGroup)
                            Divider()
                        }
                        articleArea
                    }
                }
            }
        }
    }

    private var candidateListSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text(searchMode == .title ? "候选词 (\(wordGroups.count))" : "全文命中 (\(wordGroups.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.theme.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(appState.theme.surfaceBackground)
            Divider()

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(Array(wordGroups.enumerated()), id: \.element.id) { idx, group in
                        let isSelected = idx == selectedGroupIndex
                        Button {
                            selectWordGroup(at: idx, pushHistory: true)
                        } label: {
                            HStack(spacing: 6) {
                                Text(group.headword)
                                    .font(.callout.weight(isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? appState.theme.accentText : appState.theme.primaryText)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if group.entries.count > 1 {
                                    Text("\(group.entries.count)")
                                        .font(.caption2.monospacedDigit())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(appState.theme.accentBg, in: Capsule())
                                        .foregroundStyle(appState.theme.accentText)
                                } else if let first = group.entries.first {
                                    Text(first.kind.label)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(appState.theme.secondaryText)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                isSelected ? appState.theme.accentBg : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            .background(appState.theme.surfaceBackground)
        }
    }

    private var compactCandidateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(wordGroups.prefix(24).enumerated()), id: \.element.id) { idx, group in
                    let isSelected = idx == selectedGroupIndex
                    Button {
                        selectWordGroup(at: idx, pushHistory: true)
                    } label: {
                        HStack(spacing: 4) {
                            Text(group.headword)
                                .font(.caption.weight(.medium))
                            if group.entries.count > 1 {
                                Text("(\(group.entries.count))")
                                    .font(.caption2)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? appState.theme.accent : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? appState.theme.onAccent : appState.theme.primaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(appState.theme.surfaceBackground)
    }

    private func sourceSwitchStrip(group: DictWordGroup) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    selectedSourceIndex = nil
                    loadSectionsForGroup(group, sourceIndex: nil)
                } label: {
                    Text("全部来源 (\(group.entries.count))")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            selectedSourceIndex == nil ? appState.theme.accentBg : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(selectedSourceIndex == nil ? appState.theme.accentText : appState.theme.primaryText)
                        .overlay(
                            Capsule().stroke(selectedSourceIndex == nil ? appState.theme.accent : appState.theme.borderColor)
                        )
                }
                .buttonStyle(.plain)

                ForEach(Array(group.entries.enumerated()), id: \.element.id) { idx, entry in
                    let isSelected = selectedSourceIndex == idx
                    Button {
                        selectedSourceIndex = idx
                        loadSectionsForGroup(group, sourceIndex: idx)
                    } label: {
                        HStack(spacing: 4) {
                            Text(entry.dictTitle)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(entry.kind.label)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(appState.theme.secondaryText)
                            if !entry.isLatest {
                                Text("旧版")
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(Color.orange)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            isSelected ? appState.theme.accentBg : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? appState.theme.accentText : appState.theme.primaryText)
                        .overlay(
                            Capsule().stroke(isSelected ? appState.theme.accent : appState.theme.borderColor)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(appState.theme.surfaceBackground)
    }

    @ViewBuilder
    private var articleArea: some View {
        if let err = articleError {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 36))
                    .foregroundStyle(Color.orange)
                Text("读取词条失败")
                    .font(.headline)
                    .foregroundStyle(appState.theme.primaryText)
                Text(err)
                    .font(.callout)
                    .foregroundStyle(appState.theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if sections.isEmpty {
            notFoundGuide
        } else {
            let docHTML = DictHTMLBuilder.buildDocument(
                query: activeWord,
                sections: sections,
                sources: sourceEntries,
                theme: appState.theme,
                fontDelta: fontDelta
            )
            let renderKey = [
                "\(catalogRevision)",
                appState.theme.isDark ? "D" : "L",
                appState.theme.isPaper ? "P" : "N",
                String(format: "%.1f", fontDelta),
                activeWord,
                sections.map(\.id).joined(separator: ",")
            ].joined(separator: "|")

            ZStack(alignment: .bottom) {
                DictArticleWebView(
                    html: docHTML,
                    renderKey: renderKey,
                    dictController: appState.dictController,
                    sections: sections,
                    theme: appState.theme,
                    findQuery: showInPageFind ? inPageFindQuery : "",
                    findToken: inPageFindToken,
                    findDirection: inPageFindDirection,
                    onLookupEntry: { targetWord in
                        queryText = targetWord
                        performSearch(targetWord, pushHistory: true)
                    },
                    onOpenZimLink: { dictId, rawPath, basePath in
                        openZimRelativeLink(dictId: dictId, rawPath: rawPath, basePath: basePath)
                    },
                    onPlaySound: { dictId, path, basePath in
                        playSoundResource(dictId: dictId, path: path, basePath: basePath)
                    },
                    onSelectionChanged: { text in
                        selectedWebText = text
                    },
                    onFindMatchUpdated: { current, total in
                        inPageMatchCurrent = current
                        inPageMatchTotal = total
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !selectedWebText.isEmpty {
                    selectionActionBar
                        .padding(.bottom, 12)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    private var selectionActionBar: some View {
        HStack(spacing: 8) {
            Text(selectedWebText)
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
                .lineLimit(1)
                .frame(maxWidth: 160, alignment: .leading)

            Button {
                let word = selectedWebText
                selectedWebText = ""
                queryText = word
                performSearch(word, pushHistory: true)
            } label: {
                Label("查词", systemImage: "magnifyingglass")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)

            Button {
                UIPasteboard.general.string = selectedWebText
                appState.showToast("已复制选中文本")
                selectedWebText = ""
            } label: {
                Label("复制", systemImage: "doc.on.doc")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                let text = selectedWebText
                selectedWebText = ""
                if let onInsertToNotes {
                    onInsertToNotes(text)
                } else {
                    let quote = "> \(text)\n\n（摘自离线词典：\(activeWord)）"
                    _ = appState.workspaceRepo.createNote(title: "词典摘录：\(activeWord)", contentMd: quote)
                    appState.showToast("已写入新笔记")
                }
            } label: {
                Label("入笔记", systemImage: "note.text.badge.plus")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                let text = selectedWebText
                selectedWebText = ""
                if let onAskChat {
                    onAskChat(text)
                } else {
                    UIPasteboard.general.string = text
                    appState.showToast("已复制选文，可粘贴到对话中提问")
                }
            } label: {
                Label("问对话", systemImage: "bubble.left.and.bubble.right")
                    .font(.caption)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                selectedWebText = ""
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(appState.theme.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.14), radius: 8, y: 3)
    }

    // MARK: - Popovers & Guides

    private var scopeFilterPopover: some View {
        let q = scopeSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filteredBooks = sourceEntries.filter { entry in
            guard !q.isEmpty else { return true }
            if entry.title.lowercased().contains(q) { return true }
            if entry.id.lowercased().contains(q) { return true }
            if entry.versionDate.lowercased().contains(q) { return true }
            if q.contains("旧") && entry.isLegacy { return true }
            if q.contains("mdx") && entry.kind == .mdx { return true }
            if q.contains("zim") && entry.kind == .zim { return true }
            return false
        }

        return VStack(alignment: .leading, spacing: 10) {
            Text("词典范围筛选")
                .font(.headline)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("按名称、文件名、版本或「旧版」过滤...", text: $scopeSearchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !scopeSearchText.isEmpty {
                    Button { scopeSearchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    scopeRow(title: "全部词典 (\(sourceEntries.count))", subtitle: "合并检索 MDX 与 ZIM", isSelected: scope == .all) {
                        applyScope(.all)
                    }
                    scopeRow(
                        title: "仅 MDX 词典 (\(sourceEntries.filter { $0.kind == .mdx }.count))",
                        subtitle: "传统 MDict 词典",
                        isSelected: scope == .mdx
                    ) {
                        applyScope(.mdx)
                    }
                    scopeRow(
                        title: "仅 ZIM 百科 (\(sourceEntries.filter { $0.kind == .zim }.count))",
                        subtitle: "openZIM 百科与技术文档",
                        isSelected: scope == .zim
                    ) {
                        applyScope(.zim)
                    }

                    if !filteredBooks.isEmpty {
                        Divider().padding(.vertical, 4)
                        ForEach(filteredBooks) { book in
                            let sub = [
                                book.kind.label,
                                "\(book.entryCount) 条",
                                book.versionDate.isEmpty ? nil : book.versionDate,
                                book.isLegacy ? "旧版" : nil
                            ].compactMap { $0 }.joined(separator: " · ")
                            scopeRow(
                                title: book.title,
                                subtitle: sub,
                                isSelected: scope == .book(book.id),
                                isLegacy: book.isLegacy
                            ) {
                                applyScope(.book(book.id))
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
        }
        .padding(14)
        .frame(minWidth: 320, maxWidth: 380)
    }

    private func scopeRow(
        title: String,
        subtitle: String,
        isSelected: Bool,
        isLegacy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isLegacy {
                            Text("旧版")
                                .font(.system(size: 9, weight: .semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.orange)
                        }
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(appState.theme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? appState.theme.accentBg : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private var historyPopover: some View {
        let q = historySearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let indexed = Array(history.enumerated()).reversed().filter { _, word in
            q.isEmpty || word.lowercased().contains(q)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("查询历史 (\(history.count))")
                    .font(.headline)
                Spacer()
                if !history.isEmpty {
                    Button("清空", role: .destructive) {
                        history = []
                        historyPosition = nil
                        persistDictState()
                        showHistoryPopover = false
                    }
                    .font(.caption)
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索历史词条...", text: $historySearchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(indexed, id: \.offset) { idx, word in
                        let isCurrent = historyPosition == idx
                        Button {
                            historyPosition = idx
                            queryText = word
                            performSearch(word, pushHistory: false)
                            persistDictState()
                            showHistoryPopover = false
                        } label: {
                            HStack {
                                Text(word)
                                    .font(.callout.weight(isCurrent ? .semibold : .regular))
                                    .foregroundStyle(isCurrent ? appState.theme.accentText : .primary)
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(appState.theme.accent)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(isCurrent ? appState.theme.accentBg : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(14)
        .frame(minWidth: 260, maxWidth: 320)
    }

    private var emptyCatalogGuide: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 48))
                    .foregroundStyle(appState.theme.accent)

                Text("尚未安装离线词典")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)

                VStack(alignment: .leading, spacing: 10) {
                    Text("支持 MDict（.mdx / .mdd）与 openZIM（.zim）离线词典与百科：")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(appState.theme.primaryText)

                    Label(
                        "点击「导入词典」，直接从系统「文件」选择 .mdx、配套 .mdd 或 .zim 文件。",
                        systemImage: "1.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(appState.theme.secondaryText)

                    Label(
                        "或将词典放入「我的 iPad → Mud → dict/」目录后点击「重新扫描」。",
                        systemImage: "2.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(appState.theme.secondaryText)
                }
                .padding(16)
                .frame(maxWidth: 500, alignment: .leading)
                .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.borderColor))

                HStack(spacing: 12) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入 .mdx / .mdd / .zim", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        reloadCatalogAndRefresh()
                    } label: {
                        Label("重新扫描目录", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 52)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private var idleSearchGuide: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 40))
                .foregroundStyle(appState.theme.secondaryText)
            Text("输入词头或关键词开始查询")
                .font(.headline)
                .foregroundStyle(appState.theme.primaryText)
            Text("已就绪 \(sourceEntries.count) 本离线词典（MDX \(sourceEntries.filter { $0.kind == .mdx }.count) · ZIM \(sourceEntries.filter { $0.kind == .zim }.count)），全部离线完成。")
                .font(.callout)
                .foregroundStyle(appState.theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notFoundGuide: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(appState.theme.secondaryText)
            Text("未在当前范围中查到「\(activeWord)」")
                .font(.headline)
                .foregroundStyle(appState.theme.primaryText)
            Text("可切换「全部词典」范围、尝试「全文」模式或从左侧候选列表选择相近词条。")
                .font(.callout)
                .foregroundStyle(appState.theme.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Computed Helpers

    private var sourceEntries: [DictSourceEntry] {
        _ = catalogRevision
        return appState.dictController.sources
    }

    private var failedFiles: [DictFailedFile] {
        _ = catalogRevision
        return appState.dictController.failedFiles
    }

    private var activeGroup: DictWordGroup? {
        guard selectedGroupIndex >= 0 && selectedGroupIndex < wordGroups.count else { return nil }
        return wordGroups[selectedGroupIndex]
    }

    private var scopeDisplayTitle: String {
        switch scope {
        case .all: return "全部词典"
        case .mdx: return "MDX 词典"
        case .zim: return "ZIM 百科"
        case .book(let id):
            return sourceEntries.first(where: { $0.id == id })?.title ?? id
        }
    }

    private var canGoBack: Bool {
        guard let pos = historyPosition else { return false }
        return pos > 0
    }

    private var canGoForward: Bool {
        guard let pos = historyPosition else { return false }
        return pos >= 0 && pos < history.count - 1
    }

    // MARK: - Core Actions

    private func restoreStateIfNeeded() {
        guard !didRestoreState else { return }
        didRestoreState = true
        let saved = appState.workspaceRepo.loadDictState()
        fontDelta = min(max(saved.fontDelta, -4), 12)
        searchMode = saved.mode == "fulltext" ? .fulltext : .title
        let savedBookId = appState.workspaceRepo.getSettingRaw("mud.dictBookId")
            .map(MudJSON.decodeSettingString)
        let availableIds = Set(sourceEntries.map(\.id))
        scope = DictScope.from(scopeKey: saved.scope, bookId: savedBookId, availableIds: availableIds)
        history = saved.history
        historyPosition = saved.position
        if !saved.current.isEmpty {
            activeWord = saved.current
        }
    }

    private func persistDictState() {
        let state = DictState(
            fontDelta: min(max(fontDelta, -4), 12),
            mode: searchMode.rawValue,
            scope: scope.persistedScopeKey,
            current: activeWord,
            history: Array(history.suffix(50)),
            position: historyPosition
        )
        appState.workspaceRepo.saveDictState(state)
        if let bookId = scope.selectedBookId {
            appState.workspaceRepo.setSettingRaw("mud.dictBookId", value: bookId)
        } else {
            appState.workspaceRepo.deleteSetting("mud.dictBookId")
        }
    }

    private func applyScope(_ next: DictScope) {
        scope = next
        showScopePopover = false
        persistDictState()
        let q = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            performSearch(q, pushHistory: false)
        } else if !activeWord.isEmpty {
            performSearch(activeWord, pushHistory: false)
        }
    }

    private func adjustFontDelta(_ step: Double) {
        fontDelta = min(max(fontDelta + step, -4), 12)
        persistDictState()
    }

    private func updateTitleSuggestions(for prefix: String) {
        let trimmed = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sourceEntries.isEmpty else {
            wordGroups = []
            return
        }
        wordGroups = appState.dictController.searchGrouped(
            query: trimmed,
            scope: scope,
            mode: .title,
            limit: 40
        )
        if selectedGroupIndex >= wordGroups.count {
            selectedGroupIndex = 0
        }
    }

    private func performSearch(_ raw: String, pushHistory: Bool) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        if pushHistory {
            recordHistory(clean)
        }
        activeWord = clean
        articleError = nil
        selectedWebText = ""

        let groups = appState.dictController.searchGrouped(
            query: clean,
            scope: scope,
            mode: searchMode,
            limit: 40
        )
        wordGroups = groups
        selectedSourceIndex = nil

        if let exactIdx = groups.firstIndex(where: { $0.headword.lowercased() == clean.lowercased() }) {
            selectedGroupIndex = exactIdx
            loadSectionsForGroup(groups[exactIdx], sourceIndex: nil)
        } else if let first = groups.first {
            selectedGroupIndex = 0
            loadSectionsForGroup(first, sourceIndex: nil)
        } else {
            selectedGroupIndex = 0
            sections = appState.dictController.lookup(word: clean, scope: scope)
        }
        persistDictState()
    }

    private func selectWordGroup(at index: Int, pushHistory: Bool) {
        guard index >= 0 && index < wordGroups.count else { return }
        selectedGroupIndex = index
        selectedSourceIndex = nil
        let group = wordGroups[index]
        activeWord = group.headword
        queryText = group.headword
        if pushHistory {
            recordHistory(group.headword)
        }
        loadSectionsForGroup(group, sourceIndex: nil)
        persistDictState()
    }

    private func loadSectionsForGroup(_ group: DictWordGroup, sourceIndex: Int?) {
        articleError = nil
        let targets: [DictEntryRef]
        if let idx = sourceIndex, idx >= 0 && idx < group.entries.count {
            targets = [group.entries[idx]]
        } else {
            targets = group.entries
        }
        var loaded: [DictArticleSection] = []
        var firstErr: String?
        for ref in targets {
            switch appState.dictController.loadArticle(entry: ref) {
            case .success(let sec):
                loaded.append(sec)
            case .failure(let err):
                if firstErr == nil { firstErr = err.localizedDescription }
            }
        }
        sections = loaded
        if loaded.isEmpty {
            articleError = firstErr
        }
    }

    private func openZimRelativeLink(dictId: String, rawPath: String, basePath: String) {
        switch appState.dictController.lookupZimEntry(dictId: dictId, rawPath: rawPath, basePath: basePath) {
        case .success(let sec):
            recordHistory(sec.headword)
            activeWord = sec.headword
            queryText = sec.headword
            sections = [sec]
            articleError = nil
            persistDictState()
        case .failure(let err):
            appState.showToast("无法打开链接：\(err.localizedDescription)", isError: true)
        }
    }

    private func playSoundResource(dictId: String, path: String, basePath: String) {
        let cleaned = path.replacingOccurrences(of: "sound://", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let res = appState.dictController.lookupResource(dictId: dictId, path: cleaned, basePath: basePath) else {
            appState.showToast("未找到音频资源：\(cleaned)", isError: true)
            return
        }
        do {
            try audioPlayer.play(data: res.data)
        } catch {
            appState.showToast("音频播放失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func recordHistory(_ word: String) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let pos = historyPosition, pos >= 0 && pos < history.count {
            if history[pos].lowercased() == clean.lowercased() {
                return
            }
            if pos < history.count - 1 {
                history = Array(history[...pos])
            }
        }
        history.append(clean)
        if history.count > 50 {
            history.removeFirst(history.count - 50)
        }
        historyPosition = history.count - 1
    }

    private func navigateHistory(delta: Int) {
        guard let pos = historyPosition else { return }
        let next = pos + delta
        guard next >= 0 && next < history.count else { return }
        historyPosition = next
        let word = history[next]
        queryText = word
        performSearch(word, pushHistory: false)
        persistDictState()
    }

    private func triggerInPageFind(direction: Int) {
        inPageFindDirection = direction
        inPageFindToken += 1
    }

    private func copyCurrentArticlePlainText() {
        let combined = sections.map { sec in
            "【\(sec.dictTitle)】\(sec.headword)\n\(DictHTMLBuilder.stripHTML(sec.html))"
        }.joined(separator: "\n\n")
        UIPasteboard.general.string = combined
        appState.showToast("已复制词条释义")
    }

    private func reloadCatalogAndRefresh() {
        appState.dictController.reloadCatalog()
        catalogRevision += 1
        if !activeWord.isEmpty {
            performSearch(activeWord, pushHistory: false)
        }
        appState.showToast("已扫描词典：加载 \(appState.dictController.sources.count) 本，失败 \(appState.dictController.failedFiles.count) 个")
    }

    private func deleteDictSource(_ dictId: String) {
        do {
            try appState.dictController.deleteSource(dictId: dictId)
            if scope == .book(dictId) {
                scope = .all
            }
            catalogRevision += 1
            if !activeWord.isEmpty {
                performSearch(activeWord, pushHistory: false)
            }
            persistDictState()
            appState.showToast("已删除词典 \(dictId)")
        } catch {
            appState.showToast("删除词典失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func deleteFailedDictFile(_ failed: DictFailedFile) {
        do {
            try appState.dictController.deleteFailedFile(failed)
            catalogRevision += 1
            appState.showToast("已移除失败文件 \(failed.filename)")
        } catch {
            appState.showToast("移除失败：\(error.localizedDescription)", isError: true)
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var imported = 0
            var skipped = 0
            for url in urls {
                let ext = url.pathExtension.lowercased()
                guard ext == "mdx" || ext == "mdd" || ext == "zim" else {
                    skipped += 1
                    continue
                }
                if (try? appState.dictController.importDictFile(from: url)) != nil {
                    imported += 1
                }
            }
            catalogRevision += 1
            if !activeWord.isEmpty {
                performSearch(activeWord, pushHistory: false)
            } else if !queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                performSearch(queryText, pushHistory: false)
            }
            if imported > 0 {
                let suffix = skipped > 0 ? "（已忽略 \(skipped) 个不支持文件）" : ""
                appState.showToast("已导入 \(imported) 个词典文件\(suffix)")
            } else if skipped > 0 {
                appState.showToast("仅支持导入 .mdx / .mdd / .zim 离线词典文件")
            }
        case .failure(let err):
            appState.showToast("导入词典失败：\(err.localizedDescription)", isError: true)
        }
    }
}

// MARK: - Audio Player

private final class DictAudioPlayer: ObservableObject {
    private var player: AVAudioPlayer?

    func play(data: Data) throws {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        let next = try AVAudioPlayer(data: data)
        next.prepareToPlay()
        next.play()
        player = next
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

// MARK: - Dictionary Management Sheet

private struct DictManagementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let sources: [DictSourceEntry]
    let failedFiles: [DictFailedFile]
    let onImport: () -> Void
    let onReload: () -> Void
    let onDeleteSource: (String) -> Void
    let onDeleteFailed: (DictFailedFile) -> Void

    @State private var confirmDeleteSourceId: String?

    var body: some View {
        NavigationStack {
            List {
                Section("已加载词典 (\(sources.count))") {
                    if sources.isEmpty {
                        Text("目录 Documents/dict/ 下暂无可用 .mdx 或 .zim 词典。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sources) { entry in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(entry.title)
                                            .font(.subheadline.weight(.semibold))
                                        Text(entry.kind.label)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(appState.theme.accentBg, in: Capsule())
                                            .foregroundStyle(appState.theme.accentText)
                                        if entry.isLegacy {
                                            Text("旧版")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.18), in: Capsule())
                                                .foregroundStyle(Color.orange)
                                        }
                                    }
                                    HStack(spacing: 8) {
                                        Text(entry.id)
                                        Text("\(entry.entryCount) 词条")
                                        if !entry.versionDate.isEmpty {
                                            Text("版本 \(entry.versionDate)")
                                        }
                                        if !entry.mddReaders.isEmpty {
                                            Text("\(entry.mddReaders.count) 资源包")
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    confirmDeleteSourceId = entry.id
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if !failedFiles.isEmpty {
                    Section("加载失败文件 (\(failedFiles.count))") {
                        ForEach(failedFiles) { item in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appState.theme.danger)
                                    Text(item.reason)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    onDeleteFailed(item)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .navigationTitle("词典管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        onReload()
                    } label: {
                        Label("刷新扫描", systemImage: "arrow.clockwise")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        onImport()
                    } label: {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
                    Button("完成") { dismiss() }
                }
            }
            .alert(
                "删除词典文件",
                isPresented: Binding(
                    get: { confirmDeleteSourceId != nil },
                    set: { if !$0 { confirmDeleteSourceId = nil } }
                )
            ) {
                Button("取消", role: .cancel) { confirmDeleteSourceId = nil }
                Button("删除", role: .destructive) {
                    if let id = confirmDeleteSourceId {
                        onDeleteSource(id)
                    }
                    confirmDeleteSourceId = nil
                }
            } message: {
                Text("确认从本地词典目录永久删除「\(confirmDeleteSourceId ?? "")」及其配套资源包？")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Offline Sandboxed WKWebView

private struct DictArticleWebView: UIViewRepresentable {
    let html: String
    let renderKey: String
    let dictController: DictController
    let sections: [DictArticleSection]
    let theme: MudTheme
    let findQuery: String
    let findToken: Int
    let findDirection: Int
    let onLookupEntry: (String) -> Void
    let onOpenZimLink: (String, String, String) -> Void
    let onPlaySound: (String, String, String) -> Void
    let onSelectionChanged: (String) -> Void
    let onFindMatchUpdated: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            dictController: dictController,
            onLookupEntry: onLookupEntry,
            onOpenZimLink: onOpenZimLink,
            onPlaySound: onPlaySound,
            onSelectionChanged: onSelectionChanged,
            onFindMatchUpdated: onFindMatchUpdated
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(context.coordinator.schemeHandler, forURLScheme: DictScheme.name)
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "mudSelection")
        ucc.add(context.coordinator, name: "mudFindResult")
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onLookupEntry = onLookupEntry
        context.coordinator.onOpenZimLink = onOpenZimLink
        context.coordinator.onPlaySound = onPlaySound
        context.coordinator.onSelectionChanged = onSelectionChanged
        context.coordinator.onFindMatchUpdated = onFindMatchUpdated
        context.coordinator.sections = sections
        context.coordinator.schemeHandler.basePathByDictId = Dictionary(
            sections.map { ($0.dictId, $0.basePath) },
            uniquingKeysWith: { first, _ in first }
        )

        webView.backgroundColor = UIColor(theme.bg)
        if context.coordinator.lastRenderKey != renderKey {
            context.coordinator.lastRenderKey = renderKey
            context.coordinator.lastFindToken = findToken
            webView.loadHTMLString(html, baseURL: DictScheme.baseURL)
        } else if context.coordinator.lastFindToken != findToken {
            context.coordinator.lastFindToken = findToken
            let escaped = MudJSON.quoteString(findQuery)
            let js = "window.__mudFind && window.__mudFind(\(escaped), \(findDirection));"
            webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let schemeHandler: DictURLSchemeHandler
        var sections: [DictArticleSection] = []
        var onLookupEntry: (String) -> Void
        var onOpenZimLink: (String, String, String) -> Void
        var onPlaySound: (String, String, String) -> Void
        var onSelectionChanged: (String) -> Void
        var onFindMatchUpdated: (Int, Int) -> Void
        var lastRenderKey: String = ""
        var lastFindToken: Int = -1

        init(
            dictController: DictController,
            onLookupEntry: @escaping (String) -> Void,
            onOpenZimLink: @escaping (String, String, String) -> Void,
            onPlaySound: @escaping (String, String, String) -> Void,
            onSelectionChanged: @escaping (String) -> Void,
            onFindMatchUpdated: @escaping (Int, Int) -> Void
        ) {
            self.schemeHandler = DictURLSchemeHandler(dictController: dictController)
            self.onLookupEntry = onLookupEntry
            self.onOpenZimLink = onOpenZimLink
            self.onPlaySound = onPlaySound
            self.onSelectionChanged = onSelectionChanged
            self.onFindMatchUpdated = onFindMatchUpdated
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "mudSelection", let text = message.body as? String {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { [weak self] in
                    self?.onSelectionChanged(clean)
                }
            } else if message.name == "mudFindResult", let dict = message.body as? [String: Any] {
                let current = (dict["current"] as? NSNumber)?.intValue ?? 0
                let total = (dict["total"] as? NSNumber)?.intValue ?? 0
                DispatchQueue.main.async { [weak self] in
                    self?.onFindMatchUpdated(current, total)
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            let scheme = (url.scheme ?? "").lowercased()
            let ext = url.pathExtension.lowercased()

            // 允许初始离线 HTML 加载与文档内部锚点
            if scheme == "about" {
                decisionHandler(.allow)
                return
            }

            // 音频拦截：sound:// 或指向 .mp3/.wav/.spx/.ogg/.m4a 的链接
            if scheme == "sound" || ["mp3", "wav", "spx", "ogg", "m4a"].contains(ext) {
                let activeSection = sections.first
                if let sec = activeSection {
                    let raw = scheme == "sound" ? url.absoluteString : url.path
                    DispatchQueue.main.async { [weak self] in
                        self?.onPlaySound(sec.dictId, raw, sec.basePath)
                    }
                }
                decisionHandler(.cancel)
                return
            }

            // 词典内部词条跳转 entry://word
            if scheme == "entry" {
                if let targetWord = DictScheme.extractEntryWord(from: url) {
                    DispatchQueue.main.async { [weak self] in
                        self?.onLookupEntry(targetWord)
                    }
                }
                decisionHandler(.cancel)
                return
            }

            if scheme == DictScheme.name {
                if navigationAction.navigationType == .other && url.host == DictScheme.localHost {
                    decisionHandler(.allow)
                    return
                }
                if url.host == DictScheme.localHost && url.fragment != nil {
                    decisionHandler(.allow)
                    return
                }
                // ZIM 内部相对链接跳转
                if navigationAction.navigationType == .linkActivated,
                   let zimSec = sections.first(where: { $0.kind == .zim }) {
                    let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !rawPath.isEmpty {
                        DispatchQueue.main.async { [weak self] in
                            self?.onOpenZimLink(zimSec.dictId, rawPath, zimSec.basePath)
                        }
                    }
                }
                decisionHandler(.cancel)
                return
            }

            // 拦截一切外链与未知协议（禁止外网访问）
            decisionHandler(.cancel)
        }
    }
}

// MARK: - Custom URL Scheme Handler (muddict://<dictId>/<path>)

private enum DictScheme {
    static let name = "muddict"
    static let localHost = "local"
    static let baseURL = URL(string: "muddict://local/")!

    private static let hostAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._")
        return set
    }()

    static func hostToken(for dictId: String, index: Int) -> String {
        let encoded = dictId.addingPercentEncoding(withAllowedCharacters: hostAllowed) ?? ""
        if !encoded.isEmpty, URL(string: "\(name)://\(encoded)/probe") != nil {
            return encoded
        }
        return "dict-\(index)"
    }

    static func encodeResourcePath(_ rawPath: String) -> String {
        var cleaned = rawPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "/")
        if cleaned.lowercased().hasPrefix("file://") {
            cleaned = String(cleaned.dropFirst(7))
        }
        while cleaned.hasPrefix("./") {
            cleaned = String(cleaned.dropFirst(2))
        }
        while cleaned.hasPrefix("/") {
            cleaned = String(cleaned.dropFirst(1))
        }
        let segments = cleaned.split(separator: "/", omittingEmptySubsequences: false).map { seg -> String in
            let s = String(seg)
            let decoded = s.removingPercentEncoding ?? s
            return decoded.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? decoded
        }
        return segments.joined(separator: "/")
    }

    static func extractEntryWord(from url: URL) -> String? {
        let raw = url.absoluteString
        guard raw.lowercased().hasPrefix("entry://") else { return nil }
        var rest = String(raw.dropFirst("entry://".count))
        if let hashIdx = rest.firstIndex(of: "#") {
            rest = String(rest[..<hashIdx])
        }
        if let qIdx = rest.firstIndex(of: "?") {
            rest = String(rest[..<qIdx])
        }
        while rest.hasPrefix("/") {
            rest = String(rest.dropFirst())
        }
        let decoded = (rest.removingPercentEncoding ?? rest)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }
}

private final class DictURLSchemeHandler: NSObject, WKURLSchemeHandler {
    private let dictController: DictController
    var basePathByDictId: [String: String] = [:]

    init(dictController: DictController) {
        self.dictController = dictController
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let parsed = parseRequest(url: url),
              let dictId = resolveDictId(hostToken: parsed.hostToken) else {
            failNotFound(urlSchemeTask)
            return
        }

        let basePath = basePathByDictId[dictId] ?? ""
        let candidates = buildPathCandidates(parsed.resourcePath)
        for path in candidates {
            if let resource = dictController.lookupResource(dictId: dictId, path: path, basePath: basePath) {
                let textEnc: String? = (resource.mime.hasPrefix("text/") || resource.mime.contains("javascript")) ? "utf-8" : nil
                let response = URLResponse(
                    url: url,
                    mimeType: resource.mime,
                    expectedContentLength: resource.data.count,
                    textEncodingName: textEnc
                )
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(resource.data)
                urlSchemeTask.didFinish()
                return
            }
        }
        failNotFound(urlSchemeTask)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func parseRequest(url: URL) -> (hostToken: String, resourcePath: String)? {
        let abs = url.absoluteString
        let prefix = "\(DictScheme.name)://"
        guard abs.lowercased().hasPrefix(prefix) else { return nil }
        let remainder = String(abs.dropFirst(prefix.count))
        guard let slashIdx = remainder.firstIndex(of: "/") else { return nil }
        let hostToken = String(remainder[..<slashIdx])
        var pathPart = String(remainder[remainder.index(after: slashIdx)...])
        if let hashIdx = pathPart.firstIndex(of: "#") {
            pathPart = String(pathPart[..<hashIdx])
        }
        if let qIdx = pathPart.firstIndex(of: "?") {
            pathPart = String(pathPart[..<qIdx])
        }
        let decodedPath = pathPart.removingPercentEncoding ?? pathPart
        guard !hostToken.isEmpty, !decodedPath.isEmpty else { return nil }
        return (hostToken, decodedPath)
    }

    private func resolveDictId(hostToken: String) -> String? {
        let sources = dictController.sources
        let decoded = hostToken.removingPercentEncoding ?? hostToken
        if let exact = sources.first(where: { $0.id == decoded }) {
            return exact.id
        }
        if let ci = sources.first(where: { $0.id.lowercased() == decoded.lowercased() }) {
            return ci.id
        }
        if decoded.hasPrefix("dict-"),
           let idx = Int(decoded.dropFirst(5)),
           idx >= 0 && idx < sources.count {
            return sources[idx].id
        }
        return nil
    }

    private func buildPathCandidates(_ rawPath: String) -> [String] {
        var list: [String] = [rawPath]
        let trimmed = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        if trimmed != rawPath { list.append(trimmed) }
        if let last = trimmed.split(separator: "/").last.map(String.init), last != trimmed {
            list.append(last)
        }
        return list
    }

    private func failNotFound(_ task: WKURLSchemeTask) {
        task.didFailWithError(NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorFileDoesNotExist,
            userInfo: [NSLocalizedDescriptionKey: "未找到词典离线资源"]
        ))
    }
}

// MARK: - HTML Builder, Dark/Paper Override CSS & In-Page Find Script

public enum DictHTMLBuilder {
    private static let srcRegex = try? NSRegularExpression(
        pattern: #"(?i)(\bsrc\s*=\s*)(["'])([^"']+)(\2)"#
    )
    private static let linkHrefRegex = try? NSRegularExpression(
        pattern: #"(?i)(<link\b[^>]*\bhref\s*=\s*)(["'])([^"']+)(\2)"#
    )
    private static let cssUrlRegex = try? NSRegularExpression(
        pattern: #"(?i)url\(\s*(["']?)([^)"']+)\1\s*\)"#
    )
    private static let tagStripRegex = try? NSRegularExpression(
        pattern: #"<[^>]+>"#
    )

    public static func stripHTML(_ html: String) -> String {
        let range = NSRange(html.startIndex..., in: html)
        let stripped = tagStripRegex?.stringByReplacingMatches(in: html, range: range, withTemplate: " ") ?? html
        return stripped
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func buildDocument(
        query: String,
        sections: [DictArticleSection],
        sources: [DictSourceEntry],
        theme: MudTheme,
        fontDelta: Double
    ) -> String {
        let palette = paletteColors(for: theme)
        let fontSize = max(12, min(28, 16 + fontDelta))
        var blocks: [String] = []
        blocks.reserveCapacity(sections.count)

        for section in sections {
            let idx = sources.firstIndex(where: { $0.id == section.dictId }) ?? 0
            let hostToken = DictScheme.hostToken(for: section.dictId, index: idx)
            let rewritten = rewriteResources(in: section.html, hostToken: hostToken)
            let kindTag = section.kind.label
            let header = """
            <div class="mud-dict-header">
              <span class="mud-dict-badge">\(escapeHTML(section.dictTitle)) · \(kindTag)</span>
              <span class="mud-dict-headword">\(escapeHTML(section.headword))</span>
            </div>
            """
            blocks.append("""
            <section class="mud-dict-section">
              \(header)
              <div class="mud-dict-body">\(rewritten)</div>
            </section>
            """)
        }

        // 深色 / 护眼纸色兜底覆盖，强力修正第三方词典写死的白底黑字
        let strongOverrideCSS: String
        if theme.isDark {
            strongOverrideCSS = """
            .mud-dict-body, .mud-dict-body * {
              background-color: transparent !important;
              border-color: var(--mud-border) !important;
            }
            .mud-dict-body, .mud-dict-body p, .mud-dict-body div, .mud-dict-body span,
            .mud-dict-body li, .mud-dict-body td, .mud-dict-body th, .mud-dict-body h1,
            .mud-dict-body h2, .mud-dict-body h3, .mud-dict-body h4 {
              color: var(--mud-fg) !important;
            }
            .mud-dict-body a, .mud-dict-body a * { color: var(--mud-accent) !important; }
            .mud-dict-body pre, .mud-dict-body code {
              background-color: rgba(255,255,255,0.07) !important;
              color: #e2e8f0 !important;
              border-radius: 5px;
            }
            .mud-dict-body img { filter: brightness(0.92); }
            """
        } else if theme.isPaper {
            strongOverrideCSS = """
            .mud-dict-body, .mud-dict-body table, .mud-dict-body div {
              background-color: transparent !important;
            }
            .mud-dict-body pre, .mud-dict-body code {
              background-color: rgba(42,39,35,0.06) !important;
              border-radius: 5px;
            }
            """
        } else {
            strongOverrideCSS = ""
        }

        let helperScript = """
        <script>
        (function() {
          var selTimer = null;
          document.addEventListener('selectionchange', function() {
            clearTimeout(selTimer);
            selTimer = setTimeout(function() {
              var s = window.getSelection ? String(window.getSelection().toString() || '').trim() : '';
              if (s.length > 200) s = s.slice(0, 200);
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mudSelection) {
                window.webkit.messageHandlers.mudSelection.postMessage(s);
              }
            }, 140);
          });

          var marks = [];
          var activeIdx = -1;
          function clearMarks() {
            for (var i = 0; i < marks.length; i++) {
              var m = marks[i];
              if (m.parentNode) {
                m.parentNode.replaceChild(document.createTextNode(m.textContent), m);
                m.parentNode.normalize();
              }
            }
            marks = [];
            activeIdx = -1;
          }
          function report(cur, tot) {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.mudFindResult) {
              window.webkit.messageHandlers.mudFindResult.postMessage({ current: cur, total: tot });
            }
          }
          function highlightAll(q) {
            clearMarks();
            if (!q) { report(0, 0); return; }
            var needle = q.toLowerCase();
            var root = document.querySelector('main') || document.body;
            var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
            var nodes = [];
            var n;
            while ((n = walker.nextNode())) {
              if (!n.nodeValue || !n.parentElement) continue;
              var tag = n.parentElement.tagName;
              if (tag === 'SCRIPT' || tag === 'STYLE') continue;
              if (n.nodeValue.toLowerCase().indexOf(needle) >= 0) nodes.push(n);
            }
            for (var i = 0; i < nodes.length; i++) {
              var node = nodes[i];
              var text = node.nodeValue;
              var lower = text.toLowerCase();
              var frag = document.createDocumentFragment();
              var last = 0;
              var pos = lower.indexOf(needle, last);
              while (pos >= 0) {
                if (pos > last) frag.appendChild(document.createTextNode(text.slice(last, pos)));
                var mark = document.createElement('mark');
                mark.className = 'mud-find-mark';
                mark.textContent = text.slice(pos, pos + needle.length);
                frag.appendChild(mark);
                marks.push(mark);
                last = pos + needle.length;
                pos = lower.indexOf(needle, last);
              }
              if (last < text.length) frag.appendChild(document.createTextNode(text.slice(last)));
              if (node.parentNode) node.parentNode.replaceChild(frag, node);
            }
            if (marks.length > 0) {
              activeIdx = 0;
              focusCurrent();
            } else {
              report(0, 0);
            }
          }
          function focusCurrent() {
            for (var i = 0; i < marks.length; i++) {
              marks[i].classList.toggle('mud-find-active', i === activeIdx);
            }
            if (activeIdx >= 0 && activeIdx < marks.length) {
              marks[activeIdx].scrollIntoView({ behavior: 'smooth', block: 'center' });
              report(activeIdx + 1, marks.length);
            } else {
              report(0, marks.length);
            }
          }
          var lastQ = '';
          window.__mudFind = function(q, dir) {
            q = (q || '').trim();
            if (!q) { lastQ = ''; clearMarks(); report(0, 0); return; }
            if (q !== lastQ || dir === 0) {
              lastQ = q;
              highlightAll(q);
              return;
            }
            if (marks.length === 0) { report(0, 0); return; }
            activeIdx = (activeIdx + (dir >= 0 ? 1 : -1) + marks.length) % marks.length;
            focusCurrent();
          };
        })();
        </script>
        """

        let csp = "default-src 'none'; style-src 'unsafe-inline' muddict:; img-src data: muddict:; font-src data: muddict:; script-src 'unsafe-inline' muddict:; media-src data: muddict:;"
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=2.5">
          <meta http-equiv="Content-Security-Policy" content="\(csp)">
          <title>\(escapeHTML(query))</title>
          <style>
            :root {
              color-scheme: \(palette.scheme);
              --mud-bg: \(palette.bg);
              --mud-card: \(palette.card);
              --mud-fg: \(palette.fg);
              --mud-muted: \(palette.muted);
              --mud-border: \(palette.border);
              --mud-accent: \(palette.accent);
            }
            * { box-sizing: border-box; }
            html, body {
              margin: 0;
              padding: 0;
              background: var(--mud-bg);
              color: var(--mud-fg);
              font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
              font-size: \(String(format: "%.1f", fontSize))px;
              line-height: 1.65;
              -webkit-text-size-adjust: 100%;
              word-break: break-word;
            }
            main {
              padding: 14px 16px 56px;
              max-width: 880px;
              margin: 0 auto;
            }
            .mud-dict-section {
              background: var(--mud-card);
              border: 1px solid var(--mud-border);
              border-radius: 12px;
              margin-bottom: 16px;
              overflow: hidden;
            }
            .mud-dict-header {
              display: flex;
              align-items: center;
              gap: 10px;
              padding: 10px 14px;
              border-bottom: 1px solid var(--mud-border);
              background: rgba(128, 128, 128, 0.06);
            }
            .mud-dict-badge {
              display: inline-block;
              font-size: 12px;
              font-weight: 600;
              padding: 2px 8px;
              border-radius: 999px;
              color: var(--mud-accent);
              background: rgba(56, 114, 184, 0.14);
              white-space: nowrap;
            }
            .mud-dict-headword {
              font-size: 15px;
              font-weight: 600;
              color: var(--mud-fg);
            }
            .mud-dict-body {
              padding: 14px 16px;
              overflow-x: auto;
            }
            .mud-dict-body img { max-width: 100%; height: auto; }
            .mud-dict-body a { color: var(--mud-accent); text-decoration: none; }
            .mud-dict-body hr { border: none; border-top: 1px solid var(--mud-border); margin: 12px 0; }
            .mud-dict-body table { border-collapse: collapse; max-width: 100%; }
            .mud-dict-body th, .mud-dict-body td { border: 1px solid var(--mud-border); padding: 4px 8px; }
            mark.mud-find-mark { background: rgba(250, 204, 21, 0.45); color: inherit; border-radius: 3px; padding: 0 1px; }
            mark.mud-find-active { background: rgba(249, 115, 22, 0.85); color: #ffffff !important; }
            \(strongOverrideCSS)
          </style>
        </head>
        <body>
          <main>\(blocks.joined(separator: "\n"))</main>
          \(helperScript)
        </body>
        </html>
        """
    }

    private struct Palette {
        let scheme: String
        let bg: String
        let card: String
        let fg: String
        let muted: String
        let border: String
        let accent: String
    }

    private static func paletteColors(for theme: MudTheme) -> Palette {
        if theme.isPaper && theme.isDark {
            return Palette(
                scheme: "dark",
                bg: "#1c1b19",
                card: "#262522",
                fg: "#ebe7e0",
                muted: "#a39d93",
                border: "#35332f",
                accent: "#8ab4f8"
            )
        }
        if theme.isDark {
            return Palette(
                scheme: "dark",
                bg: "#12141a",
                card: "#1b1e27",
                fg: "#e8eaed",
                muted: "#9aa3b5",
                border: "#2a2f3b",
                accent: "#7aa2f7"
            )
        }
        if theme.isPaper {
            return Palette(
                scheme: "light",
                bg: "#f5f0e6",
                card: "#fffcf5",
                fg: "#2a2723",
                muted: "#857e74",
                border: "#e6ddcc",
                accent: "#2f54eb"
            )
        }
        return Palette(
            scheme: "light",
            bg: "#f3f4f6",
            card: "#ffffff",
            fg: "#111827",
            muted: "#6b7280",
            border: "#e5e7eb",
            accent: "#2f54eb"
        )
    }

    private static func rewriteResources(in html: String, hostToken: String) -> String {
        var result = html
        if let srcRegex {
            result = replaceMatches(in: result, regex: srcRegex) { match, ns in
                let prefix = ns.substring(with: match.range(at: 1))
                let quote = ns.substring(with: match.range(at: 2))
                let raw = ns.substring(with: match.range(at: 3))
                guard shouldRewriteResource(raw) else { return nil }
                let encoded = DictScheme.encodeResourcePath(raw)
                return "\(prefix)\(quote)\(DictScheme.name)://\(hostToken)/\(encoded)\(quote)"
            }
        }
        if let linkHrefRegex {
            result = replaceMatches(in: result, regex: linkHrefRegex) { match, ns in
                let prefix = ns.substring(with: match.range(at: 1))
                let quote = ns.substring(with: match.range(at: 2))
                let raw = ns.substring(with: match.range(at: 3))
                guard shouldRewriteResource(raw) else { return nil }
                let encoded = DictScheme.encodeResourcePath(raw)
                return "\(prefix)\(quote)\(DictScheme.name)://\(hostToken)/\(encoded)\(quote)"
            }
        }
        if let cssUrlRegex {
            result = replaceMatches(in: result, regex: cssUrlRegex) { match, ns in
                let quote = ns.substring(with: match.range(at: 1))
                let raw = ns.substring(with: match.range(at: 2))
                guard shouldRewriteResource(raw) else { return nil }
                let encoded = DictScheme.encodeResourcePath(raw)
                return "url(\(quote)\(DictScheme.name)://\(hostToken)/\(encoded)\(quote))"
            }
        }
        return result
    }

    private static func shouldRewriteResource(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://")
            || lower.hasPrefix("data:") || lower.hasPrefix("entry://")
            || lower.hasPrefix("sound://") || lower.hasPrefix("javascript:")
            || lower.hasPrefix("#") || lower.hasPrefix("\(DictScheme.name)://") {
            return false
        }
        return true
    }

    private static func replaceMatches(
        in text: String,
        regex: NSRegularExpression,
        transform: (NSTextCheckingResult, NSString) -> String?
    ) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            if let replacement = transform(match, ns) {
                mutable.replaceCharacters(in: match.range, with: replacement)
            }
        }
        return mutable as String
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
