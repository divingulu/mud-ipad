import SwiftUI
import UIKit

private enum ThumbnailRenderQueue {
    static let serial = DispatchQueue(label: "org.mud.ipad.thumb.render", qos: .utility)
    static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 80
        return c
    }()
}

public struct ReaderSidebarView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject public var viewModel: ReaderViewModel

    public init(viewModel: ReaderViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider()
            tabContent
        }
        .background(appState.theme.surfaceBackground)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(ReaderSidebarTab.allCases) { tab in
                let active = viewModel.sidebarTab == tab
                Button {
                    viewModel.sidebarTab = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.subheadline)
                        Text(tab.label)
                            .font(.caption2.weight(active ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        active ? appState.theme.accent.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .foregroundStyle(active ? appState.theme.accent : appState.theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch viewModel.sidebarTab {
        case .outline:
            SidebarOutlinePane(viewModel: viewModel)
        case .thumbs:
            SidebarThumbnailsPane(viewModel: viewModel)
        case .annots:
            SidebarAnnotationsPane(viewModel: viewModel)
        case .search:
            SidebarSearchPane(viewModel: viewModel)
        }
    }
}

// MARK: - 1. Outline Tab

private struct FlatOutlineRow: Identifiable {
    let id: String
    let node: OutlineNode
    let depth: Int
}

private struct SidebarOutlinePane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var editing: OutlineEdit?
    @State private var showAddNodeAlert: Bool = false
    @State private var newNodeTitle: String = ""
    @State private var showNewSetAlert: Bool = false
    @State private var newSetName: String = ""
    @State private var copyCurrentOnNewSet: Bool = false

    private var flatRows: [FlatOutlineRow] {
        var rows: [FlatOutlineRow] = []
        func visit(_ nodes: [OutlineNode], depth: Int) {
            for node in nodes {
                rows.append(FlatOutlineRow(id: node.id, node: node, depth: depth))
                if node.open && !node.children.isEmpty {
                    visit(node.children, depth: depth + 1)
                }
            }
        }
        visit(viewModel.activeOutlineNodes, depth: 0)
        return rows
    }

    private var activeSetTitle: String {
        if let id = viewModel.activeOutlineSetId,
           let set = viewModel.outlineSets.first(where: { $0.id == id }) {
            return set.name
        }
        return "内置目录"
    }

    var body: some View {
        VStack(spacing: 0) {
            outlineHeader
            if let err = viewModel.outlineError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
            }
            Divider()
            outlineList
        }
        .sheet(item: $editing) { edit in
            OutlineEditor(edit: edit, viewModel: viewModel)
        }
        .alert("添加当前页到目录", isPresented: $showAddNodeAlert) {
            TextField("章节标题", text: $newNodeTitle)
            Button("取消", role: .cancel) {}
            Button("添加") {
                viewModel.addOutlineNodeAtCurrentPage(title: newNodeTitle)
            }
        } message: {
            Text("将第 \(viewModel.currentPage + 1) 页添加到当前目录方案。")
        }
        .alert("新建目录方案", isPresented: $showNewSetAlert) {
            TextField("方案名称", text: $newSetName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                _ = viewModel.createOutlineSet(name: newSetName, copyCurrent: copyCurrentOnNewSet)
            }
        }
    }

    private var outlineHeader: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    Button {
                        viewModel.selectOutlineSet(nil)
                    } label: {
                        HStack {
                            Text("内置目录")
                            if viewModel.activeOutlineSetId == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }

                    if !viewModel.outlineSets.isEmpty {
                        Divider()
                        ForEach(viewModel.outlineSets) { set in
                            Button {
                                viewModel.selectOutlineSet(set.id)
                            } label: {
                                HStack {
                                    Text(set.name)
                                    if viewModel.activeOutlineSetId == set.id {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()
                    Button {
                        copyCurrentOnNewSet = false
                        newSetName = "自定义目录 \(viewModel.outlineSets.count + 1)"
                        showNewSetAlert = true
                    } label: {
                        Label("新建空白方案", systemImage: "plus")
                    }
                    Button {
                        copyCurrentOnNewSet = true
                        newSetName = "\(activeSetTitle) 副本"
                        showNewSetAlert = true
                    } label: {
                        Label("复制当前方案", systemImage: "doc.on.doc")
                    }
                    if let curId = viewModel.activeOutlineSetId {
                        Button(role: .destructive) {
                            viewModel.deleteOutlineSet(id: curId)
                        } label: {
                            Label("删除当前方案", systemImage: "trash")
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeSetTitle)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                Button {
                    newNodeTitle = "第 \(viewModel.currentPage + 1) 页"
                    showAddNodeAlert = true
                } label: {
                    Label("添加本页", systemImage: "plus")
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    Task {
                        await viewModel.generateOutline(settings: appState.settings)
                    }
                } label: {
                    if viewModel.isGeneratingOutline {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("生成中")
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label("生成目录", systemImage: "text.badge.plus")
                            .font(.caption)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(viewModel.isGeneratingOutline || viewModel.engine == nil)
            }
        }
        .padding(8)
    }

    private var outlineList: some View {
        ScrollView {
            if flatRows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "list.bullet.indent")
                        .font(.title2)
                        .foregroundStyle(appState.theme.secondaryText)
                    Text("当前目录为空")
                        .font(.subheadline)
                        .foregroundStyle(appState.theme.secondaryText)
                    Text("可点击上方「生成目录」提取文档章节，或「添加本页」手动记录书签。")
                        .font(.caption)
                        .foregroundStyle(appState.theme.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 48)
                .padding(.horizontal, 16)
            } else {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(flatRows) { row in
                        outlineRowView(row)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
            }
        }
    }

    private func outlineRowView(_ row: FlatOutlineRow) -> some View {
        let isCurrent = row.node.page == viewModel.currentPage
        return HStack(spacing: 4) {
            if !row.node.children.isEmpty {
                Button {
                    viewModel.toggleOutlineNodeOpen(nodeId: row.node.id)
                } label: {
                    Image(systemName: row.node.open ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appState.theme.secondaryText)
                        .frame(width: 18, height: 24)
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 18)
            }

            Button {
                viewModel.jumpToPage(row.node.page)
            } label: {
                HStack(spacing: 6) {
                    Text(row.node.title)
                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? appState.theme.accent : appState.theme.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Text("\(row.node.page + 1)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText)
                }
                .padding(.vertical, 5)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, CGFloat(min(row.depth, 5)) * 12)
        .background(
            isCurrent ? appState.theme.accent.opacity(0.10) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6)
        )
        .contextMenu {
            Button {
                viewModel.jumpToPage(row.node.page)
            } label: {
                Label("跳至第 \(row.node.page + 1) 页", systemImage: "arrow.right.circle")
            }
            Button {
                editing = OutlineEdit(node: row.node, setID: viewModel.activeOutlineSetId, addChild: false)
            } label: {
                Label("编辑标题和页码", systemImage: "pencil")
            }
            Button {
                editing = OutlineEdit(node: row.node, setID: viewModel.activeOutlineSetId, addChild: true)
            } label: {
                Label("添加子目录", systemImage: "text.badge.plus")
            }
            if viewModel.isUsingCustomOutlineSet {
                Button(role: .destructive) {
                    viewModel.deleteOutlineNode(nodeId: row.node.id)
                } label: {
                    Label("删除节点", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - 2. Thumbnails Tab

private struct SidebarThumbnailsPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<viewModel.pageCount, id: \.self) { index in
                        SidebarThumbnailCell(
                            engine: viewModel.engine,
                            sha256: viewModel.document.sha256,
                            pageIndex: index,
                            isCurrent: index == viewModel.currentPage,
                            theme: appState.theme,
                            onTap: { viewModel.jumpToPage(index) }
                        )
                        .id(index)
                    }
                }
                .padding(10)
            }
            .onChange(of: viewModel.currentPage) { _, newPage in
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(newPage, anchor: .center)
                }
            }
        }
    }
}

private struct SidebarThumbnailCell: View {
    let engine: PdfEngine?
    let sha256: String
    let pageIndex: Int
    let isCurrent: Bool
    let theme: MudTheme
    let onTap: () -> Void

    @State private var image: UIImage?

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                ZStack {
                    if let img = image {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 150)
                            .background(Color.white)
                    } else {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(theme.elevatedBackground)
                            .frame(height: 136)
                            .overlay {
                                ProgressView()
                                    .controlSize(.mini)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isCurrent ? theme.accent : theme.borderColor, lineWidth: isCurrent ? 2 : 1)
                )

                Text("\(pageIndex + 1)")
                    .font(.caption2.monospacedDigit().weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? theme.accent : theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .task(id: "\(sha256)-\(pageIndex)-\(engine != nil)") {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        let key = "\(sha256)_\(pageIndex)" as NSString
        if let cached = ThumbnailRenderQueue.cache.object(forKey: key) {
            image = cached
            return
        }
        guard let pdfEngine = engine else { return }
        let idx = pageIndex
        let rendered: UIImage? = await withCheckedContinuation { continuation in
            ThumbnailRenderQueue.serial.async {
                let thumb = pdfEngine.renderThumbnail(at: idx, maxWidth: 220)
                if let thumb {
                    ThumbnailRenderQueue.cache.setObject(thumb, forKey: key)
                }
                continuation.resume(returning: thumb)
            }
        }
        guard !Task.isCancelled else { return }
        image = rendered
    }
}

// MARK: - 3. Annotations Tab

private struct SidebarAnnotationsPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var filterType: String = "ALL"

    private let filterOptions: [(code: String, label: String)] = [
        ("ALL", "全部"),
        ("Highlight", "高亮"),
        ("Underline", "下划线"),
        ("Square", "方框"),
        ("Ink", "手写"),
    ]

    private var filteredAnnotations: [StoredAnnot] {
        let base = viewModel.annotations.filter { annot in
            if filterType == "ALL" { return true }
            if filterType == "Underline" {
                return annot.type == "Underline" || annot.type == "Squiggly"
            }
            return annot.type == filterType
        }
        return base.sorted { a, b in
            if a.pageIndex != b.pageIndex { return a.pageIndex < b.pageIndex }
            return a.id < b.id
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterHeader
            Divider()
            annotList
        }
    }

    private var filterHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("共 \(filteredAnnotations.count) 条批注")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(appState.theme.secondaryText)
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(filterOptions, id: \.code) { opt in
                        let active = filterType == opt.code
                        Button {
                            filterType = opt.code
                        } label: {
                            Text(opt.label)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    active ? appState.theme.accent : appState.theme.elevatedBackground,
                                    in: Capsule()
                                )
                                .foregroundStyle(active ? Color.white : appState.theme.primaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(8)
    }

    private var annotList: some View {
        ScrollView {
            if filteredAnnotations.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark")
                        .font(.title2)
                        .foregroundStyle(appState.theme.secondaryText)
                    Text("暂无批注")
                        .font(.subheadline)
                        .foregroundStyle(appState.theme.secondaryText)
                }
                .padding(.top, 48)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredAnnotations) { annot in
                        annotCard(annot)
                    }
                }
                .padding(8)
            }
        }
    }

    private func annotCard(_ annot: StoredAnnot) -> some View {
        let rgb = viewModel.resolvedColorRgb(for: annot)
        let dotColor = Color(
            red: rgb.count > 0 ? min(max(rgb[0], 0), 1) : 1.0,
            green: rgb.count > 1 ? min(max(rgb[1], 0), 1) : 0.92,
            blue: rgb.count > 2 ? min(max(rgb[2], 0), 1) : 0.35
        )
        let isSelected = viewModel.selectedAnnot?.id == annot.id
        let previewText: String = {
            if annot.isInk { return "手写笔迹" }
            let trimmed = annot.contents.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "（区域标注）" : trimmed
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 9, height: 9)
                Text(annotTypeName(annot.type))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Spacer()
                Text("第 \(annot.pageIndex + 1) 页")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(appState.theme.secondaryText)
            }

            Text(previewText)
                .font(.caption)
                .foregroundStyle(annot.isInk ? appState.theme.secondaryText : appState.theme.primaryText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Spacer()
                if !annot.isInk && !annot.contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        UIPasteboard.general.string = annot.contents
                        appState.showToast("已复制批注内容")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("复制")
                }
                Button(role: .destructive) {
                    viewModel.deleteAnnotation(annot)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("删除")
            }
        }
        .padding(9)
        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? appState.theme.accent : appState.theme.borderColor, lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.selectAndJumpToAnnotation(annot)
        }
    }

    private func annotTypeName(_ type: String) -> String {
        switch type {
        case "Highlight": return "高亮"
        case "Underline": return "下划线"
        case "Squiggly": return "波浪线"
        case "Square": return "方框"
        case "Ink": return "手写"
        case "Stamp": return "贴图"
        default: return type
        }
    }
}

// MARK: - 4. Search Tab

private struct SidebarSearchPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var searchScope: Int = 0 // 0: 本文档, 1: 全部书库
    @State private var inputText: String = ""

    var body: some View {
        VStack(spacing: 0) {
            searchControls
            Divider()
            resultsArea
        }
        .onAppear {
            if inputText.isEmpty && !viewModel.searchQuery.isEmpty {
                inputText = viewModel.searchQuery
            }
        }
    }

    private var searchControls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(appState.theme.secondaryText)
                TextField("输入关键词搜索...", text: $inputText)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .onSubmit { triggerSearch() }
                if !inputText.isEmpty {
                    Button {
                        inputText = ""
                        viewModel.runInDocSearch("")
                        viewModel.runCrossDocSearch("", documents: [])
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(appState.theme.borderColor))

            Picker("搜索范围", selection: $searchScope) {
                Text("本文档").tag(0)
                Text("全部书库").tag(1)
            }
            .pickerStyle(.segmented)
            .onChange(of: searchScope) { _, _ in
                if !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    triggerSearch()
                }
            }

            HStack {
                if viewModel.isSearching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("搜索中...")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                } else if searchScope == 0 {
                    Text(viewModel.inDocHits.isEmpty ? "输入后回车搜索（含 OCR 缓存）" : "命中 \(viewModel.inDocHits.count) 处")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                } else {
                    Text(viewModel.crossDocHits.isEmpty ? "跨书搜索正文与 OCR 缓存" : "跨书命中 \(viewModel.crossDocHits.count) 处")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                }
                Spacer()
                if searchScope == 0 && !viewModel.inDocHits.isEmpty {
                    HStack(spacing: 4) {
                        Button {
                            viewModel.prevSearchHit()
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button {
                            viewModel.nextSearchHit()
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
        }
        .padding(8)
    }

    @ViewBuilder
    private var resultsArea: some View {
        if searchScope == 0 {
            inDocList
        } else {
            crossDocList
        }
    }

    private var inDocList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(Array(viewModel.inDocHits.enumerated()), id: \.element.id) { idx, hit in
                    let active = idx == viewModel.activeHitIndex
                    Button {
                        viewModel.selectSearchHit(at: idx)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("第 \(hit.pageIndex + 1) 页")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(appState.theme.accent)
                                if hit.isOcr {
                                    Text("OCR")
                                        .font(.system(size: 9, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                            }
                            Text(hit.snippet)
                                .font(.caption)
                                .foregroundStyle(appState.theme.primaryText)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            active ? appState.theme.accent.opacity(0.12) : appState.theme.elevatedBackground,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(active ? appState.theme.accent : appState.theme.borderColor)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }

    private var crossDocList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(viewModel.crossDocHits) { hit in
                    Button {
                        if hit.doc.sha256 == viewModel.document.sha256 {
                            viewModel.jumpToPage(hit.pageIndex)
                        } else {
                            viewModel.saveSessionNow()
                            appState.openDocument(hit.doc, page: hit.pageIndex)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(hit.doc.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(appState.theme.primaryText)
                                    .lineLimit(1)
                                Spacer()
                                if hit.isOcr {
                                    Text("OCR")
                                        .font(.system(size: 9, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.18), in: Capsule())
                                        .foregroundStyle(.orange)
                                }
                                Text("第 \(hit.pageIndex + 1) 页")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(appState.theme.accent)
                            }
                            Text(hit.snippet)
                                .font(.caption)
                                .foregroundStyle(appState.theme.secondaryText)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(appState.theme.borderColor))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }

    private func triggerSearch() {
        if searchScope == 0 {
            viewModel.runInDocSearch(inputText)
        } else {
            viewModel.runCrossDocSearch(inputText, documents: appState.documents)
        }
    }
}
