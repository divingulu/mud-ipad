import SwiftUI
import UIKit

public struct ReaderScreen: View {
    public let document: LibraryDoc

    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel: ReaderViewModel

    @State private var toolbarHidden = false
    @State private var showPageJumpAlert: Bool = false
    @State private var pageJumpInput: String = ""
    @State private var showCropPopover: Bool = false

    public init(document: LibraryDoc) {
        self.document = document
        _viewModel = StateObject(wrappedValue: ReaderViewModel(document: document))
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !toolbarHidden {
                ReaderTopToolbar(
                    viewModel: viewModel,
                    showCropPopover: $showCropPopover,
                    onRequestPageJump: {
                        pageJumpInput = "\(viewModel.currentPage + 1)"
                        showPageJumpAlert = true
                    },
                    onHide: { toolbarHidden = true }
                )
                Divider()
            }
            workspaceBody.overlay(alignment: .topTrailing) {
                if toolbarHidden {
                    Button { toolbarHidden = false } label: {
                        Image(systemName: "chevron.down")
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("显示工具栏")
                    .padding(6)
                }
            }
        }
        .background(appState.theme.canvasBackground)
        .task(id: document.sha256) {
            let jump = appState.pendingJumpPage
            appState.pendingJumpPage = nil
            viewModel.load(appState: appState, initialPage: jump)
        }
        .onChange(of: appState.pendingJumpPage) { _, nextPage in
            guard let page = nextPage else { return }
            appState.pendingJumpPage = nil
            viewModel.jumpToPage(page)
        }
        .onDisappear {
            viewModel.cancelRecognition()
            viewModel.saveSessionNow()
        }
        .alert("跳转到指定页", isPresented: $showPageJumpAlert) {
            TextField("页码 (1–\(max(1, viewModel.pageCount)))", text: $pageJumpInput)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let parsed = Int(pageJumpInput.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    viewModel.jumpToPage(max(1, parsed) - 1)
                }
            }
        } message: {
            Text("当前共 \(max(1, viewModel.pageCount)) 页")
        }
    }

    private var workspaceBody: some View {
        HStack(spacing: 0) {
            if viewModel.showSidebar {
                ReaderSidebarView(viewModel: viewModel)
                    .frame(width: 280)
                Divider()
            }

            ReaderCanvasPane(viewModel: viewModel)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if viewModel.isSplitReading {
                Divider()
                SplitReaderPane(
                    initialDoc: viewModel.splitDocument ?? document,
                    onSelectDoc: { doc in viewModel.splitDocument = doc },
                    onClose: { viewModel.isSplitReading = false }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let panel = viewModel.activeRightPanel {
                Divider()
                ReaderRightPanelHost(
                    document: document,
                    panel: panel,
                    viewModel: viewModel
                )
                .frame(width: 360)
            }
        }
    }
}

// MARK: - Top Toolbar (Single-Row Compact)

private struct ReaderTopToolbar: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage(ReaderShortcut.storageKey) private var hidden = ReaderShortcut.defaultHidden
    @ObservedObject var viewModel: ReaderViewModel
    @Binding var showCropPopover: Bool
    let onRequestPageJump: () -> Void
    let onHide: () -> Void
    @State private var showZoomInput = false
    @State private var zoomInput = ""

    var body: some View {
        HStack(spacing: 8) {
            leftNavGroup
            Divider().frame(height: 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pageAndZoomGroup
                    Divider().frame(height: 18)
                    toolModesGroup
                    Divider().frame(height: 18)
                    colorDotsGroup
                    undoRedoGroup
                    cropButton
                }
                .padding(.vertical, 2)
            }
            Divider().frame(height: 20)
            rightPanelAndGlobalGroup
            toolbarIconButton(systemName: "chevron.up", helpText: "收起工具栏", active: false, action: onHide)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(appState.theme.surfaceBackground)
    }

    private var leftNavGroup: some View {
        HStack(spacing: 6) {
            toolbarIconButton(systemName: "chevron.left", helpText: "返回书库", active: false) {
                viewModel.saveSessionNow()
                appState.closeReader()
            }
            toolbarIconButton(systemName: "sidebar.leading", helpText: "侧栏", active: viewModel.showSidebar) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    viewModel.showSidebar.toggle()
                }
            }
            toolbarIconButton(systemName: "rectangle.split.2x1", helpText: "双栏阅读", active: viewModel.isSplitReading) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    viewModel.toggleSplitReading()
                }
            }
            Text(viewModel.document.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appState.theme.primaryText)
                .lineLimit(1)
                .frame(maxWidth: 160, alignment: .leading)
        }
    }

    private var pageAndZoomGroup: some View {
        let locked = viewModel.session.zoomLocked
        return HStack(spacing: 4) {
            pageStep(-1)
            Button(action: onRequestPageJump) {
                Text("\(viewModel.currentPage + 1) / \(max(1, viewModel.pageCount))")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(appState.theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
            }
            .buttonStyle(.plain)
            .help("跳转页码")
            .disabled(viewModel.pageCount == 0)
            pageStep(1)
            toolbarIconButton(systemName: "minus.magnifyingglass", helpText: "缩小", active: false) {
                viewModel.zoomOut()
            }
            .disabled(locked || viewModel.zoom <= 0.4)

            Menu {
                Button(viewModel.fitWidth ? "退出适宽" : "适应页宽") { viewModel.toggleFitWidth() }
                ForEach([50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { value in
                    Button("\(value)%") { viewModel.setZoom(Double(value) / 100) }
                }
                Button("输入缩放比例…") {
                    zoomInput = String(Int((viewModel.zoom * 100).rounded()))
                    showZoomInput = true
                }
            } label: {
                Text(viewModel.fitWidth ? "适宽" : "\(Int((viewModel.zoom * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(viewModel.fitWidth ? appState.theme.accent : appState.theme.primaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        viewModel.fitWidth ? appState.theme.accent.opacity(0.14) : appState.theme.elevatedBackground,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .help("选择或输入缩放比例")
            .alert("输入缩放比例", isPresented: $showZoomInput) {
                TextField("40–400%", text: $zoomInput).keyboardType(.numberPad)
                Button("取消", role: .cancel) {}
                Button("确定") {
                    if let percent = Int(zoomInput) { viewModel.setZoom(Double(percent) / 100) }
                }
                .disabled(!(40...400).contains(Int(zoomInput) ?? 0))
            }

            toolbarIconButton(systemName: "plus.magnifyingglass", helpText: "放大", active: false) {
                viewModel.zoomIn()
            }
            .disabled(locked || viewModel.zoom >= 4)
            toolbarIconButton(systemName: locked ? "lock.fill" : "lock.open", helpText: locked ? "解锁缩放" : "锁定缩放", active: locked) {
                viewModel.toggleZoomLock()
            }
            .disabled(viewModel.pageCount == 0)
        }
    }

    private func pageStep(_ delta: Int) -> some View {
        let target = viewModel.currentPage + delta
        let enabled = (0..<viewModel.pageCount).contains(target)
        return toolbarIconButton(systemName: delta < 0 ? "chevron.up" : "chevron.down", helpText: delta < 0 ? "上一页" : "下一页", active: false) {
            viewModel.jumpToPage(target)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private var toolModesGroup: some View {
        HStack(spacing: 3) {
            ForEach(ReaderToolMode.allCases) { mode in
                toolbarIconButton(
                    systemName: mode.systemImage,
                    helpText: mode.label,
                    active: viewModel.toolMode == mode
                ) {
                    viewModel.setToolMode(mode)
                }
            }
        }
    }

    private var colorDotsGroup: some View {
        HStack(spacing: 5) {
            ForEach(viewModel.annotColors) { preset in
                let selected = viewModel.activeColorId == preset.id
                Button {
                    viewModel.selectColor(preset)
                } label: {
                    Circle()
                        .fill(preset.opaqueColor)
                        .frame(width: 17, height: 17)
                        .overlay(
                            Circle()
                                .stroke(selected ? appState.theme.primaryText : Color.black.opacity(0.18), lineWidth: selected ? 2 : 0.8)
                        )
                        .padding(2)
                }
                .buttonStyle(.plain)
                .help(preset.name)
            }
        }
    }

    private var undoRedoGroup: some View {
        HStack(spacing: 3) {
            Button {
                viewModel.undoAnnotations()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.callout)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(viewModel.canUndo ? appState.theme.primaryText : appState.theme.secondaryText.opacity(0.4))
            .disabled(!viewModel.canUndo)
            .help("撤销批注")

            Button {
                viewModel.redoAnnotations()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.callout)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(viewModel.canRedo ? appState.theme.primaryText : appState.theme.secondaryText.opacity(0.4))
            .disabled(!viewModel.canRedo)
            .help("重做批注")
        }
    }

    private var cropButton: some View {
        Button {
            showCropPopover.toggle()
        } label: {
            Image(systemName: "viewfinder")
                .font(.callout)
                .frame(width: 30, height: 28)
                .background(
                    viewModel.cropInsets.isActive ? appState.theme.accent.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .foregroundStyle(viewModel.cropInsets.isActive ? appState.theme.accent : appState.theme.primaryText)
        }
        .buttonStyle(.plain)
        .help("页边裁剪")
        .popover(isPresented: $showCropPopover) {
            CropSettingsPopover(viewModel: viewModel)
        }
    }

    private var rightPanelAndGlobalGroup: some View {
        let items = ReaderShortcut.allCases.filter { hidden & $0.rawValue == 0 }
        return HStack(spacing: 4) {
            ForEach(items) { item in
                let active = item == .layout ? appState.settings.layoutBoxesVisible
                    : (item.panel.map { viewModel.activeRightPanel == $0 } ?? false)
                toolbarIconButton(systemName: item.icon, helpText: item.label, active: active) {
                    switch item {
                    case .dictionary: appState.openDictionary()
                    case .board: appState.showWhiteboard = true
                    case .layout:
                        appState.updateSettings { $0.layoutBoxesVisible.toggle() }
                        if appState.settings.layoutBoxesVisible { viewModel.recognizePageIfNeeded(viewModel.currentPage) }
                    default:
                        if let panel = item.panel {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                viewModel.toggleRightPanel(panel)
                            }
                        }
                    }
                }
            }
            if !items.isEmpty { Divider().frame(height: 18) }
            toolbarIconButton(systemName: "gearshape", helpText: "设置", active: false) {
                appState.showSettings = true
            }
        }
    }

    private func toolbarIconButton(
        systemName: String,
        helpText: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.callout)
                .frame(width: 30, height: 28)
                .background(
                    active ? appState.theme.accent.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .foregroundStyle(active ? appState.theme.accent : appState.theme.primaryText)
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(Text(helpText))
    }
}

// MARK: - Crop Popover

private struct CropSettingsPopover: View {
    @ObservedObject var viewModel: ReaderViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("页边裁剪 (pt)")
                    .font(.headline)
                Spacer()
                Button("重置") {
                    viewModel.updateCropInsets(CropInsets())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!viewModel.cropInsets.isActive)
            }

            cropSliderRow(title: "左", value: Binding(
                get: { viewModel.cropInsets.left },
                set: { v in
                    var next = viewModel.cropInsets
                    next.left = v
                    viewModel.updateCropInsets(next)
                }
            ))
            cropSliderRow(title: "右", value: Binding(
                get: { viewModel.cropInsets.right },
                set: { v in
                    var next = viewModel.cropInsets
                    next.right = v
                    viewModel.updateCropInsets(next)
                }
            ))
            cropSliderRow(title: "上", value: Binding(
                get: { viewModel.cropInsets.top },
                set: { v in
                    var next = viewModel.cropInsets
                    next.top = v
                    viewModel.updateCropInsets(next)
                }
            ))
            cropSliderRow(title: "下", value: Binding(
                get: { viewModel.cropInsets.bottom },
                set: { v in
                    var next = viewModel.cropInsets
                    next.bottom = v
                    viewModel.updateCropInsets(next)
                }
            ))
        }
        .padding(16)
        .frame(width: 280)
    }

    private func cropSliderRow(title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline)
                .frame(width: 24, alignment: .leading)
            Slider(value: value, in: 0...180, step: 2)
            Text("\(Int(value.wrappedValue))")
                .font(.caption.monospacedDigit())
                .frame(width: 32, alignment: .trailing)
        }
    }
}

// MARK: - Main Reader Canvas Pane

private struct PageVisibilityMetric: Equatable {
    let minY: CGFloat
    let maxY: CGFloat
}

private struct VisiblePageOffsetKey: PreferenceKey {
    static var defaultValue: [Int: PageVisibilityMetric] = [:]
    static func reduce(value: inout [Int: PageVisibilityMetric], nextValue: () -> [Int: PageVisibilityMetric]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ReaderCanvasPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    @State private var pinchBaseZoom: Double?

    var body: some View {
        ZStack(alignment: .bottom) {
            if let error = viewModel.loadError {
                errorPlaceholder(error)
            } else if let engine = viewModel.engine {
                pdfScrollContent(engine: engine)
            } else {
                ProgressView("正在加载文档...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            ReaderFloatingContextBar(viewModel: viewModel)
                .padding(.bottom, 14)
                .padding(.horizontal, 16)
        }
        .background(appState.theme.canvasBackground)
    }

    private func errorPlaceholder(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .foregroundStyle(appState.theme.primaryText)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pdfScrollContent(engine: PdfEngine) -> some View {
        GeometryReader { geo in
            let horizontalPadding: CGFloat = 24
            let availableWidth = max(240, geo.size.width - horizontalPadding * 2)
            let scrollAxes: Axis.Set = viewModel.fitWidth ? [.vertical] : [.vertical, .horizontal]

            ScrollViewReader { proxy in
                ScrollView(scrollAxes) {
                    LazyVStack(spacing: CGFloat(appState.settings.pageGapPt)) {
                        ForEach(0..<engine.pageCount, id: \.self) { index in
                            let pageDisplayWidth = computePageWidth(
                                engine: engine,
                                pageIndex: index,
                                availableWidth: availableWidth
                            )
                            PdfPageOverlayView(
                                engine: engine,
                                pageIndex: index,
                                displayWidth: pageDisplayWidth,
                                settings: appState.settings,
                                theme: appState.theme,
                                cropInsets: viewModel.cropInsets,
                                toolMode: viewModel.toolMode,
                                activeColor: viewModel.activeColorPreset,
                                annotations: viewModel.annotations(for: index),
                                annotColors: viewModel.annotColors,
                                selectedAnnotId: viewModel.selectedAnnot?.id,
                                folds: viewModel.folds,
                                searchHighlights: viewModel.searchHighlightQuads(for: index),
                                textSelection: viewModel.textSelection,
                                layoutBlocks: viewModel.layoutBlocksByPage[index] ?? [],
                                references: viewModel.references(for: index),
                                onTapPoint: { pt, doubleTap in
                                    if doubleTap {
                                        viewModel.selectLayoutBlock(page: index, at: pt)
                                    } else {
                                        viewModel.handleTapOnPage(pageIndex: index, pdfPoint: pt)
                                    }
                                },
                                onDragRect: { rect in
                                    viewModel.handleDragRect(pageIndex: index, rectPt: rect)
                                },
                                onInkStroke: { pts in
                                    _ = viewModel.addInkStroke(
                                        pageIndex: index,
                                        points: pts,
                                        widthPt: appState.settings.inkWidthPt
                                    )
                                },
                                onEraseBegin: {
                                    viewModel.beginEraseSession()
                                },
                                onErasePoint: { pt in
                                    viewModel.eraseInkAt(pageIndex: index, point: pt)
                                },
                                onEraseEnd: {
                                    viewModel.endEraseSession()
                                },
                                onToggleFold: { foldIdx in
                                    viewModel.toggleFoldCollapsed(at: foldIdx)
                                },
                                onDeleteFold: { foldIdx in
                                    viewModel.deleteFold(at: foldIdx)
                                },
                                onSelectReference: { ref in
                                    viewModel.activeRightPanel = (ref.kind == "note") ? .notes : .chat
                                }
                            )
                            .id(index)
                            .background(pageVisibilityProbe(pageIndex: index))
                            .onAppear {
                                viewModel.ensureLayoutBlocksLoaded(for: index)
                            }
                        }
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, horizontalPadding)
                    .frame(minWidth: geo.size.width)
                }
                .coordinateSpace(name: "mudReaderScroll")
                .onPreferenceChange(VisiblePageOffsetKey.self) { metrics in
                    updateCurrentPageFromMetrics(metrics, viewportHeight: geo.size.height)
                }
                .onChange(of: viewModel.scrollTargetToken) { _, _ in
                    if let target = viewModel.scrollTargetPage {
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
                .onAppear {
                    if let target = viewModel.scrollTargetPage {
                        DispatchQueue.main.async {
                            proxy.scrollTo(target, anchor: .top)
                        }
                    }
                }
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            if pinchBaseZoom == nil {
                                pinchBaseZoom = viewModel.zoom
                            }
                            let base = pinchBaseZoom ?? 1.0
                            viewModel.setZoom(base * Double(value), disableFitWidth: true)
                        }
                        .onEnded { _ in
                            pinchBaseZoom = nil
                        }
                )
            }
        }
    }

    private func computePageWidth(engine: PdfEngine, pageIndex: Int, availableWidth: CGFloat) -> CGFloat {
        if viewModel.fitWidth {
            return availableWidth
        }
        let sz = engine.pageSize(at: pageIndex)
        let visW = max(60.0, sz.width - viewModel.cropInsets.left - viewModel.cropInsets.right)
        let baseScale = availableWidth / CGFloat(visW)
        return max(160, CGFloat(visW) * baseScale * CGFloat(viewModel.zoom))
    }

    private func pageVisibilityProbe(pageIndex: Int) -> some View {
        GeometryReader { g in
            let frame = g.frame(in: .named("mudReaderScroll"))
            Color.clear.preference(
                key: VisiblePageOffsetKey.self,
                value: [pageIndex: PageVisibilityMetric(minY: frame.minY, maxY: frame.maxY)]
            )
        }
    }

    private func updateCurrentPageFromMetrics(_ metrics: [Int: PageVisibilityMetric], viewportHeight: CGFloat) {
        guard !metrics.isEmpty else { return }
        let probeY = min(80.0, viewportHeight * 0.12)
        if let covering = metrics.first(where: { $0.value.minY <= probeY && $0.value.maxY > probeY }) {
            viewModel.setCurrentPageFromScroll(covering.key)
            return
        }
        if let best = metrics.min(by: { abs($0.value.minY - probeY) < abs($1.value.minY - probeY) }) {
            viewModel.setCurrentPageFromScroll(best.key)
        }
    }
}

// MARK: - Floating Context Bar (Selection / Crop / Selected Annot / Ink Options)

private struct ReaderFloatingContextBar: View {
    @State private var editingAnnot: StoredAnnot?
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    var body: some View {
        if let selection = viewModel.textSelection {
            selectionBar(selection)
        } else if let capture = viewModel.cropCapture {
            cropCaptureBar(capture)
        } else if let annot = viewModel.selectedAnnot {
            selectedAnnotBar(annot)
                .sheet(item: $editingAnnot) { original in
                    AnnotationEditor(original: original, viewModel: viewModel)
                }
        } else if viewModel.toolMode == .ink {
            inkOptionsBar
        } else if viewModel.toolMode == .square {
            squareOptionsBar
        }
    }

    private func selectionBar(_ sel: TextSelectionResult) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if sel.isLayoutBlock {
                    contextButton("方框注释", icon: "square") { viewModel.markSelectedBlock() }
                    contextButton("截取整框", icon: "viewfinder") { viewModel.captureSelectedBlock() }
                }
                if !sel.text.isEmpty {
                    contextButton("高亮", icon: "highlighter") { viewModel.highlightCurrentSelection() }
                    contextButton("下划线", icon: "underline") { viewModel.underlineCurrentSelection() }
                    contextButton("波浪线", icon: "waveform") { viewModel.underlineCurrentSelection(wavy: true) }
                    contextButton("复制", icon: "doc.on.doc") { viewModel.copyCurrentSelection() }
                    contextButton("加入目录", icon: "list.bullet.indent") { viewModel.addSelectionToOutline() }
                    contextButton("查词", icon: "character.book.closed") { viewModel.lookupCurrentSelection() }
                    contextButton("翻译", icon: "globe") { viewModel.sendSelectionToTranslation() }
                    contextButton("对话", icon: "bubble.left.and.bubble.right") { viewModel.sendSelectionToChat() }
                    contextButton("摘录笔记", icon: "note.text") { viewModel.sendSelectionToNotes() }
                }
                contextButton("折叠", icon: "rectangle.compress.vertical") { viewModel.foldCurrentSelection() }
                contextButton("插空", icon: "rectangle.split.1x2") { viewModel.insertBlankGapUnderSelection() }
                Divider().frame(height: 18)
                Button {
                    viewModel.textSelection = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
    }

    private func cropCaptureBar(_ capture: CropCaptureResult) -> some View {
        HStack(spacing: 10) {
            Image(uiImage: capture.image)
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(appState.theme.borderColor))

            contextButton("发给对话", icon: "bubble.left.and.bubble.right") {
                viewModel.sendCropToChat()
            }
            contextButton("复制截图", icon: "doc.on.doc") {
                viewModel.copyCropToPasteboard()
            }
            Button {
                viewModel.cropCapture = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
    }

    private func selectedAnnotBar(_ annot: StoredAnnot) -> some View {
        ViewThatFits(in: .horizontal) {
            annotationActions(annot)
            ScrollView(.horizontal, showsIndicators: false) { annotationActions(annot) }
        }
    }

    private func annotationActions(_ annot: StoredAnnot) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(viewModel.annotColors) { preset in
                    let isCur = annot.colorId == preset.id
                    Button {
                        viewModel.updateSelectedAnnotColor(preset)
                    } label: {
                        Circle()
                            .fill(preset.opaqueColor)
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle().stroke(isCur ? appState.theme.primaryText : Color.black.opacity(0.2), lineWidth: isCur ? 2 : 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            if annot.canEditContents {
                contextButton("编辑", icon: "pencil") { editingAnnot = annot }
                Divider().frame(height: 18)
                annotTypeChip("高亮", type: "Highlight", current: annot.type)
                annotTypeChip("下划线", type: "Underline", current: annot.type)
                annotTypeChip("波浪线", type: "Squiggly", current: annot.type)
                annotTypeChip("方框", type: "Square", current: annot.type)
                if annot.type == "Square" {
                    Button(annot.squareStyle == "fill" ? "切描边" : "切填充") {
                        viewModel.toggleSelectedSquareStyle()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            Divider().frame(height: 18)

            Button(role: .destructive) {
                viewModel.deleteSelectedAnnot()
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)

            Button {
                viewModel.selectedAnnot = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
    }

    private func annotTypeChip(_ title: String, type: String, current: String) -> some View {
        let active = current == type
        return Button {
            viewModel.updateSelectedAnnotType(type)
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? appState.theme.accent.opacity(0.16) : Color.clear, in: Capsule())
                .foregroundStyle(active ? appState.theme.accent : appState.theme.primaryText)
        }
        .buttonStyle(.plain)
    }

    private var inkOptionsBar: some View {
        HStack(spacing: 12) {
            Text("笔宽 \(String(format: "%.1f", appState.settings.inkWidthPt))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(appState.theme.primaryText)
            Slider(
                value: Binding(
                    get: { appState.settings.inkWidthPt },
                    set: { v in appState.updateSettings { $0.inkWidthPt = v } }
                ),
                in: 0.8...8.0,
                step: 0.2
            )
            .frame(width: 110)

            Divider().frame(height: 16)

            Toggle("仅 Apple Pencil", isOn: Binding(
                get: { appState.settings.stylusOnlyInk },
                set: { v in appState.updateSettings { $0.stylusOnlyInk = v } }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.caption)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private var squareOptionsBar: some View {
        HStack(spacing: 10) {
            Text("方框样式")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
            Picker("方框样式", selection: $viewModel.squareFilled) {
                Text("描边").tag(false)
                Text("填充").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 120)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private func contextButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(appState.theme.primaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Right Panel Host (Strict External Contracts)

private struct ReaderRightPanelHost: View {
    @EnvironmentObject private var appState: AppState
    let document: LibraryDoc
    let panel: ReaderRightPanel
    @ObservedObject var viewModel: ReaderViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Label(panel.label, systemImage: panel.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(appState.theme.primaryText)
                Spacer()
                Button {
                    viewModel.activeRightPanel = nil
                    viewModel.refreshPageReferences()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(appState.theme.secondaryText)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("关闭面板")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(appState.theme.surfaceBackground)

            Divider()

            panelBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appState.theme.surfaceBackground)
    }

    @ViewBuilder
    private var panelBody: some View {
        switch panel {
        case .notes:
            NotesPanelView(
                document: document,
                currentPage: viewModel.currentPage,
                pendingQuote: $viewModel.pendingNoteQuote,
                onJumpToPage: { page in viewModel.jumpToPage(page) }
            )
        case .chat:
            ChatPanelView(
                document: document,
                currentPage: viewModel.currentPage,
                pendingQuote: $viewModel.pendingChatQuote,
                pendingImageBase64: $viewModel.pendingChatImageBase64,
                onJumpToPage: { page in viewModel.jumpToPage(page) }
            )
        case .translation:
            TranslationPanelView(
                document: document,
                engine: viewModel.engine,
                currentPage: viewModel.currentPage,
                folds: $viewModel.folds,
                pendingSelectionText: $viewModel.pendingTranslateText,
                onFoldsChanged: { updated in viewModel.applyExternalFolds(updated) }
            )
        case .concepts:
            ConceptsPanelView(
                document: document,
                engine: viewModel.engine,
                currentPage: viewModel.currentPage,
                onJumpToPage: { page in viewModel.jumpToPage(page) }
            )
        }
    }
}

// MARK: - Split Dual-Column Reading Pane

private struct SplitReaderPane: View {
    @EnvironmentObject private var appState: AppState
    let initialDoc: LibraryDoc
    let onSelectDoc: (LibraryDoc) -> Void
    let onClose: () -> Void

    @State private var activeDoc: LibraryDoc
    @State private var engine: PdfEngine?
    @State private var currentPage: Int = 0
    @State private var scrollTarget: Int = 0
    @State private var scrollToken: Int = 0
    @State private var zoom: Double = 1.0
    @State private var fitWidth: Bool = true

    init(
        initialDoc: LibraryDoc,
        onSelectDoc: @escaping (LibraryDoc) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialDoc = initialDoc
        self.onSelectDoc = onSelectDoc
        self.onClose = onClose
        _activeDoc = State(initialValue: initialDoc)
    }

    var body: some View {
        VStack(spacing: 0) {
            splitToolbar
            Divider()
            splitContent
        }
        .background(appState.theme.canvasBackground)
        .task(id: activeDoc.sha256) {
            loadSplitEngine()
        }
    }

    private var splitToolbar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(appState.documents) { doc in
                    Button {
                        activeDoc = doc
                        onSelectDoc(doc)
                    } label: {
                        HStack {
                            Text(doc.title)
                            if doc.sha256 == activeDoc.sha256 {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "doc.richtext")
                        .font(.caption)
                    Text(activeDoc.title)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .foregroundStyle(appState.theme.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(appState.theme.borderColor))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if let eng = engine {
                HStack(spacing: 4) {
                    Button {
                        jumpTo(max(0, currentPage - 1))
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(currentPage <= 0)

                    Text("\(currentPage + 1)/\(eng.pageCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(appState.theme.secondaryText)

                    Button {
                        jumpTo(min(eng.pageCount - 1, currentPage + 1))
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(currentPage >= eng.pageCount - 1)
                }
            }

            Button {
                fitWidth = false
                zoom = max(0.5, zoom - 0.15)
            } label: {
                Image(systemName: "minus")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button(fitWidth ? "适宽" : "\(Int((zoom * 100).rounded()))%") {
                fitWidth.toggle()
                if fitWidth { zoom = 1.0 }
            }
            .font(.caption2.monospacedDigit())
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                fitWidth = false
                zoom = min(3.0, zoom + 0.15)
            } label: {
                Image(systemName: "plus")
                    .font(.caption2)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help("关闭双栏")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(appState.theme.surfaceBackground)
    }

    @ViewBuilder
    private var splitContent: some View {
        if let eng = engine {
            GeometryReader { geo in
                let pad: CGFloat = 16
                let availW = max(180, geo.size.width - pad * 2)
                let axes: Axis.Set = fitWidth ? [.vertical] : [.vertical, .horizontal]
                ScrollViewReader { proxy in
                    ScrollView(axes) {
                        LazyVStack(spacing: CGFloat(appState.settings.pageGapPt)) {
                            ForEach(0..<eng.pageCount, id: \.self) { idx in
                                let width = fitWidth ? availW : max(140, availW * CGFloat(zoom))
                                SplitPdfPageCell(
                                    engine: eng,
                                    pageIndex: idx,
                                    displayWidth: width,
                                    settings: appState.settings
                                )
                                .id(idx)
                                .background(
                                    GeometryReader { g in
                                        let frame = g.frame(in: .named("mudSplitScroll"))
                                        Color.clear.preference(
                                            key: SplitVisiblePageKey.self,
                                            value: [idx: PageVisibilityMetric(minY: frame.minY, maxY: frame.maxY)]
                                        )
                                    }
                                )
                            }
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, pad)
                        .frame(minWidth: geo.size.width)
                    }
                    .coordinateSpace(name: "mudSplitScroll")
                    .onPreferenceChange(SplitVisiblePageKey.self) { metrics in
                        guard !metrics.isEmpty else { return }
                        let probeY = min(64.0, geo.size.height * 0.12)
                        if let covering = metrics.first(where: { $0.value.minY <= probeY && $0.value.maxY > probeY }) {
                            currentPage = covering.key
                        } else if let best = metrics.min(by: { abs($0.value.minY - probeY) < abs($1.value.minY - probeY) }) {
                            currentPage = best.key
                        }
                    }
                    .onChange(of: scrollToken) { _, _ in
                        proxy.scrollTo(scrollTarget, anchor: .top)
                    }
                }
            }
        } else {
            ProgressView("加载对比文档...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadSplitEngine() {
        engine = PdfEngine(url: activeDoc.fileURL)
        let saved = appState.readerRepo.loadSession(
            sha256: activeDoc.sha256,
            fallbackSrc: activeDoc.src,
            fallbackTitle: activeDoc.title
        )
        let clamped = max(0, min(saved.page, max(0, (engine?.pageCount ?? 1) - 1)))
        currentPage = clamped
        scrollTarget = clamped
        scrollToken += 1
    }

    private func jumpTo(_ page: Int) {
        currentPage = page
        scrollTarget = page
        scrollToken += 1
    }
}

private enum SplitPdfRenderQueue {
    static let serial = DispatchQueue(label: "org.mud.ipad.split.render", qos: .userInitiated)
}

private struct SplitVisiblePageKey: PreferenceKey {
    static var defaultValue: [Int: PageVisibilityMetric] = [:]
    static func reduce(value: inout [Int: PageVisibilityMetric], nextValue: () -> [Int: PageVisibilityMetric]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct SplitPdfPageCell: View {
    @Environment(\.displayScale) private var displayScale
    let engine: PdfEngine
    let pageIndex: Int
    let displayWidth: CGFloat
    let settings: AppSettings

    @State private var image: UIImage?

    private var pageSize: PageSizePt {
        engine.pageSize(at: pageIndex)
    }

    private var displayHeight: CGFloat {
        let ratio = CGFloat(pageSize.height / max(1, pageSize.width))
        return max(60, displayWidth * ratio)
    }

    private var renderScale: CGFloat {
        let scale = (displayWidth / CGFloat(max(1, pageSize.width))) * max(displayScale, 1.0)
        let bucket = (scale * 4).rounded() / 4
        return min(max(bucket, 1.0), 2.5)
    }

    private var taskKey: String {
        let b = Int((settings.pdfBrightness * 100).rounded())
        return "\(pageIndex)_\(Int((renderScale * 100).rounded()))_\(settings.pdfInverted ? 1 : 0)_\(settings.pdfPaperTint ? 1 : 0)_\(b)"
    }

    var body: some View {
        ZStack {
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .frame(width: displayWidth, height: displayHeight)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.10))
                    .frame(width: displayWidth, height: displayHeight)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 1)
        .task(id: taskKey) {
            let eng = engine
            let idx = pageIndex
            let s = renderScale
            let inv = settings.pdfInverted
            let tint = settings.pdfPaperTint
            let bright = settings.pdfBrightness
            let rendered: UIImage? = await withCheckedContinuation { continuation in
                SplitPdfRenderQueue.serial.async {
                    let result = eng.renderPage(at: idx, scale: s, inverted: inv, paperTint: tint, brightness: bright)
                    continuation.resume(returning: result)
                }
            }
            guard !Task.isCancelled else { return }
            image = rendered
        }
    }
}
