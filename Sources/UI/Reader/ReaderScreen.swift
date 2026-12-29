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
    @State private var showDocInfoSheet: Bool = false
    @State private var showLocalWhiteboard: Bool = false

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
                    showDocInfoSheet: $showDocInfoSheet,
                    showLocalWhiteboard: $showLocalWhiteboard,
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
        .sheet(isPresented: $showDocInfoSheet) {
            DocumentInfoSheet(info: viewModel.buildDocumentInfo())
                .environmentObject(appState)
        }
        .sheet(isPresented: $showLocalWhiteboard) {
            WhiteboardView(onOpenChatThread: { sha, threadId in
                showLocalWhiteboard = false
                viewModel.openDocumentAndThread(sha256: sha, threadId: threadId)
            })
            .environmentObject(appState)
        }
        .sheet(isPresented: Binding(
            get: { viewModel.editingFoldIndex != nil },
            set: { if !$0 { viewModel.editingFoldIndex = nil } }
        )) {
            if let idx = viewModel.editingFoldIndex, viewModel.folds.indices.contains(idx) {
                FoldBlockEditorSheet(foldIndex: idx, viewModel: viewModel)
                    .environmentObject(appState)
            }
        }
    }

    private var workspaceBody: some View {
        HStack(spacing: 0) {
            if viewModel.isConceptsFullscreen && viewModel.activeRightPanel == .concepts {
                ReaderRightPanelHost(
                    document: document,
                    panel: .concepts,
                    viewModel: viewModel
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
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
                        mainViewModel: viewModel,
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
}

// MARK: - Top Toolbar (Single-Row Compact)

private struct ReaderTopToolbar: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage(ToolbarLayoutConfig.defaultsKey) private var toolbarLayoutRaw: String = ""
    @ObservedObject var viewModel: ReaderViewModel
    @Binding var showCropPopover: Bool
    @Binding var showDocInfoSheet: Bool
    @Binding var showLocalWhiteboard: Bool
    let onRequestPageJump: () -> Void
    let onHide: () -> Void
    @State private var showZoomInput = false
    @State private var zoomInput = ""

    private var toolbarConfig: ToolbarLayoutConfig {
        let raw = toolbarLayoutRaw.isEmpty
            ? appState.workspaceRepo.getSettingRaw(ToolbarLayoutConfig.settingsKey)
            : toolbarLayoutRaw
        return ToolbarLayoutConfig.decodeJSON(raw)
    }

    private var recentDocuments: [LibraryDoc] {
        appState.documents
            .sorted { $0.lastOpenedAt > $1.lastOpenedAt }
            .prefix(12)
            .map { $0 }
    }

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
                    toolbarIconButton(systemName: "info.circle", helpText: "文档信息", active: false) {
                        showDocInfoSheet = true
                    }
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
            Menu {
                Section("最近文档") {
                    ForEach(recentDocuments) { doc in
                        Button {
                            guard doc.sha256 != viewModel.document.sha256 else { return }
                            viewModel.saveSessionNow()
                            appState.openDocument(doc)
                        } label: {
                            HStack {
                                Text(doc.title)
                                if doc.sha256 == viewModel.document.sha256 {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
                Button {
                    showDocInfoSheet = true
                } label: {
                    Label("文档信息", systemImage: "info.circle")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(viewModel.document.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appState.theme.primaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                }
                .frame(maxWidth: 180, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(appState.theme.elevatedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("切换最近文档")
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
                    (viewModel.cropInsets.isActive || viewModel.isVisualCropping) ? appState.theme.accent.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .foregroundStyle((viewModel.cropInsets.isActive || viewModel.isVisualCropping) ? appState.theme.accent : appState.theme.primaryText)
        }
        .buttonStyle(.plain)
        .help("页边裁剪")
        .popover(isPresented: $showCropPopover) {
            CropSettingsPopover(viewModel: viewModel, onBeginVisualCrop: {
                showCropPopover = false
                viewModel.beginVisualCrop()
            })
        }
    }

    private var rightPanelAndGlobalGroup: some View {
        let items = toolbarConfig.visibleItems(for: .main)
        return HStack(spacing: 3) {
            ForEach(items) { item in
                mainToolbarItemButton(item)
            }
            if !items.isEmpty { Divider().frame(height: 18) }
            toolbarIconButton(systemName: "gearshape", helpText: "设置", active: false) {
                appState.showSettings = true
            }
        }
    }

    @ViewBuilder
    private func mainToolbarItemButton(_ item: ToolbarItemDef) -> some View {
        switch item.id {
        case "search":
            toolbarIconButton(systemName: item.systemImage, helpText: "查找", active: viewModel.showInlineFindBar) {
                withAnimation(.easeInOut(duration: 0.16)) {
                    viewModel.showInlineFindBar.toggle()
                }
            }
        case "dictionary":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: false) {
                appState.openDictionary()
            }
        case "zoomLock":
            let locked = viewModel.session.zoomLocked
            toolbarIconButton(systemName: locked ? "lock.fill" : "lock.open", helpText: locked ? "解锁缩放" : "锁定缩放", active: locked) {
                viewModel.toggleZoomLock()
            }
        case "fitWidth":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.fitWidth) {
                viewModel.toggleFitWidth()
            }
        case "split":
            toolbarIconButton(systemName: item.systemImage, helpText: "双栏阅读", active: viewModel.isSplitReading) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    viewModel.toggleSplitReading()
                }
            }
        case "translate":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.activeRightPanel == .translation) {
                withAnimation(.easeInOut(duration: 0.18)) { viewModel.toggleRightPanel(.translation) }
            }
        case "layout":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: appState.settings.layoutBoxesVisible) {
                appState.updateSettings { $0.layoutBoxesVisible.toggle() }
                if appState.settings.layoutBoxesVisible { viewModel.recognizePageIfNeeded(viewModel.currentPage) }
            }
        case "folds":
            toolbarIconButton(systemName: item.systemImage, helpText: "折叠线", active: appState.settings.foldLinesVisible) {
                appState.updateSettings { $0.foldLinesVisible.toggle() }
            }
        case "pan":
            toolbarIconButton(systemName: item.systemImage, helpText: "横向平移", active: viewModel.isPanMode) {
                viewModel.togglePanMode()
            }
        case "chat":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.activeRightPanel == .chat) {
                withAnimation(.easeInOut(duration: 0.18)) { viewModel.toggleRightPanel(.chat) }
            }
        case "board":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: false) {
                showLocalWhiteboard = true
            }
        case "concepts":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.activeRightPanel == .concepts) {
                withAnimation(.easeInOut(duration: 0.18)) { viewModel.toggleRightPanel(.concepts) }
            }
        case "notes":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.activeRightPanel == .notes) {
                withAnimation(.easeInOut(duration: 0.18)) { viewModel.toggleRightPanel(.notes) }
            }
        case "inkPen":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.toolMode == .ink) {
                viewModel.setToolMode(viewModel.toolMode == .ink ? .browse : .ink)
            }
        case "inkEraser":
            toolbarIconButton(systemName: item.systemImage, helpText: item.label, active: viewModel.toolMode == .eraser || viewModel.toolMode == .inkLasso) {
                viewModel.setToolMode(viewModel.toolMode == .eraser ? .browse : .eraser)
            }
        default:
            EmptyView()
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
    let onBeginVisualCrop: () -> Void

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

            Button {
                onBeginVisualCrop()
            } label: {
                Label("在画布中拖动裁切线", systemImage: "crop")
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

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

            if viewModel.isVisualCropping {
                visualCropActionBar
                    .padding(.bottom, 14)
                    .padding(.horizontal, 16)
            } else {
                ReaderFloatingContextBar(viewModel: viewModel)
                    .padding(.bottom, 14)
                    .padding(.horizontal, 16)
            }
        }
        .overlay(alignment: .topTrailing) {
            if viewModel.showInlineFindBar {
                InlineFindFloatingBar(viewModel: viewModel)
                    .padding(.top, 10)
                    .padding(.trailing, 14)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .background(appState.theme.canvasBackground)
    }

    private var visualCropActionBar: some View {
        HStack(spacing: 12) {
            Text("左 \(Int(viewModel.draftCropInsets.left)) · 右 \(Int(viewModel.draftCropInsets.right)) · 上 \(Int(viewModel.draftCropInsets.top)) · 下 \(Int(viewModel.draftCropInsets.bottom)) pt")
                .font(.caption.monospacedDigit())
                .foregroundStyle(appState.theme.secondaryText)
            Divider().frame(height: 16)
            Button("取消") { viewModel.cancelVisualCrop() }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("恢复整页") { viewModel.resetVisualCrop() }
                .font(.caption)
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("确认裁剪") { viewModel.confirmVisualCrop() }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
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
                                isPanMode: viewModel.isPanMode,
                                eraserRadiusPt: viewModel.inkEraserDiameterPt * 0.5,
                                activeColor: viewModel.effectiveInkPreset,
                                annotations: viewModel.annotations(for: index),
                                annotColors: viewModel.annotColors,
                                selectedAnnotId: viewModel.selectedAnnot?.id,
                                typesetAnnots: viewModel.typesetAnnots(for: index),
                                selectedTypesetAnnotId: viewModel.selectedTypesetAnnot?.id,
                                folds: viewModel.folds,
                                searchHighlights: viewModel.searchHighlightQuads(for: index),
                                textSelection: viewModel.textSelection,
                                layoutBlocks: viewModel.layoutBlocksByPage[index] ?? [],
                                references: viewModel.references(for: index),
                                reflowDraft: viewModel.reflowDrafts[index],
                                isReflowBusy: viewModel.reflowBusyPages.contains(index),
                                isVisualCropping: viewModel.isVisualCropping && index == viewModel.currentPage,
                                draftCropInsets: viewModel.draftCropInsets,
                                highlightFlashY: viewModel.highlightFlashPage == index ? viewModel.highlightFlashY : nil,
                                stampImageLoader: { assetId in viewModel.loadStampImage(assetId: assetId) },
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
                                onInkLasso: { polygon in
                                    viewModel.eraseInkInsideLasso(pageIndex: index, polygon: polygon)
                                },
                                onEraseBegin: {
                                    viewModel.beginEraseSession()
                                },
                                onErasePoint: { pt in
                                    viewModel.eraseInkAt(pageIndex: index, point: pt, radiusPt: viewModel.inkEraserDiameterPt * 0.5)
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
                                onEditFold: { foldIdx in
                                    viewModel.editingFoldIndex = foldIdx
                                },
                                onSelectTypesetAnnot: { ta in
                                    viewModel.selectedAnnot = nil
                                    viewModel.selectedTypesetAnnot = ta
                                },
                                onAddTypesetAnnot: { foldIdx, snippet in
                                    viewModel.addTypesetAnnot(pageIndex: index, foldIndex: foldIdx, text: snippet)
                                },
                                onSelectStamp: { stamp in
                                    viewModel.selectedTypesetAnnot = nil
                                    viewModel.selectedAnnot = stamp
                                },
                                onUpdateStampRect: { annotId, newRect in
                                    viewModel.updateStampRect(annotId: annotId, newRect: newRect)
                                },
                                onUpdateDraftCrop: { nextCrop in
                                    viewModel.draftCropInsets = nextCrop
                                },
                                onToggleReflow: { visible in
                                    viewModel.toggleReflowVisible(page: index, visible: visible)
                                },
                                onTriggerReflow: {
                                    Task { await viewModel.reflowPageWithModel(page: index) }
                                },
                                onPasteStampHere: {
                                    viewModel.pasteClipboardImageAsStamp(on: index)
                                },
                                onSelectReference: { ref in
                                    viewModel.triggerHighlightFlash(pageIndex: ref.pageIndex, yPt: ref.yPt)
                                    if ref.kind == "note" {
                                        viewModel.openNoteById(ref.targetId)
                                    } else {
                                        viewModel.openChatThreadById(ref.targetId)
                                    }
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
                        let anchorY = CGFloat(viewModel.scrollTargetYFraction ?? 0.0)
                        proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: min(max(anchorY, 0.0), 0.9)))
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

// MARK: - Inline Floating Find Bar

private struct InlineFindFloatingBar: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel
    @State private var queryText: String = ""

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)

            TextField("页内查找...", text: $queryText)
                .font(.caption)
                .textFieldStyle(.plain)
                .frame(width: 150)
                .submitLabel(.search)
                .onSubmit {
                    viewModel.runInDocSearch(queryText)
                }

            if viewModel.isSearching {
                ProgressView().controlSize(.mini)
            } else {
                let total = viewModel.inDocHits.count
                let cur = total > 0 && viewModel.activeHitIndex >= 0 ? (viewModel.activeHitIndex + 1) : 0
                Text("\(cur)/\(total)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(minWidth: 32)
            }

            Button {
                viewModel.prevSearchHit()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.inDocHits.isEmpty)

            Button {
                viewModel.nextSearchHit()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.inDocHits.isEmpty)

            Divider().frame(height: 16)

            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    viewModel.showInlineFindBar = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(appState.theme.secondaryText)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.16), radius: 8, x: 0, y: 2)
        .onAppear {
            if queryText.isEmpty && !viewModel.searchQuery.isEmpty {
                queryText = viewModel.searchQuery
            }
        }
    }
}

// MARK: - Floating Context Bar (Selection / Crop / Selected Annot / TypesetAnnot / Ink Options)

private struct ReaderFloatingContextBar: View {
    @State private var editingAnnot: StoredAnnot?
    @State private var selectionUseUnderline: Bool = false
    @AppStorage(ToolbarLayoutConfig.defaultsKey) private var toolbarLayoutRaw: String = ""
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: ReaderViewModel

    private var toolbarConfig: ToolbarLayoutConfig {
        let raw = toolbarLayoutRaw.isEmpty
            ? appState.workspaceRepo.getSettingRaw(ToolbarLayoutConfig.settingsKey)
            : toolbarLayoutRaw
        return ToolbarLayoutConfig.decodeJSON(raw)
    }

    private func colorPreset(at slotIndex: Int) -> AnnotColorPreset? {
        guard slotIndex >= 0 && slotIndex < viewModel.annotColors.count else { return nil }
        return viewModel.annotColors[slotIndex]
    }

    var body: some View {
        if let selection = viewModel.textSelection {
            selectionBar(selection)
        } else if let capture = viewModel.cropCapture {
            cropCaptureBar(capture)
        } else if let ta = viewModel.selectedTypesetAnnot {
            selectedTypesetAnnotBar(ta)
        } else if let annot = viewModel.selectedAnnot {
            selectedAnnotBar(annot)
                .sheet(item: $editingAnnot) { original in
                    AnnotationEditor(original: original, viewModel: viewModel)
                }
        } else if viewModel.toolMode == .ink || viewModel.toolMode == .eraser || viewModel.toolMode == .inkLasso {
            inkOptionsBar
        } else if viewModel.toolMode == .square {
            squareOptionsBar
        }
    }

    private func selectionBar(_ sel: TextSelectionResult) -> some View {
        let visibleItems = toolbarConfig.visibleItems(for: .selection)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if sel.isLayoutBlock {
                    contextButton("方框", icon: "square") { viewModel.markSelectedBlock() }
                    contextButton("截框", icon: "viewfinder") { viewModel.captureSelectedBlock() }
                    Divider().frame(height: 18)
                }

                ForEach(visibleItems) { item in
                    selectionToolbarItem(item, sel: sel)
                }

                if !sel.text.isEmpty {
                    contextButton("波浪线", icon: "waveform") { viewModel.underlineCurrentSelection(wavy: true) }
                    contextButton("翻译", icon: "globe") { viewModel.sendSelectionToTranslation() }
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

    @ViewBuilder
    private func selectionToolbarItem(_ item: ToolbarItemDef, sel: TextSelectionResult) -> some View {
        switch item.id {
        case "copy":
            if !sel.text.isEmpty {
                contextButton("复制", icon: "doc.on.doc") { viewModel.copyCurrentSelection() }
            }
        case "dictionary":
            if !sel.text.isEmpty {
                contextButton("查词", icon: "character.book.closed") { viewModel.lookupCurrentSelection() }
            }
        case "link":
            contextButton("原文链接", icon: "link") { viewModel.copySelectionOriginalLink() }
        case "annotStyle":
            if !sel.text.isEmpty {
                contextButton(selectionUseUnderline ? "下划线" : "高亮", icon: selectionUseUnderline ? "underline" : "highlighter") {
                    selectionUseUnderline.toggle()
                }
            }
        case "color1", "color2", "color3":
            if !sel.text.isEmpty {
                let slot = item.id == "color1" ? 0 : (item.id == "color2" ? 1 : 2)
                if let preset = colorPreset(at: slot) {
                    Button {
                        if selectionUseUnderline {
                            viewModel.underlineCurrentSelection(wavy: false, colorOverride: preset)
                        } else {
                            viewModel.highlightCurrentSelection(colorOverride: preset)
                        }
                    } label: {
                        Circle()
                            .fill(preset.opaqueColor)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color.black.opacity(0.22), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help("\(selectionUseUnderline ? "下划线" : "高亮")·\(preset.name)")
                }
            }
        case "concepts":
            if !sel.text.isEmpty {
                contextButton("标为定义", icon: "point.3.connected.trianglepath.dotted") {
                    viewModel.markSelectionAsConceptDefinition()
                }
            }
        case "outline":
            if !sel.text.isEmpty {
                contextButton("入目录", icon: "list.bullet.indent") { viewModel.addSelectionToOutline() }
            }
        case "chat":
            if !sel.text.isEmpty {
                contextButton("对话", icon: "bubble.left") { viewModel.sendSelectionToChat(newThread: false) }
            }
        case "chatNew":
            if !sel.text.isEmpty {
                contextButton("新对话", icon: "plus.bubble") { viewModel.sendSelectionToChat(newThread: true) }
            }
        case "note":
            if !sel.text.isEmpty {
                contextButton("入笔记", icon: "note.text.badge.plus") { viewModel.sendSelectionToNotes() }
            }
        default:
            EmptyView()
        }
    }

    private func cropCaptureBar(_ capture: CropCaptureResult) -> some View {
        let visibleItems = toolbarConfig.visibleItems(for: .marquee)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Image(uiImage: capture.image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 44, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(appState.theme.borderColor))

                ForEach(visibleItems) { item in
                    marqueeToolbarItem(item)
                }

                contextButton("贴图", icon: "photo.badge.plus") {
                    viewModel.addCropAsStamp()
                }

                Divider().frame(height: 18)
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
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
    }

    @ViewBuilder
    private func marqueeToolbarItem(_ item: ToolbarItemDef) -> some View {
        switch item.id {
        case "copy":
            contextButton("复制截图", icon: "photo.on.rectangle") { viewModel.copyCropToPasteboard() }
        case "link":
            contextButton("原文链接", icon: "link") { viewModel.copyCropOriginalLink() }
        case "annotStyle":
            contextButton(viewModel.squareFilled ? "填充框" : "空心框", icon: viewModel.squareFilled ? "square.fill" : "square.dashed") {
                viewModel.squareFilled.toggle()
            }
        case "color1", "color2", "color3":
            let slot = item.id == "color1" ? 0 : (item.id == "color2" ? 1 : 2)
            if let preset = colorPreset(at: slot) {
                Button {
                    viewModel.markCropAsSquare(filled: viewModel.squareFilled, colorOverride: preset)
                } label: {
                    Circle()
                        .fill(preset.opaqueColor)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.black.opacity(0.22), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("\(viewModel.squareFilled ? "填充框" : "空心框")·\(preset.name)")
            }
        case "fold":
            contextButton("折叠", icon: "rectangle.compress.vertical") { viewModel.foldCurrentCrop() }
        case "blank":
            contextButton("插空", icon: "rectangle.expand.vertical") { viewModel.insertBlankGapUnderCrop() }
        case "translate":
            contextButton("截图翻译", icon: "globe") { viewModel.translateCurrentCrop() }
        case "outline":
            contextButton("截图目录", icon: "list.bullet.below.rectangle") { viewModel.addCropToImageOutline() }
        case "outlineText":
            contextButton("识别目录", icon: "text.viewfinder") { viewModel.recognizeCropToTextOutline() }
        case "chat":
            contextButton("问对话", icon: "bubble.left") { viewModel.sendCropToChat(newThread: false) }
        case "chatNew":
            contextButton("新对话", icon: "plus.bubble") { viewModel.sendCropToChat(newThread: true) }
        case "note":
            contextButton("入笔记", icon: "note.text.badge.plus") { viewModel.sendCropToNotes() }
        default:
            EmptyView()
        }
    }

    private func selectedTypesetAnnotBar(_ ta: TypesetAnnot) -> some View {
        HStack(spacing: 10) {
            Text("译文批注")
                .font(.caption.weight(.semibold))
                .foregroundStyle(appState.theme.secondaryText)

            HStack(spacing: 6) {
                ForEach(viewModel.annotColors) { preset in
                    Button {
                        viewModel.updateTypesetAnnotColor(ta, preset: preset)
                    } label: {
                        Circle()
                            .fill(preset.opaqueColor)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Color.black.opacity(0.2), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().frame(height: 18)

            contextButton(ta.type == "Underline" ? "切高亮" : "切下划线", icon: ta.type == "Underline" ? "highlighter" : "underline") {
                viewModel.toggleTypesetAnnotType(ta)
            }

            Divider().frame(height: 18)

            Button(role: .destructive) {
                viewModel.deleteTypesetAnnot(ta)
            } label: {
                Label("删除", systemImage: "trash")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)

            Button {
                viewModel.selectedTypesetAnnot = nil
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

    private func selectedAnnotBar(_ annot: StoredAnnot) -> some View {
        ViewThatFits(in: .horizontal) {
            annotationActions(annot)
            ScrollView(.horizontal, showsIndicators: false) { annotationActions(annot) }
        }
    }

    private func annotationActions(_ annot: StoredAnnot) -> some View {
        HStack(spacing: 10) {
            if !annot.isImageStamp {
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
            contextButton("复制", icon: "doc.on.doc") { viewModel.copySelectedAnnot() }
            contextButton("问对话", icon: "bubble.left") { viewModel.sendSelectedAnnotToChat() }
            contextButton("入笔记", icon: "note.text.badge.plus") { viewModel.sendSelectedAnnotToNotes() }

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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // 模式切换：手写 / 橡皮 / 套索删笔
                HStack(spacing: 4) {
                    inkSubModeChip("手写", icon: "pencil.tip", mode: .ink)
                    inkSubModeChip("橡皮", icon: "eraser", mode: .eraser)
                    inkSubModeChip("套索删笔", icon: "lasso", mode: .inkLasso)
                }

                Divider().frame(height: 16)

                if viewModel.toolMode == .ink {
                    // 笔色联动 annotColors + 深墨色
                    HStack(spacing: 5) {
                        Button {
                            viewModel.inkUseDarkInk = true
                        } label: {
                            Circle()
                                .fill(Color(red: 0.12, green: 0.14, blue: 0.18))
                                .frame(width: 17, height: 17)
                                .overlay(
                                    Circle().stroke(
                                        viewModel.inkUseDarkInk ? appState.theme.accent : Color.black.opacity(0.25),
                                        lineWidth: viewModel.inkUseDarkInk ? 2.2 : 0.8
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .help("深墨色")

                        ForEach(viewModel.annotColors) { preset in
                            let selected = !viewModel.inkUseDarkInk && viewModel.activeColorId == preset.id
                            Button {
                                viewModel.selectColor(preset)
                            } label: {
                                Circle()
                                    .fill(preset.opaqueColor)
                                    .frame(width: 17, height: 17)
                                    .overlay(
                                        Circle().stroke(
                                            selected ? appState.theme.primaryText : Color.black.opacity(0.2),
                                            lineWidth: selected ? 2 : 0.8
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(preset.name)
                        }
                    }

                    Divider().frame(height: 16)

                    Text("笔宽 \(String(format: "%.1f", min(max(appState.settings.inkWidthPt, 0.5), 4.0)))pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(appState.theme.primaryText)
                    Slider(
                        value: Binding(
                            get: { min(max(appState.settings.inkWidthPt, 0.5), 4.0) },
                            set: { v in appState.updateSettings { $0.inkWidthPt = v } }
                        ),
                        in: 0.5...4.0,
                        step: 0.1
                    )
                    .frame(width: 96)
                } else if viewModel.toolMode == .eraser {
                    Text("橡皮直径 \(Int(viewModel.inkEraserDiameterPt))pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(appState.theme.primaryText)
                    Slider(value: $viewModel.inkEraserDiameterPt, in: 8...36, step: 2)
                        .frame(width: 96)
                } else {
                    Text("画闭合圈删除圈内手写")
                        .font(.caption)
                        .foregroundStyle(appState.theme.secondaryText)
                }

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
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(appState.theme.borderColor))
        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private func inkSubModeChip(_ title: String, icon: String, mode: ReaderToolMode) -> some View {
        let active = viewModel.toolMode == mode
        return Button {
            viewModel.setToolMode(mode)
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? appState.theme.accent.opacity(0.16) : Color.clear, in: Capsule())
                .foregroundStyle(active ? appState.theme.accent : appState.theme.primaryText)
        }
        .buttonStyle(.plain)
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
                onJumpToPage: { page in viewModel.jumpToPage(page) },
                onJumpToPageWithY: { page, yPt in viewModel.jumpToPage(page, yPt: yPt) },
                onOpenDocument: { sha, page, yPt in
                    if sha == document.sha256 {
                        viewModel.jumpToPage(page, yPt: yPt)
                    } else {
                        viewModel.saveSessionNow()
                        appState.openDocumentBySha(sha, page: page)
                    }
                },
                onOpenChatThread: { threadId in
                    viewModel.openChatThreadById(threadId)
                }
            )
            .id("notes-\(document.sha256)-\(viewModel.notesPanelReloadToken)")
        case .chat:
            ChatPanelView(
                document: document,
                currentPage: viewModel.currentPage,
                pendingQuote: $viewModel.pendingChatQuote,
                pendingImageBase64: $viewModel.pendingChatImageBase64,
                onJumpToPage: { page in viewModel.jumpToPage(page) },
                onAddToNotes: { content in
                    viewModel.pendingNoteQuote = content
                    viewModel.activeRightPanel = .notes
                },
                onOpenDocument: { sha, page in
                    if sha == document.sha256 {
                        viewModel.jumpToPage(page)
                    } else {
                        viewModel.saveSessionNow()
                        appState.openDocumentBySha(sha, page: page)
                    }
                },
                onJumpToPageWithY: { page, yPt in
                    viewModel.jumpToPage(page, yPt: yPt)
                }
            )
            .id("chat-\(document.sha256)-\(viewModel.chatPanelReloadToken)")
        case .translation:
            TranslationPanelView(
                document: document,
                engine: viewModel.engine,
                currentPage: viewModel.currentPage,
                folds: $viewModel.folds,
                pendingSelectionText: $viewModel.pendingTranslateText,
                onFoldsChanged: { updated in viewModel.applyExternalFolds(updated) },
                onJumpToPage: { page in viewModel.jumpToPage(page) }
            )
        case .concepts:
            ConceptsPanelView(
                document: document,
                engine: viewModel.engine,
                currentPage: viewModel.currentPage,
                onJumpToPage: { page in
                    viewModel.isConceptsFullscreen = false
                    viewModel.jumpToPage(page)
                },
                onToggleFullscreen: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        viewModel.isConceptsFullscreen.toggle()
                    }
                },
                onOpenChatThread: { threadId in
                    viewModel.isConceptsFullscreen = false
                    viewModel.openChatThreadById(threadId)
                },
                onOpenNote: { noteId in
                    viewModel.isConceptsFullscreen = false
                    viewModel.openNoteById(noteId)
                }
            )
        }
    }
}

// MARK: - Split Dual-Column Reading Pane (With Annotations, Folds, Layout & Live Same-Doc Sync)

private struct SplitReaderPane: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var mainViewModel: ReaderViewModel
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
    @State private var otherAnnotations: [StoredAnnot] = []
    @State private var otherFolds: [FoldMark] = []
    @State private var otherCrop: CropInsets = CropInsets()

    init(
        mainViewModel: ReaderViewModel,
        initialDoc: LibraryDoc,
        onSelectDoc: @escaping (LibraryDoc) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.mainViewModel = mainViewModel
        self.initialDoc = initialDoc
        self.onSelectDoc = onSelectDoc
        self.onClose = onClose
        _activeDoc = State(initialValue: initialDoc)
    }

    private var isSameDoc: Bool {
        activeDoc.sha256 == mainViewModel.document.sha256
    }

    private var effectiveAnnotations: [StoredAnnot] {
        isSameDoc ? mainViewModel.annotations : otherAnnotations
    }

    private var effectiveFolds: [FoldMark] {
        isSameDoc ? mainViewModel.folds : otherFolds
    }

    private var effectiveCrop: CropInsets {
        isSameDoc ? mainViewModel.cropInsets : otherCrop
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
                                let pageAnnots = effectiveAnnotations.filter { $0.pageIndex == idx }
                                let pageLayouts = isSameDoc
                                    ? (mainViewModel.layoutBlocksByPage[idx] ?? [])
                                    : appState.readerRepo.loadPageLayoutBlocks(sha256: activeDoc.sha256, pageIndex: idx)
                                PdfPageOverlayView(
                                    engine: eng,
                                    pageIndex: idx,
                                    displayWidth: width,
                                    settings: appState.settings,
                                    theme: appState.theme,
                                    cropInsets: effectiveCrop,
                                    toolMode: .browse,
                                    isPanMode: true,
                                    activeColor: mainViewModel.activeColorPreset,
                                    annotations: pageAnnots,
                                    annotColors: mainViewModel.annotColors,
                                    selectedAnnotId: nil,
                                    folds: effectiveFolds,
                                    searchHighlights: [],
                                    textSelection: nil,
                                    layoutBlocks: pageLayouts,
                                    references: [],
                                    stampImageLoader: { assetId in mainViewModel.loadStampImage(assetId: assetId) },
                                    onTapPoint: { _, _ in },
                                    onDragRect: { _ in },
                                    onInkStroke: { _ in },
                                    onEraseBegin: {},
                                    onErasePoint: { _ in },
                                    onEraseEnd: {},
                                    onToggleFold: { foldIdx in
                                        if isSameDoc { mainViewModel.toggleFoldCollapsed(at: foldIdx) }
                                    },
                                    onDeleteFold: { foldIdx in
                                        if isSameDoc { mainViewModel.deleteFold(at: foldIdx) }
                                    },
                                    onSelectReference: { _ in }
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
        if !isSameDoc {
            otherAnnotations = appState.readerRepo.loadAnnotations(sha256: activeDoc.sha256)
            otherFolds = appState.readerRepo.loadFolds(sha256: activeDoc.sha256)
            otherCrop = saved.crop
        }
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

// MARK: - Fold / Translation Block Editor Sheet

private struct FoldBlockEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let foldIndex: Int
    @ObservedObject var viewModel: ReaderViewModel

    @State private var draftText: String = ""
    @State private var draftHeight: Double = 72
    @State private var isRetranslating: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("译文 / 插空内容") {
                    TextEditor(text: $draftText)
                        .frame(minHeight: 160)
                }
                Section("预留高度") {
                    HStack {
                        Text("\(Int(draftHeight)) pt")
                            .font(.caption.monospacedDigit())
                            .frame(width: 56, alignment: .leading)
                        Slider(value: $draftHeight, in: 36...420, step: 4)
                    }
                }
                Section("操作") {
                    Button {
                        isRetranslating = true
                        Task {
                            await viewModel.retranslateFold(at: foldIndex)
                            if viewModel.folds.indices.contains(foldIndex) {
                                draftText = viewModel.folds[foldIndex].text
                            }
                            isRetranslating = false
                        }
                    } label: {
                        if isRetranslating {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在重译...")
                            }
                        } else {
                            Label("单块重译", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isRetranslating)

                    Button(role: .destructive) {
                        viewModel.deleteFold(at: foldIndex)
                        dismiss()
                    } label: {
                        Label("删除此折叠/译文块", systemImage: "trash")
                    }
                }
            }
            .navigationTitle("编辑折叠/译文块")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        viewModel.updateFold(at: foldIndex, text: draftText, gapHeight: draftHeight)
                        dismiss()
                    }
                }
            }
            .onAppear {
                if viewModel.folds.indices.contains(foldIndex) {
                    let f = viewModel.folds[foldIndex]
                    draftText = f.text
                    draftHeight = max(36, f.gapHeight > 0 ? f.gapHeight : 72)
                }
            }
        }
    }
}

// MARK: - Document Info Sheet

private struct DocumentInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    let info: DocumentInfoSummary

    var body: some View {
        NavigationStack {
            List {
                Section("文件信息") {
                    infoRow("文件名", info.fileName)
                    infoRow("页数", "\(info.pageCount) 页")
                    infoRow("文件大小", ByteCountFormatter.string(fromByteCount: info.fileSizeBytes, countStyle: .file))
                    HStack {
                        Text("SHA-256")
                            .foregroundStyle(appState.theme.secondaryText)
                        Spacer()
                        Text(info.sha256)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button {
                            UIPasteboard.general.string = info.sha256
                            appState.showToast("已复制 SHA-256")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Section("PDF 元数据") {
                    infoRow("标题", info.pdfTitle)
                    infoRow("作者", info.pdfAuthor)
                    infoRow("主题", info.pdfSubject)
                    infoRow("创建工具", info.pdfCreator)
                    infoRow("生成引擎", info.pdfProducer)
                    infoRow("创建日期", info.creationDateText)
                }
                Section("水印检测") {
                    Text(info.watermarkSummary)
                        .font(.callout)
                        .foregroundStyle(appState.theme.primaryText)
                }
            }
            .navigationTitle("文档信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .foregroundStyle(appState.theme.secondaryText)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

private struct SplitVisiblePageKey: PreferenceKey {
    static var defaultValue: [Int: PageVisibilityMetric] = [:]
    static func reduce(value: inout [Int: PageVisibilityMetric], nextValue: () -> [Int: PageVisibilityMetric]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
