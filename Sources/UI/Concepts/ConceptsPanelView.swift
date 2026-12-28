import SwiftUI

public struct ConceptsPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let engine: PdfEngine?
    public let currentPage: Int
    public let onJumpToPage: (Int) -> Void

    private enum DisplayMode: String, CaseIterable {
        case canvas = "画布"
        case list = "列表"
    }

    @State private var graph: ConceptGraph = .empty
    @State private var displayMode: DisplayMode = .canvas
    @State private var searchText: String = ""
    @State private var selectedConcept: String?

    private enum ActiveSheet: Identifiable {
        case extractPreview(id: UUID, result: ExtractedConceptsResult)
        case manualAdd
        case merge(source: String)

        var id: String {
            switch self {
            case .extractPreview(let id, _): return "extract-\(id.uuidString)"
            case .manualAdd: return "manual-add"
            case .merge(let source): return "merge-\(source)"
            }
        }
    }

    private enum ActiveAlert {
        case deleteConcept(String)
        case extractError(String)
    }

    @State private var isExtracting: Bool = false
    @State private var activeSheet: ActiveSheet?
    @State private var activeAlert: ActiveAlert?

    public init(
        document: LibraryDoc,
        engine: PdfEngine?,
        currentPage: Int,
        onJumpToPage: @escaping (Int) -> Void
    ) {
        self.document = document
        self.engine = engine
        self.currentPage = currentPage
        self.onJumpToPage = onJumpToPage
    }

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar
            searchBar
            Divider()
            mainContent
            if let name = selectedConcept, allConceptNames.contains(name) {
                Divider()
                ConceptDetailDrawer(
                    conceptName: name,
                    graph: graph,
                    allConceptNames: allConceptNames,
                    theme: appState.theme,
                    onJumpToPage: onJumpToPage,
                    onSelectConcept: { selectedConcept = $0 },
                    onSetImportance: { level in
                        appState.workspaceRepo.setConceptImportance(
                            sha256: document.sha256,
                            name: name,
                            level: level
                        )
                        reloadGraph()
                    },
                    onRequestMerge: { activeSheet = .merge(source: name) },
                    onRequestDelete: { activeAlert = .deleteConcept(name) },
                    onClose: { selectedConcept = nil }
                )
            }
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            reloadGraph()
        }
        .onChange(of: document.sha256) { _, _ in
            selectedConcept = nil
            reloadGraph()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .extractPreview(_, let extracted):
                ConceptExtractPreviewSheet(
                    pageIndex: currentPage,
                    extracted: extracted,
                    onConfirm: { defs, rels in
                        importExtracted(definitions: defs, relations: rels)
                        activeSheet = nil
                    },
                    onCancel: { activeSheet = nil }
                )
                .environmentObject(appState)
            case .manualAdd:
                ManualAddConceptSheet(
                    existingConcepts: allConceptNames,
                    defaultPage: currentPage,
                    onAddDefinition: { def in
                        appState.workspaceRepo.upsertConceptDefinition(sha256: document.sha256, def: def)
                        reloadGraph()
                        selectedConcept = def.name
                    },
                    onAddRelation: { rel in
                        appState.workspaceRepo.upsertConceptRelation(sha256: document.sha256, rel: rel)
                        reloadGraph()
                        selectedConcept = rel.source
                    }
                )
                .environmentObject(appState)
            case .merge(let source):
                MergeConceptSheet(
                    sourceName: source,
                    candidates: allConceptNames.filter { $0 != source },
                    onMerge: { target in
                        appState.workspaceRepo.mergeConcept(
                            sha256: document.sha256,
                            source: source,
                            target: target
                        )
                        activeSheet = nil
                        reloadGraph()
                        selectedConcept = target
                        appState.showToast("已将「\(source)」合并到「\(target)」")
                    }
                )
                .environmentObject(appState)
            }
        }
        .alert(alertTitle, isPresented: Binding(
            get: { activeAlert != nil },
            set: { if !$0 { activeAlert = nil } }
        )) {
            switch activeAlert {
            case .deleteConcept(let name):
                Button("取消", role: .cancel) { activeAlert = nil }
                Button("删除", role: .destructive) {
                    appState.workspaceRepo.deleteConcept(sha256: document.sha256, name: name)
                    if selectedConcept == name { selectedConcept = nil }
                    activeAlert = nil
                    reloadGraph()
                    appState.showToast("已删除名词「\(name)」")
                }
            case .extractError:
                Button("知道了", role: .cancel) { activeAlert = nil }
            case nil:
                EmptyView()
            }
        } message: {
            Text(alertMessage)
        }
    }

    // MARK: - Subviews

    private var topToolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("名词图谱")
                    .font(.headline)
                    .foregroundStyle(appState.theme.primaryText)

                Text("\(allConceptNames.count)")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(appState.theme.accent.opacity(0.14), in: Capsule())
                    .foregroundStyle(appState.theme.accent)

                Spacer()

                Picker("视图模式", selection: $displayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 118)
            }

            HStack(spacing: 8) {
                Button {
                    extractCurrentPageConcepts()
                } label: {
                    HStack(spacing: 5) {
                        if isExtracting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "text.magnifyingglass")
                        }
                        Text(isExtracting ? "提取中..." : "提取本页名词")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isExtracting)

                Button {
                    activeSheet = .manualAdd
                } label: {
                    Label("新增", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(appState.theme.surfaceBackground)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
            TextField("筛选名词、摘录或关系...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.callout)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(appState.theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var mainContent: some View {
        if allConceptNames.isEmpty {
            emptyStateView
        } else if filteredConceptNames.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(appState.theme.secondaryText)
                Text("没有匹配「\(searchText)」的名词")
                    .font(.subheadline)
                    .foregroundStyle(appState.theme.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayMode == .canvas {
            ConceptGraphCanvasView(
                names: filteredConceptNames,
                graph: graph,
                selectedConcept: selectedConcept,
                theme: appState.theme,
                onSelect: { name in
                    selectedConcept = name
                },
                onMoveNode: { name, pt in
                    graph.positions[name] = pt
                    appState.workspaceRepo.saveConceptPosition(
                        sha256: document.sha256,
                        name: name,
                        x: pt.x,
                        y: pt.y
                    )
                }
            )
        } else {
            ConceptListView(
                names: filteredConceptNames,
                graph: graph,
                selectedConcept: selectedConcept,
                theme: appState.theme,
                onSelect: { selectedConcept = $0 },
                onJumpToPage: onJumpToPage
            )
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "circle.hexagongrid")
                .font(.system(size: 38))
                .foregroundStyle(appState.theme.secondaryText)
            Text("当前文档尚无名词记录")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(appState.theme.primaryText)
            Text("可点击「提取本页名词」从第 \(currentPage + 1) 页文本提取候选，或点击「新增」手工建立概念与关系。")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Computed Data

    private var allConceptNames: [String] {
        var set = Set<String>()
        for def in graph.definitions where !def.name.isEmpty {
            set.insert(def.name)
        }
        for rel in graph.relations {
            if !rel.source.isEmpty { set.insert(rel.source) }
            if !rel.target.isEmpty { set.insert(rel.target) }
        }
        let minPage = Dictionary(grouping: graph.definitions, by: \.name)
            .mapValues { defs in defs.map(\.page).min() ?? Int.max }

        return set.sorted { lhs, rhs in
            let li = graph.importance[lhs] ?? 1
            let ri = graph.importance[rhs] ?? 1
            if li != ri { return li > ri }
            let lp = minPage[lhs] ?? Int.max
            let rp = minPage[rhs] ?? Int.max
            if lp != rp { return lp < rp }
            return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
        }
    }

    private var filteredConceptNames: [String] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allConceptNames }
        return allConceptNames.filter { name in
            if name.lowercased().contains(q) { return true }
            if graph.aliases.contains(where: { $0.value == name && $0.key.lowercased().contains(q) }) {
                return true
            }
            if graph.definitions.contains(where: { $0.name == name && $0.quote.lowercased().contains(q) }) {
                return true
            }
            if graph.relations.contains(where: {
                ($0.source == name || $0.target == name)
                    && ($0.label.lowercased().contains(q) || $0.reason.lowercased().contains(q))
            }) {
                return true
            }
            return false
        }
    }

    // MARK: - Actions

    private func reloadGraph() {
        graph = appState.workspaceRepo.loadConceptGraph(sha256: document.sha256)
    }

    private func extractCurrentPageConcepts() {
        guard !isExtracting else { return }
        let nativeText = (engine?.extractPagePlainText(at: currentPage) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pageText: String
        if !nativeText.isEmpty {
            pageText = nativeText
        } else if let ocr = appState.readerRepo.loadOcrPageText(sha256: document.sha256, pageIndex: currentPage) {
            pageText = ocr.lines.map(\.text).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            pageText = ""
        }

        guard !pageText.isEmpty else {
            activeAlert = .extractError("第 \(currentPage + 1) 页未读取到可用文本，无法提取名词。")
            return
        }

        let settings = appState.settings
        let pageIdx = currentPage
        isExtracting = true
        Task {
            do {
                let result = try await LlmClient.extractConcepts(
                    settings: settings,
                    pageIndex: pageIdx,
                    pageText: pageText
                )
                isExtracting = false
                if result.definitions.isEmpty && result.relations.isEmpty {
                    activeAlert = .extractError("第 \(pageIdx + 1) 页未提取出候选名词或关系。")
                } else {
                    activeSheet = .extractPreview(id: UUID(), result: result)
                }
            } catch {
                isExtracting = false
                activeAlert = .extractError(error.localizedDescription)
            }
        }
    }

    private var alertTitle: String {
        switch activeAlert {
        case .deleteConcept: return "删除名词"
        case .extractError: return "提取失败"
        case nil: return ""
        }
    }

    private var alertMessage: String {
        switch activeAlert {
        case .deleteConcept(let name):
            return "确认删除「\(name)」及其全部定义、关联关系和坐标记录？"
        case .extractError(let msg):
            return msg
        case nil:
            return ""
        }
    }

    private func importExtracted(definitions: [ConceptDefinition], relations: [ConceptRelation]) {
        for def in definitions {
            appState.workspaceRepo.upsertConceptDefinition(sha256: document.sha256, def: def)
        }
        for rel in relations {
            appState.workspaceRepo.upsertConceptRelation(sha256: document.sha256, rel: rel)
        }
        reloadGraph()
        if let first = definitions.first?.name {
            selectedConcept = first
        }
        appState.showToast("已入库 \(definitions.count) 个名词、\(relations.count) 条关系")
    }
}

// MARK: - Graph Canvas View

private struct ConceptGraphCanvasView: View {
    let names: [String]
    let graph: ConceptGraph
    let selectedConcept: String?
    let theme: MudTheme
    let onSelect: (String) -> Void
    let onMoveNode: (String, Point2D) -> Void

    @State private var pan: CGSize = .zero
    @State private var panDragDelta: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var pinchBaseZoom: CGFloat?
    @State private var draggingNode: String?
    @State private var nodeDragTranslation: CGSize = .zero

    private let minZoom: CGFloat = 0.45
    private let maxZoom: CGFloat = 2.0

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let resolvedPositions = computePositions()
            let visibleSet = Set(names)
            let visibleRelations = graph.relations.filter {
                visibleSet.contains($0.source) && visibleSet.contains($0.target)
            }

            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(backgroundPanGesture)

                    edgesCanvas(
                        size: geo.size,
                        center: center,
                        positions: resolvedPositions,
                        relations: visibleRelations
                    )

                    ForEach(names, id: \.self) { name in
                        let worldPt = effectiveWorldPosition(for: name, basePositions: resolvedPositions)
                        let screenPt = worldToScreen(worldPt, center: center)
                        ConceptNodeChip(
                            name: name,
                            importance: graph.importance[name] ?? 1,
                            firstPage: firstPage(for: name),
                            isSelected: selectedConcept == name,
                            isDragging: draggingNode == name,
                            zoom: zoom,
                            theme: theme
                        )
                        .position(screenPt)
                        .onTapGesture {
                            onSelect(name)
                        }
                        .gesture(nodeDragGesture(for: name, basePositions: resolvedPositions))
                    }
                }
                .simultaneousGesture(pinchGesture)
                .coordinateSpace(name: "conceptCanvas")
                .clipped()

                canvasControls
                    .padding(10)
            }
            .background(theme.canvasBackground)
        }
    }

    private func edgesCanvas(
        size: CGSize,
        center: CGPoint,
        positions: [String: Point2D],
        relations: [ConceptRelation]
    ) -> some View {
        let pairCounts = buildPairCounts(relations)
        return Canvas { ctx, _ in
            // 淡网格背景点
            let gridStep = max(24, 36 * zoom)
            let rawOffsetX = (center.x + pan.width + panDragDelta.width).truncatingRemainder(dividingBy: gridStep)
            let rawOffsetY = (center.y + pan.height + panDragDelta.height).truncatingRemainder(dividingBy: gridStep)
            let offsetX = rawOffsetX < 0 ? rawOffsetX + gridStep : rawOffsetX
            let offsetY = rawOffsetY < 0 ? rawOffsetY + gridStep : rawOffsetY
            var gx = offsetX
            while gx < size.width {
                var gy = offsetY
                while gy < size.height {
                    let dot = CGRect(x: gx - 1, y: gy - 1, width: 2, height: 2)
                    ctx.fill(Path(ellipseIn: dot), with: .color(theme.borderColor))
                    gy += gridStep
                }
                gx += gridStep
            }

            // 有向边与标签
            for rel in relations {
                guard positions[rel.source] != nil, positions[rel.target] != nil else { continue }
                let sp = worldToScreen(effectiveWorldPosition(for: rel.source, basePositions: positions), center: center)
                let tp = worldToScreen(effectiveWorldPosition(for: rel.target, basePositions: positions), center: center)
                let dx = tp.x - sp.x
                let dy = tp.y - sp.y
                let dist = hypot(dx, dy)
                guard dist > 12 else { continue }

                let ux = dx / dist
                let uy = dy / dist
                let startTrim = min(36 * zoom, dist * 0.25)
                let endTrim = min(40 * zoom, dist * 0.30)
                let p0 = CGPoint(x: sp.x + ux * startTrim, y: sp.y + uy * startTrim)
                let p1 = CGPoint(x: tp.x - ux * endTrim, y: tp.y - uy * endTrim)

                let isReversePresent = (pairCounts["\(rel.target)->\(rel.source)"] ?? 0) > 0
                let curveOffset: CGFloat = isReversePresent ? 22 * zoom : 0
                let midRaw = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
                let ctrl = CGPoint(x: midRaw.x - uy * curveOffset, y: midRaw.y + ux * curveOffset)

                let highlighted = selectedConcept == rel.source || selectedConcept == rel.target
                let strokeColor = highlighted ? theme.accent : theme.secondaryText.opacity(0.65)
                let lineWidth: CGFloat = highlighted ? 2.0 : 1.3

                var path = Path()
                path.move(to: p0)
                if curveOffset == 0 {
                    path.addLine(to: p1)
                } else {
                    path.addQuadCurve(to: p1, control: ctrl)
                }
                ctx.stroke(path, with: .color(strokeColor), lineWidth: lineWidth)

                // 箭头
                let tanX = p1.x - (curveOffset == 0 ? p0.x : ctrl.x)
                let tanY = p1.y - (curveOffset == 0 ? p0.y : ctrl.y)
                let tanLen = max(0.001, hypot(tanX, tanY))
                let ax = tanX / tanLen
                let ay = tanY / tanLen
                let arrowLen = 8.0 * max(0.75, min(zoom, 1.25))
                let arrowWing = 4.2 * max(0.75, min(zoom, 1.25))

                var arrow = Path()
                arrow.move(to: p1)
                arrow.addLine(to: CGPoint(
                    x: p1.x - ax * arrowLen - ay * arrowWing,
                    y: p1.y - ay * arrowLen + ax * arrowWing
                ))
                arrow.addLine(to: CGPoint(
                    x: p1.x - ax * arrowLen + ay * arrowWing,
                    y: p1.y - ay * arrowLen - ax * arrowWing
                ))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(strokeColor))

                // 关系标签
                if !rel.label.isEmpty && zoom >= 0.55 {
                    let labelCenter: CGPoint
                    if curveOffset == 0 {
                        labelCenter = midRaw
                    } else {
                        labelCenter = CGPoint(
                            x: 0.25 * p0.x + 0.5 * ctrl.x + 0.25 * p1.x,
                            y: 0.25 * p0.y + 0.5 * ctrl.y + 0.25 * p1.y
                        )
                    }
                    let labelText = Text(rel.label)
                        .font(.system(size: max(9, 10.5 * min(zoom, 1.15)), weight: highlighted ? .semibold : .regular))
                        .foregroundColor(highlighted ? theme.accent : theme.secondaryText)
                    let resolved = ctx.resolve(labelText)
                    let measured = resolved.measure(in: CGSize(width: 140, height: 24))
                    let bgRect = CGRect(
                        x: labelCenter.x - measured.width / 2 - 5,
                        y: labelCenter.y - measured.height / 2 - 2,
                        width: measured.width + 10,
                        height: measured.height + 4
                    )
                    let pill = Path(roundedRect: bgRect, cornerRadius: 5)
                    ctx.fill(pill, with: .color(theme.surfaceBackground.opacity(0.92)))
                    ctx.stroke(pill, with: .color(highlighted ? theme.accent.opacity(0.45) : theme.borderColor), lineWidth: 0.8)
                    ctx.draw(resolved, at: labelCenter, anchor: .center)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private var canvasControls: some View {
        HStack(spacing: 4) {
            Button {
                zoom = max(minZoom, zoom - 0.15)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)

            Button {
                zoom = 1.0
                pan = .zero
                panDragDelta = .zero
            } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 38)
            }
            .buttonStyle(.borderless)

            Button {
                zoom = min(maxZoom, zoom + 0.15)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(theme.surfaceBackground.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
    }

    private var backgroundPanGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                panDragDelta = value.translation
            }
            .onEnded { value in
                pan = CGSize(
                    width: pan.width + value.translation.width,
                    height: pan.height + value.translation.height
                )
                panDragDelta = .zero
            }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                let base = pinchBaseZoom ?? zoom
                if pinchBaseZoom == nil { pinchBaseZoom = zoom }
                zoom = min(max(base * scale, minZoom), maxZoom)
            }
            .onEnded { _ in
                pinchBaseZoom = nil
            }
    }

    private func nodeDragGesture(for name: String, basePositions: [String: Point2D]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("conceptCanvas"))
            .onChanged { value in
                draggingNode = name
                nodeDragTranslation = value.translation
            }
            .onEnded { value in
                let base = basePositions[name] ?? Point2D(x: 0, y: 0)
                let next = Point2D(
                    x: base.x + Double(value.translation.width / zoom),
                    y: base.y + Double(value.translation.height / zoom)
                )
                draggingNode = nil
                nodeDragTranslation = .zero
                onMoveNode(name, next)
            }
    }

    private func computePositions() -> [String: Point2D] {
        var result: [String: Point2D] = [:]
        let count = names.count
        guard count > 0 else { return result }

        if count <= 10 {
            let radius = count == 1 ? 0.0 : max(110.0, Double(count) * 24.0)
            for (i, name) in names.enumerated() {
                if let saved = graph.positions[name] {
                    result[name] = saved
                } else {
                    let angle = (2.0 * Double.pi * Double(i)) / Double(count) - Double.pi / 2.0
                    result[name] = Point2D(x: cos(angle) * radius, y: sin(angle) * radius * 0.78)
                }
            }
        } else {
            let cols = max(3, Int(ceil(sqrt(Double(count)))))
            let rows = Int(ceil(Double(count) / Double(cols)))
            let cellW = 156.0
            let cellH = 82.0
            for (i, name) in names.enumerated() {
                if let saved = graph.positions[name] {
                    result[name] = saved
                } else {
                    let col = i % cols
                    let row = i / cols
                    let x = (Double(col) - Double(cols - 1) / 2.0) * cellW
                    let y = (Double(row) - Double(rows - 1) / 2.0) * cellH
                    result[name] = Point2D(x: x, y: y)
                }
            }
        }
        return result
    }

    private func effectiveWorldPosition(for name: String, basePositions: [String: Point2D]) -> Point2D {
        let base = basePositions[name] ?? Point2D(x: 0, y: 0)
        guard draggingNode == name else { return base }
        return Point2D(
            x: base.x + Double(nodeDragTranslation.width / zoom),
            y: base.y + Double(nodeDragTranslation.height / zoom)
        )
    }

    private func worldToScreen(_ pt: Point2D, center: CGPoint) -> CGPoint {
        CGPoint(
            x: center.x + pan.width + panDragDelta.width + CGFloat(pt.x) * zoom,
            y: center.y + pan.height + panDragDelta.height + CGFloat(pt.y) * zoom
        )
    }

    private func firstPage(for name: String) -> Int? {
        graph.definitions.filter { $0.name == name }.map(\.page).min()
    }

    private func buildPairCounts(_ relations: [ConceptRelation]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for rel in relations {
            counts["\(rel.source)->\(rel.target)", default: 0] += 1
        }
        return counts
    }
}

private struct ConceptNodeChip: View {
    let name: String
    let importance: Int
    let firstPage: Int?
    let isSelected: Bool
    let isDragging: Bool
    let zoom: CGFloat
    let theme: MudTheme

    var body: some View {
        let clampedLevel = min(max(importance, 1), 3)
        let borderColor: Color = isSelected ? theme.accent : (clampedLevel >= 3 ? Color.orange.opacity(0.85) : theme.borderColor)
        let bgColor: Color = isSelected ? theme.accent.opacity(0.16) : theme.surfaceBackground

        HStack(spacing: 5) {
            if clampedLevel >= 2 {
                HStack(spacing: 1) {
                    ForEach(0..<clampedLevel, id: \.self) { _ in
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Color.orange)
                    }
                }
            }
            Text(name)
                .font(.system(size: clampedLevel == 3 ? 13 : 12, weight: isSelected || clampedLevel == 3 ? .semibold : .medium))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1)
            if let page = firstPage {
                Text("P.\(page + 1)")
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(bgColor, in: RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(borderColor, lineWidth: isSelected ? 2 : 1)
        )
        .shadow(color: Color.black.opacity(isDragging ? 0.18 : 0.08), radius: isDragging ? 6 : 2, y: 1)
        .scaleEffect(max(0.65, min(zoom, 1.35)))
    }
}

// MARK: - List View

private struct ConceptListView: View {
    let names: [String]
    let graph: ConceptGraph
    let selectedConcept: String?
    let theme: MudTheme
    let onSelect: (String) -> Void
    let onJumpToPage: (Int) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    conceptRow(name)
                }
            }
            .padding(12)
        }
        .background(theme.canvasBackground)
    }

    private func conceptRow(_ name: String) -> some View {
        let defs = graph.definitions.filter { $0.name == name }
        let relCount = graph.relations.filter { $0.source == name || $0.target == name }.count
        let aliases = graph.aliases.filter { $0.value == name }.map(\.key).sorted()
        let level = min(max(graph.importance[name] ?? 1, 1), 3)
        let isSelected = selectedConcept == name

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)

                HStack(spacing: 1) {
                    ForEach(0..<level, id: \.self) { _ in
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color.orange)
                    }
                }

                Spacer()

                if let firstPage = defs.map(\.page).min() {
                    Button("第 \(firstPage + 1) 页") {
                        onJumpToPage(firstPage)
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            if !aliases.isEmpty {
                Text("别名：\(aliases.joined(separator: "、"))")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }

            if let quote = defs.first(where: { !$0.quote.isEmpty })?.quote {
                Text(quote)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                Text("定义 \(defs.count)")
                Text("关系 \(relCount)")
            }
            .font(.caption2)
            .foregroundStyle(theme.secondaryText)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? theme.accent.opacity(0.10) : theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isSelected ? theme.accent : theme.borderColor, lineWidth: isSelected ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect(name)
        }
    }
}

// MARK: - Detail Drawer

private struct ConceptDetailDrawer: View {
    let conceptName: String
    let graph: ConceptGraph
    let allConceptNames: [String]
    let theme: MudTheme
    let onJumpToPage: (Int) -> Void
    let onSelectConcept: (String) -> Void
    let onSetImportance: (Int) -> Void
    let onRequestMerge: () -> Void
    let onRequestDelete: () -> Void
    let onClose: () -> Void

    var body: some View {
        let defs = graph.definitions.filter { $0.name == conceptName }
        let outRels = graph.relations.filter { $0.source == conceptName }
        let inRels = graph.relations.filter { $0.target == conceptName }
        let aliases = graph.aliases.filter { $0.value == conceptName }.map(\.key).sorted()
        let level = min(max(graph.importance[conceptName] ?? 1, 1), 3)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(conceptName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)

                HStack(spacing: 2) {
                    ForEach(1...3, id: \.self) { star in
                        Button {
                            onSetImportance(star)
                        } label: {
                            Image(systemName: star <= level ? "star.fill" : "star")
                                .font(.caption)
                                .foregroundStyle(star <= level ? Color.orange : theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                if allConceptNames.count > 1 {
                    Button {
                        onRequestMerge()
                    } label: {
                        Label("合并", systemImage: "arrow.triangle.merge")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button(role: .destructive) {
                    onRequestDelete()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
            }

            if !aliases.isEmpty {
                Text("别名：\(aliases.joined(separator: "、"))")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !defs.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("定义与摘录 (\(defs.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)
                            ForEach(Array(defs.enumerated()), id: \.offset) { _, def in
                                Button {
                                    onJumpToPage(def.page)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text("第 \(def.page + 1) 页")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(theme.accent)
                                            if def.mention {
                                                Text("提及")
                                                    .font(.caption2)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(theme.borderColor, in: Capsule())
                                                    .foregroundStyle(theme.secondaryText)
                                            }
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                                .font(.caption2)
                                                .foregroundStyle(theme.accent)
                                        }
                                        if !def.quote.isEmpty {
                                            Text(def.quote)
                                                .font(.caption)
                                                .foregroundStyle(theme.primaryText)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if !outRels.isEmpty || !inRels.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("关联关系 (\(outRels.count + inRels.count))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryText)

                            ForEach(Array(outRels.enumerated()), id: \.offset) { _, rel in
                                relationRow(
                                    direction: "→",
                                    peer: rel.target,
                                    label: rel.label,
                                    reason: rel.reason
                                )
                            }
                            ForEach(Array(inRels.enumerated()), id: \.offset) { _, rel in
                                relationRow(
                                    direction: "←",
                                    peer: rel.source,
                                    label: rel.label,
                                    reason: rel.reason
                                )
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 210)
        }
        .padding(12)
        .background(theme.surfaceBackground)
    }

    private func relationRow(direction: String, peer: String, label: String, reason: String) -> some View {
        Button {
            onSelectConcept(peer)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(direction)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(theme.accent)
                    Text(label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(theme.accent.opacity(0.12), in: Capsule())
                        .foregroundStyle(theme.accent)
                    Text(peer)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                    Spacer()
                }
                if !reason.isEmpty {
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Extract Preview Sheet

private struct ConceptExtractPreviewSheet: View {
    @EnvironmentObject private var appState: AppState

    let pageIndex: Int
    let extracted: ExtractedConceptsResult
    let onConfirm: ([ConceptDefinition], [ConceptRelation]) -> Void
    let onCancel: () -> Void

    @State private var selectedDefIndices: Set<Int>
    @State private var selectedRelIndices: Set<Int>

    init(
        pageIndex: Int,
        extracted: ExtractedConceptsResult,
        onConfirm: @escaping ([ConceptDefinition], [ConceptRelation]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.pageIndex = pageIndex
        self.extracted = extracted
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _selectedDefIndices = State(initialValue: Set(extracted.definitions.indices))
        _selectedRelIndices = State(initialValue: Set(extracted.relations.indices))
    }

    var body: some View {
        NavigationStack {
            List {
                if !extracted.definitions.isEmpty {
                    Section("候选名词 (\(selectedDefIndices.count)/\(extracted.definitions.count))") {
                        ForEach(Array(extracted.definitions.enumerated()), id: \.offset) { idx, def in
                            let checked = selectedDefIndices.contains(idx)
                            Button {
                                if checked { selectedDefIndices.remove(idx) } else { selectedDefIndices.insert(idx) }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? appState.theme.accent : Color.secondary)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(def.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(appState.theme.primaryText)
                                        if !def.quote.isEmpty {
                                            Text(def.quote)
                                                .font(.caption)
                                                .foregroundStyle(appState.theme.secondaryText)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !extracted.relations.isEmpty {
                    Section("候选关系 (\(selectedRelIndices.count)/\(extracted.relations.count))") {
                        ForEach(Array(extracted.relations.enumerated()), id: \.offset) { idx, rel in
                            let checked = selectedRelIndices.contains(idx)
                            Button {
                                if checked { selectedRelIndices.remove(idx) } else { selectedRelIndices.insert(idx) }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? appState.theme.accent : Color.secondary)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(rel.source) —[\(rel.label)]→ \(rel.target)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(appState.theme.primaryText)
                                        if !rel.reason.isEmpty {
                                            Text(rel.reason)
                                                .font(.caption)
                                                .foregroundStyle(appState.theme.secondaryText)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("第 \(pageIndex + 1) 页提取结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认入库") {
                        let defs = extracted.definitions.indices
                            .filter { selectedDefIndices.contains($0) }
                            .map { extracted.definitions[$0] }
                        let rels = extracted.relations.indices
                            .filter { selectedRelIndices.contains($0) }
                            .map { extracted.relations[$0] }
                        onConfirm(defs, rels)
                    }
                    .disabled(selectedDefIndices.isEmpty && selectedRelIndices.isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Manual Add Sheet

private struct ManualAddConceptSheet: View {
    @Environment(\.dismiss) private var dismiss

    let existingConcepts: [String]
    let defaultPage: Int
    let onAddDefinition: (ConceptDefinition) -> Void
    let onAddRelation: (ConceptRelation) -> Void

    private enum AddTab: String, CaseIterable {
        case concept = "新增名词"
        case relation = "新增关系"
    }

    @State private var tab: AddTab = .concept
    @State private var nameText: String = ""
    @State private var pageOneBased: Int
    @State private var quoteText: String = ""
    @State private var isMention: Bool = false

    @State private var sourceText: String = ""
    @State private var targetText: String = ""
    @State private var labelText: String = "相关"
    @State private var reasonText: String = ""

    private let relationPresets = ["包含", "依赖", "推导", "对比", "等价", "相关"]

    init(
        existingConcepts: [String],
        defaultPage: Int,
        onAddDefinition: @escaping (ConceptDefinition) -> Void,
        onAddRelation: @escaping (ConceptRelation) -> Void
    ) {
        self.existingConcepts = existingConcepts
        self.defaultPage = defaultPage
        self.onAddDefinition = onAddDefinition
        self.onAddRelation = onAddRelation
        _pageOneBased = State(initialValue: max(1, defaultPage + 1))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $tab) {
                        ForEach(AddTab.allCases, id: \.self) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if tab == .concept {
                    Section("名词定义") {
                        TextField("名词名称", text: $nameText)
                        Stepper("所在页码：第 \(pageOneBased) 页", value: $pageOneBased, in: 1...9999)
                        Toggle("仅作为提及位置", isOn: $isMention)
                        TextField("原文摘录或定义（可选）", text: $quoteText, axis: .vertical)
                            .lineLimit(3...6)
                    }
                } else {
                    Section("关系端点") {
                        TextField("起点名词", text: $sourceText)
                        if !existingConcepts.isEmpty {
                            conceptQuickPicker(title: "选择已有起点") { sourceText = $0 }
                        }
                        TextField("终点名词", text: $targetText)
                        if !existingConcepts.isEmpty {
                            conceptQuickPicker(title: "选择已有终点") { targetText = $0 }
                        }
                    }
                    Section("关系说明") {
                        TextField("关系标签（如：推导、包含）", text: $labelText)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(relationPresets, id: \.self) { preset in
                                    Button(preset) {
                                        labelText = preset
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        TextField("关系依据（可选）", text: $reasonText, axis: .vertical)
                            .lineLimit(2...5)
                    }
                }
            }
            .navigationTitle("手工添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        submit()
                    }
                    .disabled(!canSubmit)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func conceptQuickPicker(title: String, onPick: @escaping (String) -> Void) -> some View {
        Menu(title) {
            ForEach(existingConcepts, id: \.self) { item in
                Button(item) { onPick(item) }
            }
        }
        .font(.caption)
    }

    private var canSubmit: Bool {
        if tab == .concept {
            return !nameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let s = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !s.isEmpty && !t.isEmpty && s != t
    }

    private func submit() {
        if tab == .concept {
            let cleanName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else { return }
            let def = ConceptDefinition(
                name: cleanName,
                page: max(0, pageOneBased - 1),
                rects: [],
                quote: quoteText.trimmingCharacters(in: .whitespacesAndNewlines),
                mention: isMention
            )
            onAddDefinition(def)
        } else {
            let s = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            let t = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            let l = labelText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, !t.isEmpty, s != t else { return }
            let rel = ConceptRelation(
                source: s,
                target: t,
                label: l.isEmpty ? "相关" : l,
                reason: reasonText.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            onAddRelation(rel)
        }
        dismiss()
    }
}

// MARK: - Merge Sheet

private struct MergeConceptSheet: View {
    @Environment(\.dismiss) private var dismiss

    let sourceName: String
    let candidates: [String]
    let onMerge: (String) -> Void

    @State private var filterText: String = ""

    private var filteredCandidates: [String] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return candidates }
        return candidates.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("将「\(sourceName)」合并为别名，并迁移其全部定义与关系到：") {
                    ForEach(filteredCandidates, id: \.self) { target in
                        Button {
                            onMerge(target)
                        } label: {
                            HStack {
                                Text(target)
                                Spacer()
                                Image(systemName: "arrow.triangle.merge")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .searchable(text: $filterText, prompt: "搜索目标名词")
            .navigationTitle("合并名词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
