import SwiftUI
import UniformTypeIdentifiers

public struct LibraryView: View {
    @EnvironmentObject private var appState: AppState

    @State private var searchQuery: String = ""
    @State private var sortMode: SortMode = .recent
    @State private var ascending: Bool = false
    @State private var selectedTags: Set<String> = []
    @State private var isSelecting: Bool = false
    @State private var selectedShas: Set<String> = []
    @State private var showImporter: Bool = false
    @State private var editingTagDoc: LibraryDoc?
    @State private var tagInputText: String = ""
    @State private var renamingDoc: LibraryDoc?
    @State private var renameText: String = ""
    @State private var deletingDocs: [LibraryDoc] = []
    @State private var showBatchTagAlert: Bool = false
    @State private var batchTagInput: String = ""
    @State private var thumbnails: [String: UIImage] = [:]

    private enum SortMode: String, CaseIterable {
        case recent = "最近阅读"
        case imported = "导入时间"
        case name = "文件名"
        case size = "文件大小"
    }

    private var filteredDocs: [LibraryDoc] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = appState.documents.filter { doc in
            if !q.isEmpty && !doc.title.lowercased().contains(q) && !doc.tags.contains(where: { $0.lowercased().contains(q) }) {
                return false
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

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerToolbar
                if !appState.allTags.isEmpty {
                    tagFilterBar
                }
                if isSelecting {
                    selectionActionBar
                }
                Divider()
                documentGrid
            }
            .background(appState.theme.canvasBackground)
            .navigationBarHidden(true)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                var imported = 0
                for url in urls {
                    if (try? appState.libraryRepo.importPDF(from: url)) != nil {
                        imported += 1
                    }
                }
                appState.refreshLibrary()
                if imported > 0 {
                    appState.showToast("已导入 \(imported) 份 PDF")
                }
            case .failure(let err):
                appState.showToast("导入失败：\(err.localizedDescription)")
            }
        }
        .sheet(item: $editingTagDoc) { doc in
            tagEditorSheet(doc: doc)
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
        .alert("批量添加标签", isPresented: $showBatchTagAlert) {
            TextField("标签名称", text: $batchTagInput)
            Button("取消", role: .cancel) {}
            Button("添加") {
                appState.libraryRepo.addTag(batchTagInput, to: Array(selectedShas))
                batchTagInput = ""
                appState.refreshLibrary()
            }
        }
        .onAppear {
            appState.refreshLibrary()
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "books.vertical.fill")
                    .font(.title3)
                    .foregroundStyle(appState.theme.accent)
                Text("Mud 书库")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Text("\(filteredDocs.count)")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appState.theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(appState.theme.accent)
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
                Label("导入 PDF", systemImage: "plus")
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    selectedTags.removeAll()
                } label: {
                    Text("全部")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            selectedTags.isEmpty ? appState.theme.accent : appState.theme.elevatedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(selectedTags.isEmpty ? .white : appState.theme.primaryText)
                }
                .buttonStyle(.plain)

                ForEach(appState.allTags, id: \.self) { tag in
                    let active = selectedTags.contains(tag)
                    Button {
                        if active { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                    } label: {
                        Text("# \(tag)")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                active ? appState.theme.accent : appState.theme.elevatedBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(active ? .white : appState.theme.primaryText)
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
        HStack(spacing: 12) {
            Text("已选 \(selectedShas.count) 份")
                .font(.subheadline.weight(.medium))
            Button("全选当前") {
                selectedShas = Set(filteredDocs.map { $0.sha256 })
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button("取消全选") {
                selectedShas.removeAll()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Spacer()
            Button("批量加标签") {
                showBatchTagAlert = true
            }
            .disabled(selectedShas.isEmpty)
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button("删除所选", role: .destructive) {
                deletingDocs = filteredDocs.filter { selectedShas.contains($0.sha256) }
            }
            .disabled(selectedShas.isEmpty)
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(appState.theme.elevatedBackground)
    }

    private var documentGrid: some View {
        ScrollView {
            if filteredDocs.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 44))
                        .foregroundStyle(.secondary)
                    Text("没有匹配的 PDF 文档")
                        .font(.headline)
                    Text("点击右上角「导入 PDF」，或在 iPad「文件」App → 我的 iPad → Mud → samples 目录放入文献。")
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
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .background(Color.white)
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

            if !doc.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(doc.tags, id: \.self) { t in
                            Text(t)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appState.theme.accent.opacity(0.12), in: Capsule())
                                .foregroundStyle(appState.theme.accent)
                        }
                    }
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
                tagInputText = doc.tags.joined(separator: ", ")
                editingTagDoc = doc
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

    private func tagEditorSheet(doc: LibraryDoc) -> some View {
        NavigationStack {
            Form {
                Section("文档：\(doc.title)") {
                    TextField("用逗号分隔多个标签，例如：数学, 论文", text: $tagInputText)
                }
                if !appState.allTags.isEmpty {
                    Section("快速点选已有标签") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(appState.allTags, id: \.self) { tag in
                                    Button("+ \(tag)") {
                                        let cur = tagInputText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                                        if !cur.contains(tag) {
                                            tagInputText = (cur + [tag]).joined(separator: ", ")
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("编辑标签")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { editingTagDoc = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let tags = tagInputText
                            .replacingOccurrences(of: "，", with: ",")
                            .components(separatedBy: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        appState.libraryRepo.setDocTags(sha256: doc.sha256, tags: tags)
                        appState.refreshLibrary()
                        editingTagDoc = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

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
