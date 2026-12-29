import SwiftUI
import UIKit
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var appState: AppState

    @State private var searchQuery: String = ""
    @State private var sortMode: SortMode = .recent
    @State private var ascending: Bool = false
    @State private var selectedTags: Set<String> = []
    @State private var filterUntaggedOnly: Bool = false
    @State private var hasLoadedUIState: Bool = false

    @State private var isSelecting: Bool = false
    @State private var selectedShas: Set<String> = []
    @State private var showImporter: Bool = false
    @State private var isDropTargeted: Bool = false

    @State private var editingTagDoc: LibraryDoc?
    @State private var editingDocTags: [String] = []
    @State private var newTagInput: String = ""

    @State private var showBatchTagSheet: Bool = false
    @State private var batchNewTagInput: String = ""

    @State private var renamingDoc: LibraryDoc?
    @State private var renameText: String = ""
    @State private var deletingDocs: [LibraryDoc] = []
    @State private var thumbnails: [String: UIImage] = [:]

    private static let uiStateKey = "mud.library.ui"

    private enum SortMode: String, CaseIterable {
        case recent = "最近阅读"
        case imported = "导入时间"
        case name = "文件名"
        case size = "文件大小"

        var storageKey: String {
            switch self {
            case .recent: return "recent"
            case .imported: return "imported"
            case .name: return "name"
            case .size: return "size"
            }
        }

        static func fromStorage(_ raw: String) -> SortMode {
            switch raw {
            case "imported": return .imported
            case "name": return .name
            case "size": return .size
            default: return .recent
            }
        }
    }

    private var untaggedCount: Int {
        appState.documents.filter { $0.tags.isEmpty }.count
    }

    private var tagDocCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for doc in appState.documents {
            for tag in Set(doc.tags) {
                counts[tag, default: 0] += 1
            }
        }
        return counts
    }

    private var filteredDocs: [LibraryDoc] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = appState.documents.filter { doc in
            if !q.isEmpty && !doc.title.lowercased().contains(q) && !doc.tags.contains(where: { $0.lowercased().contains(q) }) {
                return false
            }
            if filterUntaggedOnly {
                return doc.tags.isEmpty
            }
            if !selectedTags.isEmpty {
                let docTagSet = Set(doc.tags)
                if !selectedTags.isSubset(of: docTagSet) { return false }
            }
            return true
        }
        return base.sorted { a, b in
            let ordered: Bool
            switch sortMode {
            case .recent:
                let lhs = a.lastOpenedAt > 0 ? a.lastOpenedAt : a.importedAt
                let rhs = b.lastOpenedAt > 0 ? b.lastOpenedAt : b.importedAt
                ordered = lhs < rhs
            case .imported:
                ordered = a.importedAt < b.importedAt
            case .name:
                ordered = a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case .size:
                ordered = a.size < b.size
            }
            return ascending ? ordered : !ordered
        }
    }

    private var selectedDocs: [LibraryDoc] {
        appState.documents.filter { selectedShas.contains($0.sha256) }
    }

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerToolbar
                if !appState.documents.isEmpty || !appState.allTags.isEmpty {
                    tagFilterBar
                }
                if isSelecting {
                    selectionActionBar
                }
                Divider()
                documentGrid
            }
            .background(appState.theme.canvasBackground)
            .overlay {
                if isDropTargeted {
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(appState.theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                        .background(appState.theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        .overlay {
                            VStack(spacing: 10) {
                                Image(systemName: "arrow.down.doc.fill")
                                    .font(.system(size: 40))
                                    .foregroundStyle(appState.theme.accent)
                                Text("松手即可导入 PDF 或文件夹到书库")
                                    .font(.headline)
                                    .foregroundStyle(appState.theme.primaryText)
                            }
                            .padding(24)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .padding(16)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.pdf, .fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
            .navigationBarHidden(true)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.pdf, .folder],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                importURLs(urls)
            case .failure(let err):
                appState.showToast("导入失败：\(err.localizedDescription)", kind: "general", isError: true)
            }
        }
        .sheet(item: $editingTagDoc) { doc in
            tagEditorSheet(doc: doc)
        }
        .sheet(isPresented: $showBatchTagSheet) {
            batchTagManagerSheet
        }
        .alert("重命名文档", isPresented: Binding(
            get: { renamingDoc != nil },
            set: { if !$0 { renamingDoc = nil } }
        )) {
            TextField("输入新名称", text: $renameText)
            Button("取消", role: .cancel) { renamingDoc = nil }
            Button("确认") {
                if let doc = renamingDoc, !renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    _ = appState.libraryRepo.renameDocument(doc, newTitle: renameText)
                    appState.refreshLibrary()
                }
                renamingDoc = nil
            }
        }
        .alert("确认删除文档", isPresented: Binding(
            get: { !deletingDocs.isEmpty },
            set: { if !$0 { deletingDocs = [] } }
        )) {
            Button("取消", role: .cancel) { deletingDocs = [] }
            Button("删除文件", role: .destructive) {
                for doc in deletingDocs {
                    appState.libraryRepo.deleteDocument(doc)
                }
                selectedShas.removeAll()
                deletingDocs = []
                appState.refreshLibrary()
                appState.showToast("已移除文档（批注与笔记数据仍保留在 data.db 中）")
            }
        } message: {
            Text("将从书库移除所选 \(deletingDocs.count) 份 PDF 文件，不会清除对应的批注、笔记和历史对话。")
        }
        .onAppear {
            appState.refreshLibrary()
            if !hasLoadedUIState {
                loadPersistedUIState()
                hasLoadedUIState = true
            }
        }
        .onChange(of: searchQuery) { _, _ in persistUIStateIfReady() }
        .onChange(of: sortMode) { _, _ in persistUIStateIfReady() }
        .onChange(of: ascending) { _, _ in persistUIStateIfReady() }
        .onChange(of: selectedTags) { _, _ in persistUIStateIfReady() }
        .onChange(of: filterUntaggedOnly) { _, _ in persistUIStateIfReady() }
    }

    // MARK: - Header & Filter Bars

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "books.vertical.fill")
                    .font(.title3)
                    .foregroundStyle(appState.theme.accent)
                Text("Mud 书库")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Text("\(filteredDocs.count) / \(appState.documents.count) 份")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appState.theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(appState.theme.accentText)
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索书名或标签...", text: $searchQuery)
                    .textFieldStyle(.plain)
                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 280)
            .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))

            Menu {
                ForEach(SortMode.allCases, id: \.self) { mode in
                    Button {
                        if sortMode == mode {
                            ascending.toggle()
                        } else {
                            sortMode = mode
                            ascending = (mode == .name)
                        }
                    } label: {
                        HStack {
                            Text(mode.rawValue)
                            if sortMode == mode {
                                Image(systemName: ascending ? "arrow.up" : "arrow.down")
                            }
                        }
                    }
                }
            } label: {
                Label(sortMode.rawValue, systemImage: "arrow.up.arrow.down")
            }
            .buttonStyle(.bordered)

            Button {
                isSelecting.toggle()
                if !isSelecting { selectedShas.removeAll() }
            } label: {
                Label(isSelecting ? "完成" : "多选", systemImage: isSelecting ? "checkmark.circle.fill" : "checklist")
            }
            .buttonStyle(.bordered)

            Button {
                showImporter = true
            } label: {
                Label("导入 PDF / 文件夹", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)

            Divider().frame(height: 22)

            Button {
                appState.showWhiteboard = true
            } label: {
                Label("白板", systemImage: "rectangle.3.group")
            }
            .buttonStyle(.bordered)

            Button {
                appState.openDictionary()
            } label: {
                Label("查词", systemImage: "character.book.closed")
            }
            .buttonStyle(.bordered)

            Button {
                appState.showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .help("设置")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(appState.theme.surfaceBackground)
    }

    private var tagFilterBar: some View {
        let allSelected = !filterUntaggedOnly && selectedTags.isEmpty
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    filterUntaggedOnly = false
                    selectedTags.removeAll()
                } label: {
                    Text("全部 (\(appState.documents.count))")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            allSelected ? appState.theme.accent : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(allSelected ? appState.theme.onAccent : appState.theme.primaryText)
                }
                .buttonStyle(.plain)

                Button {
                    if filterUntaggedOnly {
                        filterUntaggedOnly = false
                    } else {
                        selectedTags.removeAll()
                        filterUntaggedOnly = true
                    }
                } label: {
                    Text("未分类 (\(untaggedCount))")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            filterUntaggedOnly ? appState.theme.accent : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(filterUntaggedOnly ? appState.theme.onAccent : appState.theme.primaryText)
                }
                .buttonStyle(.plain)

                ForEach(appState.allTags, id: \.self) { tag in
                    let active = !filterUntaggedOnly && selectedTags.contains(tag)
                    let count = tagDocCounts[tag] ?? 0
                    Button {
                        filterUntaggedOnly = false
                        if active { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                    } label: {
                        Text("# \(tag) (\(count))")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                active ? appState.theme.accent : appState.theme.elevatedBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(active ? appState.theme.onAccent : appState.theme.primaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .background(appState.theme.surfaceBackground)
    }

    private var selectionActionBar: some View {
        let allVisibleSelected = !filteredDocs.isEmpty && filteredDocs.allSatisfy { selectedShas.contains($0.sha256) }
        return HStack(spacing: 12) {
            Text("已选 \(selectedShas.count) 份")
                .font(.subheadline.weight(.medium))
            Button(allVisibleSelected ? "取消全选" : "全选当前 (\(filteredDocs.count))") {
                if allVisibleSelected {
                    selectedShas.removeAll()
                } else {
                    selectedShas = Set(filteredDocs.map { $0.sha256 })
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if !selectedShas.isEmpty && !allVisibleSelected {
                Button("清空选择") {
                    selectedShas.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Spacer()

            Button {
                batchNewTagInput = ""
                showBatchTagSheet = true
            } label: {
                Label("管理标签", systemImage: "tag")
            }
            .disabled(selectedShas.isEmpty)
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("删除所选", role: .destructive) {
                deletingDocs = appState.documents.filter { selectedShas.contains($0.sha256) }
            }
            .disabled(selectedShas.isEmpty)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(appState.theme.elevatedBackground)
    }

    // MARK: - Grid & Card

    private var documentGrid: some View {
        ScrollView {
            if filteredDocs.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text("没有匹配的 PDF 文档")
                        .font(.headline)
                    Text("点击右上角「导入 PDF / 文件夹」，或将 PDF 拖放到此处导入；也可在「文件」App → Mud → samples 目录放入文献。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 96)
                .padding(.horizontal, 32)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 185, maximum: 230), spacing: 18)],
                    spacing: 20
                ) {
                    ForEach(filteredDocs) { doc in
                        documentCard(doc)
                    }
                }
                .padding(20)
            }
        }
    }

    private func documentCard(_ doc: LibraryDoc) -> some View {
        let isPicked = selectedShas.contains(doc.sha256)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img = thumbnails[doc.sha256] {
                        coverImageView(img)
                    } else {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(appState.theme.elevatedBackground)
                            .frame(height: 220)
                            .overlay {
                                Image(systemName: "doc.richtext")
                                    .font(.system(size: 36))
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isPicked ? appState.theme.accent : appState.theme.borderColor, lineWidth: isPicked ? 2.5 : 1)
                )

                if isSelecting {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isPicked ? appState.theme.accent : .secondary)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                        .padding(6)
                }
            }
            .onAppear {
                loadThumbnailIfNeeded(for: doc)
            }

            Text(doc.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appState.theme.primaryText)
                .lineLimit(2)

            HStack {
                if doc.pageCount > 0 {
                    Text("第 \(min(doc.lastPage + 1, doc.pageCount))/\(doc.pageCount) 页")
                } else {
                    Text(formatBytes(doc.size))
                }
                Spacer()
                Text(formatBytes(doc.size))
            }
            .font(.caption2)
            .foregroundStyle(appState.theme.secondaryText)

            // 底部标签行：点击任意标签或「+ 标签」直接打开单文档标签编辑弹窗
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(doc.tags, id: \.self) { t in
                        Button {
                            openTagEditor(for: doc)
                        } label: {
                            Text(t)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appState.theme.accentBg, in: Capsule())
                                .foregroundStyle(appState.theme.accentText)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        openTagEditor(for: doc)
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "plus")
                                .font(.system(size: 9, weight: .semibold))
                            if doc.tags.isEmpty {
                                Text("标签")
                                    .font(.caption2)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(appState.theme.elevatedBackground, in: Capsule())
                        .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(appState.theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(appState.theme.borderColor))
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelecting {
                if isPicked { selectedShas.remove(doc.sha256) } else { selectedShas.insert(doc.sha256) }
            } else {
                appState.openDocument(doc)
            }
        }
        .contextMenu {
            Button {
                appState.openDocument(doc)
            } label: {
                Label("打开阅读", systemImage: "book.open")
            }
            Button {
                openTagEditor(for: doc)
            } label: {
                Label("编辑标签", systemImage: "tag")
            }
            Button {
                renameText = doc.title
                renamingDoc = doc
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                deletingDocs = [doc]
            } label: {
                Label("删除文档", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func coverImageView(_ img: UIImage) -> some View {
        let base = Image(uiImage: img)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 220)
            .background(Color.white)
            .overlay {
                if appState.settings.pdfPaperTint {
                    Color(red: 0.969, green: 0.953, blue: 0.910)
                        .blendMode(.multiply)
                        .allowsHitTesting(false)
                }
            }

        if appState.settings.imageInverted {
            base
                .colorInvert()
                .opacity(0.92)
        } else {
            base
        }
    }

    // MARK: - Single-Doc Tag Editor Sheet

    private func openTagEditor(for doc: LibraryDoc) {
        editingDocTags = doc.tags
        newTagInput = ""
        editingTagDoc = doc
    }

    private func tagEditorSheet(doc: LibraryDoc) -> some View {
        NavigationStack {
            Form {
                Section("文档：\(doc.title)") {
                    if editingDocTags.isEmpty {
                        Text("暂无标签")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(editingDocTags, id: \.self) { tag in
                                    Button {
                                        editingDocTags.removeAll { $0 == tag }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(tag)
                                                .font(.caption.weight(.medium))
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption2)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(appState.theme.accentBg, in: Capsule())
                                        .foregroundStyle(appState.theme.accentText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("输入新标签（逗号可分隔多个）", text: $newTagInput)
                            .onSubmit { appendTypedTagsToSingleEditor() }
                        Button("添加") {
                            appendTypedTagsToSingleEditor()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(newTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if !appState.allTags.isEmpty {
                    Section("点击切换已有标签") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(appState.allTags, id: \.self) { tag in
                                    let active = editingDocTags.contains(tag)
                                    Button {
                                        if active {
                                            editingDocTags.removeAll { $0 == tag }
                                        } else {
                                            editingDocTags.append(tag)
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: active ? "checkmark" : "plus")
                                                .font(.caption2)
                                            Text(tag)
                                                .font(.caption)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(
                                            active ? appState.theme.accent : appState.theme.elevatedBackground,
                                            in: Capsule()
                                        )
                                        .foregroundStyle(active ? appState.theme.onAccent : appState.theme.primaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { editingTagDoc = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        appendTypedTagsToSingleEditor()
                        appState.libraryRepo.setDocTags(sha256: doc.sha256, tags: editingDocTags)
                        appState.refreshLibrary()
                        editingTagDoc = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func appendTypedTagsToSingleEditor() {
        let parsed = parseTagInput(newTagInput)
        for tag in parsed where !editingDocTags.contains(tag) {
            editingDocTags.append(tag)
        }
        newTagInput = ""
    }

    // MARK: - Batch Tri-State Tag Sheet

    private enum BatchTagState {
        case all
        case partial
        case none
    }

    private func batchState(for tag: String) -> BatchTagState {
        let docs = selectedDocs
        guard !docs.isEmpty else { return .none }
        let matchedCount = docs.filter { $0.tags.contains(tag) }.count
        if matchedCount == 0 { return .none }
        if matchedCount == docs.count { return .all }
        return .partial
    }

    private var batchTagManagerSheet: some View {
        NavigationStack {
            List {
                Section("新建并批量添加（已选 \(selectedShas.count) 份文档）") {
                    HStack(spacing: 8) {
                        TextField("输入新标签名称", text: $batchNewTagInput)
                            .onSubmit { addNewBatchTag() }
                        Button("添加") {
                            addNewBatchTag()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(batchNewTagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("已有标签（点击一键批量添加或移除）") {
                    if appState.allTags.isEmpty {
                        Text("书库暂无已有标签，可在上方输入框新建。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appState.allTags, id: \.self) { tag in
                            let state = batchState(for: tag)
                            let hitCount = selectedDocs.filter { $0.tags.contains(tag) }.count
                            Button {
                                let shas = Array(selectedShas)
                                switch state {
                                case .all:
                                    appState.libraryRepo.removeTag(tag, from: shas)
                                    appState.showToast("已从 \(shas.count) 份文档移除标签「\(tag)」")
                                case .partial, .none:
                                    appState.libraryRepo.addTag(tag, to: shas)
                                    appState.showToast("已为 \(shas.count) 份文档添加标签「\(tag)」")
                                }
                                appState.refreshLibrary()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: {
                                        switch state {
                                        case .all: return "checkmark.square.fill"
                                        case .partial: return "minus.square.fill"
                                        case .none: return "square"
                                        }
                                    }())
                                    .foregroundStyle(state == .none ? Color.secondary : appState.theme.accent)
                                    .font(.body)

                                    Text(tag)
                                        .foregroundStyle(appState.theme.primaryText)

                                    Spacer()

                                    Text(state == .all ? "全部已选" : (state == .partial ? "部分 (\(hitCount)/\(selectedDocs.count))" : "未选"))
                                        .font(.caption2)
                                        .foregroundStyle(appState.theme.secondaryText)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("批量管理标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showBatchTagSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func addNewBatchTag() {
        let tags = parseTagInput(batchNewTagInput)
        guard !tags.isEmpty, !selectedShas.isEmpty else { return }
        let shas = Array(selectedShas)
        for tag in tags {
            appState.libraryRepo.addTag(tag, to: shas)
        }
        batchNewTagInput = ""
        appState.refreshLibrary()
        appState.showToast("已为 \(shas.count) 份文档添加 \(tags.count) 个标签")
    }

    private func parseTagInput(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "，", with: ",")
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    // MARK: - Import (Files, Folders & Drag-Drop)

    private func importURLs(_ urls: [URL]) {
        var imported = 0
        for url in urls {
            imported += importSingleOrDirectory(url)
        }
        appState.refreshLibrary()
        if imported > 0 {
            appState.showToast("已导入 \(imported) 份 PDF")
        } else {
            appState.showToast("未发现可导入的 PDF 文件")
        }
    }

    private func importSingleOrDirectory(_ url: URL) -> Int {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return 0
        }
        if !isDir.boolValue {
            guard url.pathExtension.lowercased() == "pdf" else { return 0 }
            return (try? appState.libraryRepo.importPDF(from: url)) != nil ? 1 : 0
        }

        var count = 0
        if let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                if fileURL.pathExtension.lowercased() == "pdf" {
                    if (try? appState.libraryRepo.importPDF(from: fileURL)) != nil {
                        count += 1
                    }
                }
            }
        }
        return count
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier)
        }
        guard !validProviders.isEmpty else { return false }

        Task {
            var importedCount = 0
            for provider in validProviders {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = await loadDroppedURL(from: provider) {
                        importedCount += await MainActor.run {
                            importSingleOrDirectory(url)
                        }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    if let tempURL = await loadDroppedPDFTempFile(from: provider) {
                        let ok = await MainActor.run {
                            (try? appState.libraryRepo.importPDF(from: tempURL)) != nil
                        }
                        try? FileManager.default.removeItem(at: tempURL)
                        if ok { importedCount += 1 }
                    }
                }
            }
            await MainActor.run {
                appState.refreshLibrary()
                if importedCount > 0 {
                    appState.showToast("拖放导入成功：共 \(importedCount) 份 PDF")
                } else {
                    appState.showToast("拖放内容中未包含有效的 PDF 文件")
                }
            }
        }
        return true
    }

    private func loadDroppedURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func loadDroppedPDFTempFile(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                let temp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("drop-\(UUID().uuidString)-\(url.lastPathComponent)")
                do {
                    try FileManager.default.copyItem(at: url, to: temp)
                    continuation.resume(returning: temp)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    // MARK: - Persistence (`mud.library.ui`)

    private func loadPersistedUIState() {
        guard let raw = appState.workspaceRepo.getSettingRaw(Self.uiStateKey),
              let obj = MudJSON.parseDict(raw) ?? MudJSON.parseDict(MudJSON.decodeSettingString(raw)) else {
            return
        }
        if let modeStr = obj["sortMode"] as? String {
            sortMode = SortMode.fromStorage(modeStr)
        }
        if let asc = obj["sortAscending"] as? Bool {
            ascending = asc
        } else if let ascNum = obj["sortAscending"] as? NSNumber {
            ascending = ascNum.boolValue
        }
        if let query = obj["searchQuery"] as? String {
            searchQuery = query
        }
        if let untagged = obj["filterUntaggedOnly"] as? Bool {
            filterUntaggedOnly = untagged
        } else if let untaggedNum = obj["filterUntaggedOnly"] as? NSNumber {
            filterUntaggedOnly = untaggedNum.boolValue
        }
        if let tagsArr = obj["selectedTags"] as? [Any] {
            let valid = Set(appState.allTags)
            let restored = tagsArr.compactMap { $0 as? String }.filter { valid.isEmpty || valid.contains($0) }
            selectedTags = Set(restored)
        }
    }

    private func persistUIStateIfReady() {
        guard hasLoadedUIState else { return }
        let payload: [String: Any] = [
            "sortMode": sortMode.storageKey,
            "sortAscending": ascending,
            "selectedTags": Array(selectedTags).sorted(),
            "filterUntaggedOnly": filterUntaggedOnly,
            "searchQuery": searchQuery,
        ]
        appState.workspaceRepo.setSettingRaw(Self.uiStateKey, value: MudJSON.encodeObject(payload))
    }

    // MARK: - Thumbnails & Formatting

    private func loadThumbnailIfNeeded(for doc: LibraryDoc) {
        if thumbnails[doc.sha256] != nil { return }
        let repo = appState.libraryRepo
        let sha = doc.sha256
        let url = doc.fileURL
        Task.detached(priority: .utility) {
            if let cached = repo.loadThumbnail(sha256: sha) {
                await MainActor.run { thumbnails[sha] = cached }
                return
            }
            if let engine = PdfEngine(url: url),
               let img = engine.renderThumbnail(at: 0, maxWidth: 320) {
                repo.saveThumbnail(sha256: sha, image: img)
                await MainActor.run { thumbnails[sha] = img }
            }
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        return String(format: "%.1f MB", kb / 1024.0)
    }
}
