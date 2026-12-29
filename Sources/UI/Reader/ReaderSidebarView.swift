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

private struct OutlineImagePreviewPayload: Identifiable {
    let id = UUID()
    let title: String
    let image: UIImage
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
    @State private var showRenameSetAlert: Bool = false
    @State private var renameSetInput: String = ""
    @State private var imageThumbScale: Double = 1.0
    @State private var previewImagePayload: OutlineImagePreviewPayload?
    @State private var locateCurrentToken: Int = 0
    @State private var hasRestoredScroll: Bool = false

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

    private var hasAnyImageNode: Bool {
        flatRows.contains { $0.node.uri?.hasPrefix("mud-img:") == true }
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
        .sheet(item: $previewImagePayload) { payload in
            NavigationStack {
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: payload.image)
                        .resizable()
                        .scaledToFit()
                        .padding(16)
                }
                .navigationTitle(payload.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { previewImagePayload = nil }
                    }
                }
            }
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
        .alert("重命名目录方案", isPresented: $showRenameSetAlert) {
            TextField("新名称", text: $renameSetInput)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let curId = viewModel.activeOutlineSetId {
                    viewModel.renameOutlineSet(id: curId, newName: renameSetInput)
                }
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
                    if let curId = viewModel.activeOutlineSetId,
                       let cur = viewModel.outlineSets.first(where: { $0.id == curId }) {
                        Button {
                            renameSetInput = cur.name
                            showRenameSetAlert = true
                        } label: {
                            Label("重命名当前方案", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            viewModel.deleteOutlineSet(id: curId)
                        } label: {
                            Label("删除当前方案", systemImage: "trash")
                        }
                    }

                    Divider()
                    Button {
                        viewModel.generateOutlineFromTitleBlocks()
                    } label: {
                        Label("按标题块生成目录", systemImage: "text.justify.left")
                    }
                    Button {
                        viewModel.generateOutlineFromTranslatedTitles()
                    } label: {
                        Label("按译文标题生成目录", systemImage: "globe")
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

                Button { viewModel.undoOutline() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.caption)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canUndoOutline)
                .opacity(viewModel.canUndoOutline ? 1 : 0.35)
                .help("撤销目录修改")

                Button { viewModel.redoOutline() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.caption)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!viewModel.canRedoOutline)
                .opacity(viewModel.canRedoOutline ? 1 : 0.35)
                .help("重做目录修改")
            }

            HStack(spacing: 5) {
                Button {
                    newNodeTitle = "第 \(viewModel.currentPage + 1) 页"
                    showAddNodeAlert = true
                } label: {
                    Label("添加本页", systemImage: "plus")
                        .font(.caption2)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    Task {
                        await viewModel.generateOutline(settings: appState.settings)
                    }
                } label: {
                    if viewModel.isGeneratingOutline {
                        HStack(spacing: 3) {
                            ProgressView().controlSize(.mini)
                            Text("生成中").font(.caption2)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Label("生成目录", systemImage: "text.badge.plus")
                            .font(.caption2)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(viewModel.isGeneratingOutline || viewModel.engine == nil)

                Button { viewModel.expandAllOutlineNodes() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("全部展开")

                Button { viewModel.collapseAllOutlineNodes() } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("全部折叠")

                Button { locateCurrentToken += 1 } label: {
                    Image(systemName: "scope")
                        .font(.caption2)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("定位当前页")
            }

            if hasAnyImageNode {
                HStack(spacing: 6) {
                    Text("截图缩放")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                    Slider(value: $imageThumbScale, in: 0.6...1.8, step: 0.1)
                    Text("\(Int((imageThumbScale * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(8)
    }

    private var outlineList: some View {
        ScrollViewReader { proxy in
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
                        ForEach(Array(flatRows.enumerated()), id: \.element.id) { idx, row in
                            outlineRowView(row, index: idx)
                                .id(row.id)
                                .onAppear {
                                    if hasRestoredScroll {
                                        viewModel.updateSidebarScroll(tab: .outline, index: idx)
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                }
            }
            .onAppear {
                if !hasRestoredScroll {
                    let savedIdx = viewModel.session.sidebarOutlineScroll
                    if flatRows.indices.contains(savedIdx) {
                        DispatchQueue.main.async {
                            proxy.scrollTo(flatRows[savedIdx].id, anchor: .top)
                            hasRestoredScroll = true
                        }
                    } else {
                        hasRestoredScroll = true
                    }
                }
            }
            .onChange(of: locateCurrentToken) { _, _ in
                if let match = flatRows.last(where: { $0.node.page <= viewModel.currentPage }) ?? flatRows.first {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(match.id, anchor: .center)
                    }
                }
            }
        }
    }

    private func outlineRowView(_ row: FlatOutlineRow, index: Int) -> some View {
        let range = viewModel.outlineChapterPageRange(for: row.node.id)
        let isInChapterRange = range.contains(viewModel.currentPage)
        let isExactPage = row.node.page == viewModel.currentPage
        let annotCount = viewModel.annotationCount(in: range)
        let outlineImg = viewModel.loadOutlineImage(uri: row.node.uri)

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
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
                    viewModel.jumpToPage(row.node.page, yPt: row.node.y)
                } label: {
                    HStack(spacing: 6) {
                        Text(row.node.title)
                            .font(.caption.weight((isExactPage || isInChapterRange) ? .semibold : .regular))
                            .foregroundStyle((isExactPage || isInChapterRange) ? appState.theme.accent : appState.theme.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text("\(row.node.page + 1)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if annotCount > 0 {
                    Button {
                        viewModel.annotChapterFilter = OutlineChapterFilter(
                            title: row.node.title,
                            startPage: range.lowerBound,
                            endPage: range.upperBound
                        )
                        viewModel.sidebarTab = .annots
                    } label: {
                        Text("\(annotCount)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(appState.theme.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(appState.theme.accent)
                    }
                    .buttonStyle(.plain)
                    .help("筛选本章 \(annotCount) 条批注")
                    .padding(.trailing, 4)
                }
            }

            if let outlineImg {
                Button {
                    previewImagePayload = OutlineImagePreviewPayload(title: row.node.title, image: outlineImg)
                } label: {
                    Image(uiImage: outlineImg)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220 * CGFloat(imageThumbScale), maxHeight: 72 * CGFloat(imageThumbScale))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(appState.theme.borderColor))
                }
                .buttonStyle(.plain)
                .padding(.leading, 22)
                .padding(.bottom, 4)
            }
        }
        .padding(.leading, CGFloat(min(row.depth, 5)) * 12)
        .background(
            isExactPage
                ? appState.theme.accent.opacity(0.14)
                : (isInChapterRange ? appState.theme.accent.opacity(0.06) : Color.clear),
            in: RoundedRectangle(cornerRadius: 6)
        )
        .contextMenu {
            Button {
                viewModel.jumpToPage(row.node.page, yPt: row.node.y)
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
            Button {
                viewModel.setOutlineNodeToCurrentPage(nodeId: row.node.id)
            } label: {
                Label("设为当前阅读位置", systemImage: "mappin.and.ellipse")
            }

            Divider()
            Button { viewModel.moveOutlineNodeUp(nodeId: row.node.id) } label: {
                Label("上移", systemImage: "arrow.up")
            }
            Button { viewModel.moveOutlineNodeDown(nodeId: row.node.id) } label: {
                Label("下移", systemImage: "arrow.down")
            }
            Button { viewModel.indentOutlineNode(nodeId: row.node.id) } label: {
                Label("增加缩进", systemImage: "increase.indent")
            }
            Button { viewModel.outdentOutlineNode(nodeId: row.node.id) } label: {
                Label("减少缩进", systemImage: "decrease.indent")
            }
            Button { viewModel.copyOutlineSubtree(nodeId: row.node.id) } label: {
                Label("复制子树", systemImage: "doc.on.doc")
            }

            Divider()
            Button {
                Task { await viewModel.generateSubOutline(for: row.node) }
            } label: {
                Label("生成子目录", systemImage: "list.bullet.indent")
            }
            Button {
                Task { await viewModel.extractConceptsForChapter(node: row.node) }
            } label: {
                Label("提取本章名词", systemImage: "circle.hexagongrid")
            }
            Button {
                viewModel.reflowChapter(pages: range)
            } label: {
                Label("重排本章", systemImage: "doc.plaintext")
            }
            Button {
                viewModel.restoreChapterOriginalPages(pages: range)
            } label: {
                Label("恢复本章原页", systemImage: "arrow.uturn.backward")
            }

            Divider()
            Button(role: .destructive) {
                viewModel.deleteOutlineNode(nodeId: row.node.id)
            } label: {
                Label("删除节点", systemImage: "trash")
            }
        }
    }
}

// MARK: - 2. Thumbnails Tab

private struct SidebarThumbnailsPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel
    @State private var hasRestoredScroll: Bool = false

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
                            pdfInverted: appState.settings.pdfInverted,
                            pdfPaperTint: appState.settings.pdfPaperTint,
                            theme: appState.theme,
                            onTap: { viewModel.jumpToPage(index) }
                        )
                        .id(index)
                        .onAppear {
                            if hasRestoredScroll {
                                viewModel.updateSidebarScroll(tab: .thumbs, index: index)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .onAppear {
                if !hasRestoredScroll {
                    let saved = viewModel.session.sidebarThumbsScroll
                    let target = (0..<viewModel.pageCount).contains(saved) ? saved : viewModel.currentPage
                    DispatchQueue.main.async {
                        proxy.scrollTo(target, anchor: .center)
                        hasRestoredScroll = true
                    }
                }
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
    let pdfInverted: Bool
    let pdfPaperTint: Bool
    let theme: MudTheme
    let onTap: () -> Void

    @State private var image: UIImage?

    private var taskKey: String {
        "\(sha256)-\(pageIndex)-\(engine != nil)-\(pdfInverted ? 1 : 0)-\(pdfPaperTint ? 1 : 0)"
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                ZStack {
                    if let img = image {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 150)
                            .background(pdfPaperTint ? Color(red: 0.969, green: 0.953, blue: 0.910) : Color.white)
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
        .task(id: taskKey) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        let key = "\(sha256)_\(pageIndex)_\(pdfInverted ? 1 : 0)_\(pdfPaperTint ? 1 : 0)" as NSString
        if let cached = ThumbnailRenderQueue.cache.object(forKey: key) {
            image = cached
            return
        }
        guard let pdfEngine = engine else { return }
        let idx = pageIndex
        let inv = pdfInverted
        let tint = pdfPaperTint
        let rendered: UIImage? = await withCheckedContinuation { continuation in
            ThumbnailRenderQueue.serial.async {
                let sz = pdfEngine.pageSize(at: idx)
                let scale = max(0.3, min(1.2, 220.0 / CGFloat(max(1, sz.width))))
                let thumb = pdfEngine.renderPage(at: idx, scale: scale, inverted: inv, paperTint: tint, brightness: 1.0)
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

// MARK: - 3. Annotations Tab (Unified Page Annots + Typeset Annots + Thumbnails)

private enum UnifiedSidebarAnnot: Identifiable {
    case page(StoredAnnot)
    case typeset(TypesetAnnot)

    var id: String {
        switch self {
        case .page(let a): return "p-\(a.id)"
        case .typeset(let t): return "t-\(t.id)"
        }
    }

    var pageIndex: Int {
        switch self {
        case .page(let a): return a.pageIndex
        case .typeset(let t): return t.pageIndex
        }
    }
}

private struct SidebarAnnotationsPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var filterType: String = "ALL"
    @State private var limitPreviewWidth: Bool = true
    @State private var hasRestoredScroll: Bool = false

    private let filterOptions: [(code: String, label: String)] = [
        ("ALL", "全部"),
        ("Highlight", "高亮"),
        ("Underline", "下划线"),
        ("Square", "方框"),
        ("Ink", "手写"),
        ("Stamp", "贴图"),
        ("Typeset", "译文"),
    ]

    private var filteredItems: [UnifiedSidebarAnnot] {
        var combined: [UnifiedSidebarAnnot] = []
        let chapterRange: Range<Int>? = viewModel.annotChapterFilter.map { $0.startPage..<$0.endPage }

        if filterType != "Typeset" {
            for annot in viewModel.annotations {
                if let r = chapterRange, !r.contains(annot.pageIndex) { continue }
                let matched: Bool = {
                    switch filterType {
                    case "ALL": return true
                    case "Underline": return annot.type == "Underline" || annot.type == "Squiggly"
                    default: return annot.type == filterType
                    }
                }()
                if matched { combined.append(.page(annot)) }
            }
        }

        if filterType == "ALL" || filterType == "Typeset" {
            for ta in viewModel.typesetAnnots {
                if let r = chapterRange, !r.contains(ta.pageIndex) { continue }
                combined.append(.typeset(ta))
            }
        }

        return combined.sorted { a, b in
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
                Text("共 \(filteredItems.count) 条批注")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(appState.theme.secondaryText)
                Spacer()
                Toggle("限宽预览", isOn: $limitPreviewWidth)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption2)
                    .fixedSize()
            }

            if let chap = viewModel.annotChapterFilter {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.accent)
                    Text("章节：\(chap.title) (P\(chap.startPage + 1)–\(chap.endPage))")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.primaryText)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        viewModel.annotChapterFilter = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(appState.theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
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
        ScrollViewReader { proxy in
            ScrollView {
                if filteredItems.isEmpty {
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
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                            Group {
                                switch item {
                                case .page(let annot):
                                    annotCard(annot)
                                case .typeset(let ta):
                                    typesetAnnotCard(ta)
                                }
                            }
                            .id(item.id)
                            .onAppear {
                                if hasRestoredScroll {
                                    viewModel.updateSidebarScroll(tab: .annots, index: idx)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }
            .onAppear {
                if !hasRestoredScroll {
                    let saved = viewModel.session.sidebarAnnotsScroll
                    if filteredItems.indices.contains(saved) {
                        DispatchQueue.main.async {
                            proxy.scrollTo(filteredItems[saved].id, anchor: .top)
                            hasRestoredScroll = true
                        }
                    } else {
                        hasRestoredScroll = true
                    }
                }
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
            if annot.isImageStamp { return "贴图注释" }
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

            if annot.isImageStamp, let assetId = annot.imageAssetId, let img = viewModel.loadStampImage(assetId: assetId) {
                let thumb = Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: limitPreviewWidth ? 180 : .infinity, maxHeight: limitPreviewWidth ? 84 : 180)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(appState.theme.borderColor))
                if appState.settings.imageInverted {
                    thumb.colorInvert()
                } else {
                    thumb
                }
            } else if annot.type == "Square", let rect = annot.quads.first?.rect,
                      let img = viewModel.engine?.cropPageImage(at: annot.pageIndex, rectPt: rect, scale: 1.2) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: limitPreviewWidth ? 180 : .infinity, maxHeight: limitPreviewWidth ? 76 : 160)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(appState.theme.borderColor))
            }

            Text(previewText)
                .font(.caption)
                .foregroundStyle((annot.isInk || annot.isImageStamp) ? appState.theme.secondaryText : appState.theme.primaryText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Spacer()
                if !annot.isInk && !annot.isImageStamp && !annot.contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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

    private func typesetAnnotCard(_ ta: TypesetAnnot) -> some View {
        let dotColor = Color(
            red: ta.colorRgb.count > 0 ? min(max(ta.colorRgb[0], 0), 1) : 1.0,
            green: ta.colorRgb.count > 1 ? min(max(ta.colorRgb[1], 0), 1) : 0.92,
            blue: ta.colorRgb.count > 2 ? min(max(ta.colorRgb[2], 0), 1) : 0.35
        )
        let isSelected = viewModel.selectedTypesetAnnot?.id == ta.id

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 9, height: 9)
                Text("译文·\(ta.type == "Underline" ? "下划线" : "高亮")")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Spacer()
                Text("第 \(ta.pageIndex + 1) 页")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(appState.theme.secondaryText)
            }

            Text(ta.text.isEmpty ? "（译文批注）" : ta.text)
                .font(.caption)
                .foregroundStyle(appState.theme.primaryText)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Spacer()
                if !ta.text.isEmpty {
                    Button {
                        UIPasteboard.general.string = ta.text
                        appState.showToast("已复制译文批注")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption2)
                            .foregroundStyle(appState.theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                Button(role: .destructive) {
                    viewModel.deleteTypesetAnnot(ta)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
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
            viewModel.selectedAnnot = nil
            viewModel.selectedTypesetAnnot = ta
            viewModel.jumpToPage(ta.pageIndex)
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

// MARK: - 4. Search Tab (Tag Filter + History + Cancel + Highlighted Snippets)

private struct SidebarSearchPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var searchScope: Int = 0 // 0: 本文档, 1: 全部书库
    @State private var inputText: String = ""
    @State private var selectedTags: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            searchControls
            Divider()
            if inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !viewModel.searchHistory.isEmpty {
                searchHistoryView
            } else {
                resultsArea
            }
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

                if inputText.isEmpty, let last = viewModel.searchHistory.first {
                    Button("重搜上次") {
                        inputText = last
                        triggerSearch()
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if !inputText.isEmpty {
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

            if searchScope == 1 && !appState.allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(appState.allTags, id: \.self) { tag in
                            let on = selectedTags.contains(tag)
                            Button {
                                if on { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                                if !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    triggerSearch()
                                }
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        on ? appState.theme.accent : appState.theme.elevatedBackground,
                                        in: Capsule()
                                    )
                                    .foregroundStyle(on ? Color.white : appState.theme.primaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
                if viewModel.isSearching {
                    Button("取消") {
                        viewModel.cancelSearch()
                    }
                    .font(.caption2)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if searchScope == 0 && !viewModel.inDocHits.isEmpty {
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

    private var searchHistoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("最近搜索")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(appState.theme.secondaryText)
                    Spacer()
                    Button("清空") {
                        viewModel.clearSearchHistory()
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(appState.theme.secondaryText)
                }
                .padding(.horizontal, 4)

                ForEach(viewModel.searchHistory, id: \.self) { term in
                    Button {
                        inputText = term
                        triggerSearch()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption2)
                                .foregroundStyle(appState.theme.secondaryText)
                            Text(term)
                                .font(.caption)
                                .foregroundStyle(appState.theme.primaryText)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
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
                            Text(highlightedSnippet(hit.snippet, query: viewModel.searchQuery))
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
                            Text(highlightedSnippet(hit.snippet, query: viewModel.searchQuery))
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

    private func highlightedSnippet(_ text: String, query: String) -> AttributedString {
        var attr = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return attr }
        var searchRange = attr.startIndex..<attr.endIndex
        while let found = attr[searchRange].range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            attr[found].swiftUI.backgroundColor = Color.yellow.opacity(0.45)
            attr[found].swiftUI.foregroundColor = appState.theme.primaryText
            if found.upperBound >= attr.endIndex { break }
            searchRange = found.upperBound..<attr.endIndex
        }
        return attr
    }

    private func triggerSearch() {
        if searchScope == 0 {
            viewModel.runInDocSearch(inputText)
        } else {
            viewModel.runCrossDocSearch(inputText, documents: appState.documents, requiredTags: selectedTags)
        }
    }
}
