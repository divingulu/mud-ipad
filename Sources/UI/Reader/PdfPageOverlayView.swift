import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

private enum PdfRenderQueue {
    static let serial = DispatchQueue(label: "org.mud.ipad.pdf.render", qos: .userInitiated)
}

public struct PageCoordinateMapper: Equatable {
    public let flowLayout: PageFlowLayout
    public let visLeft: Double
    public let visWidth: Double
    public let scale: CGFloat
    public let displayWidth: CGFloat
    public let displayHeight: CGFloat

    public init(flowLayout: PageFlowLayout, crop: CropInsets, displayWidth: CGFloat) {
        self.flowLayout = flowLayout
        let left = min(max(crop.left, 0), max(0, flowLayout.pdfWidth - 20))
        let right = max(left + 20, flowLayout.pdfWidth - max(crop.right, 0))
        let width = max(20, right - left)
        let s = max(0.1, displayWidth / CGFloat(width))
        self.visLeft = left
        self.visWidth = width
        self.scale = s
        self.displayWidth = displayWidth
        self.displayHeight = max(40, CGFloat(flowLayout.flowHeight) * s)
    }

    public func pdfPointToView(_ pt: Point2D) -> CGPoint? {
        guard let flowY = flowLayout.pdfYToFlowY(pt.y) else { return nil }
        return CGPoint(
            x: CGFloat(pt.x - visLeft) * scale,
            y: CGFloat(flowY) * scale
        )
    }

    public func pdfRectToViewSlices(_ rect: RectPt) -> [CGRect] {
        var result: [CGRect] = []
        let vx = CGFloat(rect.x - visLeft) * scale
        let vw = CGFloat(rect.w) * scale
        for seg in flowLayout.segments {
            guard case .pdfSlice(let pdfTop, let pdfBottom, let flowTop) = seg else { continue }
            let interTop = max(rect.y, pdfTop)
            let interBottom = min(rect.bottom, pdfBottom)
            if interBottom > interTop {
                let vy = CGFloat(flowTop + (interTop - pdfTop)) * scale
                let vh = max(1, CGFloat(interBottom - interTop) * scale)
                result.append(CGRect(x: vx, y: vy, width: max(1, vw), height: vh))
            }
        }
        return result
    }

    public func viewPointToPdf(_ point: CGPoint) -> Point2D {
        // 手势开始后 UIKit 仍会送达页外采样；负流坐标不能落入 flowYToPdfY 的页底兜底。
        let flowY = min(max(Double(point.y) / Double(scale), 0), flowLayout.flowHeight)
        let pdfX = min(max(Double(point.x) / Double(scale), 0), visWidth) + visLeft
        let pdfY = min(max(flowLayout.flowYToPdfY(flowY), 0), flowLayout.pdfHeight)
        return Point2D(x: pdfX, y: pdfY)
    }

    func eraserPointToPdf(_ point: CGPoint) -> Point2D? {
        guard point.x >= 0, point.x <= displayWidth,
              point.y >= 0, point.y <= CGFloat(flowLayout.flowHeight) * scale,
              !isInsideFoldGap(viewY: point.y) else { return nil }
        return viewPointToPdf(point)
    }

    public func viewRectToPdf(_ rect: CGRect) -> RectPt {
        let p0 = viewPointToPdf(CGPoint(x: rect.minX, y: rect.minY))
        let p1 = viewPointToPdf(CGPoint(x: rect.maxX, y: rect.maxY))
        let lx = min(p0.x, p1.x)
        let ty = min(p0.y, p1.y)
        let rx = max(p0.x, p1.x)
        let by = max(p0.y, p1.y)
        return RectPt(x: lx, y: ty, w: max(1, rx - lx), h: max(1, by - ty))
    }

    public func isInsideFoldGap(viewY: CGFloat) -> Bool {
        let flowY = Double(viewY) / Double(scale)
        for seg in flowLayout.segments {
            if case .foldGap(_, _, let top, let height, _, _, _) = seg {
                if flowY >= top && flowY <= top + height {
                    return true
                }
            }
        }
        return false
    }
}

public struct PdfPageOverlayView: View {
    public let engine: PdfEngine
    public let pageIndex: Int
    public let displayWidth: CGFloat
    public let settings: AppSettings
    public let theme: MudTheme
    public let cropInsets: CropInsets
    public let toolMode: ReaderToolMode
    public let isPanMode: Bool
    public let eraserRadiusPt: Double
    public let activeColor: AnnotColorPreset
    public let annotations: [StoredAnnot]
    public let annotColors: [AnnotColorPreset]
    public let selectedAnnotId: Int64?
    public let typesetAnnots: [TypesetAnnot]
    public let selectedTypesetAnnotId: String?
    public let folds: [FoldMark]
    public let searchHighlights: [SearchHighlightQuad]
    public let textSelection: TextSelectionResult?
    public let layoutBlocks: [LayoutBlock]
    public let references: [PageReferenceItem]
    public let reflowDraft: ReflowPageDraft?
    public let isReflowBusy: Bool
    public let isVisualCropping: Bool
    public let draftCropInsets: CropInsets
    public let highlightFlashY: Double?

    public let stampImageLoader: ((String) -> UIImage?)?
    public let onTapPoint: (Point2D, Bool) -> Void
    public let onDragRect: (RectPt) -> Void
    public let onInkStroke: ([InkPointPt]) -> Void
    public let onInkLasso: (([Point2D]) -> Void)?
    public let onEraseBegin: () -> Void
    public let onErasePoint: (Point2D) -> Void
    public let onEraseEnd: () -> Void
    public let onToggleFold: (Int) -> Void
    public let onDeleteFold: (Int) -> Void
    public let onEditFold: ((Int) -> Void)?
    public let onSelectTypesetAnnot: ((TypesetAnnot) -> Void)?
    public let onAddTypesetAnnot: ((Int, String) -> Void)?
    public let onSelectStamp: ((StoredAnnot) -> Void)?
    public let onUpdateStampRect: ((Int64, RectPt) -> Void)?
    public let onUpdateDraftCrop: ((CropInsets) -> Void)?
    public let onToggleReflow: ((Bool) -> Void)?
    public let onTriggerReflow: (() -> Void)?
    public let onPasteStampHere: (() -> Void)?
    public let onSelectReference: (PageReferenceItem) -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var renderedImage: UIImage?
    @State private var activeRefPopoverClusterId: String?

    public init(
        engine: PdfEngine,
        pageIndex: Int,
        displayWidth: CGFloat,
        settings: AppSettings,
        theme: MudTheme,
        cropInsets: CropInsets,
        toolMode: ReaderToolMode,
        isPanMode: Bool = false,
        eraserRadiusPt: Double = 11.0,
        activeColor: AnnotColorPreset,
        annotations: [StoredAnnot],
        annotColors: [AnnotColorPreset],
        selectedAnnotId: Int64?,
        typesetAnnots: [TypesetAnnot] = [],
        selectedTypesetAnnotId: String? = nil,
        folds: [FoldMark],
        searchHighlights: [SearchHighlightQuad],
        textSelection: TextSelectionResult?,
        layoutBlocks: [LayoutBlock],
        references: [PageReferenceItem],
        reflowDraft: ReflowPageDraft? = nil,
        isReflowBusy: Bool = false,
        isVisualCropping: Bool = false,
        draftCropInsets: CropInsets = CropInsets(),
        highlightFlashY: Double? = nil,
        stampImageLoader: ((String) -> UIImage?)? = nil,
        onTapPoint: @escaping (Point2D, Bool) -> Void,
        onDragRect: @escaping (RectPt) -> Void,
        onInkStroke: @escaping ([InkPointPt]) -> Void,
        onInkLasso: (([Point2D]) -> Void)? = nil,
        onEraseBegin: @escaping () -> Void,
        onErasePoint: @escaping (Point2D) -> Void,
        onEraseEnd: @escaping () -> Void,
        onToggleFold: @escaping (Int) -> Void,
        onDeleteFold: @escaping (Int) -> Void,
        onEditFold: ((Int) -> Void)? = nil,
        onSelectTypesetAnnot: ((TypesetAnnot) -> Void)? = nil,
        onAddTypesetAnnot: ((Int, String) -> Void)? = nil,
        onSelectStamp: ((StoredAnnot) -> Void)? = nil,
        onUpdateStampRect: ((Int64, RectPt) -> Void)? = nil,
        onUpdateDraftCrop: ((CropInsets) -> Void)? = nil,
        onToggleReflow: ((Bool) -> Void)? = nil,
        onTriggerReflow: (() -> Void)? = nil,
        onPasteStampHere: (() -> Void)? = nil,
        onSelectReference: @escaping (PageReferenceItem) -> Void
    ) {
        self.engine = engine
        self.pageIndex = pageIndex
        self.displayWidth = displayWidth
        self.settings = settings
        self.theme = theme
        self.cropInsets = cropInsets
        self.toolMode = toolMode
        self.isPanMode = isPanMode
        self.eraserRadiusPt = eraserRadiusPt
        self.activeColor = activeColor
        self.annotations = annotations
        self.annotColors = annotColors
        self.selectedAnnotId = selectedAnnotId
        self.typesetAnnots = typesetAnnots
        self.selectedTypesetAnnotId = selectedTypesetAnnotId
        self.folds = folds
        self.searchHighlights = searchHighlights
        self.textSelection = textSelection
        self.layoutBlocks = layoutBlocks
        self.references = references
        self.reflowDraft = reflowDraft
        self.isReflowBusy = isReflowBusy
        self.isVisualCropping = isVisualCropping
        self.draftCropInsets = draftCropInsets
        self.highlightFlashY = highlightFlashY
        self.stampImageLoader = stampImageLoader
        self.onTapPoint = onTapPoint
        self.onDragRect = onDragRect
        self.onInkStroke = onInkStroke
        self.onInkLasso = onInkLasso
        self.onEraseBegin = onEraseBegin
        self.onErasePoint = onErasePoint
        self.onEraseEnd = onEraseEnd
        self.onToggleFold = onToggleFold
        self.onDeleteFold = onDeleteFold
        self.onEditFold = onEditFold
        self.onSelectTypesetAnnot = onSelectTypesetAnnot
        self.onAddTypesetAnnot = onAddTypesetAnnot
        self.onSelectStamp = onSelectStamp
        self.onUpdateStampRect = onUpdateStampRect
        self.onUpdateDraftCrop = onUpdateDraftCrop
        self.onToggleReflow = onToggleReflow
        self.onTriggerReflow = onTriggerReflow
        self.onPasteStampHere = onPasteStampHere
        self.onSelectReference = onSelectReference
    }

    private var pageSize: PageSizePt {
        engine.pageSize(at: pageIndex)
    }

    private var effectiveCropForDisplay: CropInsets {
        isVisualCropping ? CropInsets() : cropInsets
    }

    private var flowLayout: PageFlowLayout {
        FoldFlowLayout.buildPageFlow(
            pageIndex: pageIndex,
            pdfWidth: pageSize.width,
            pdfHeight: pageSize.height,
            folds: folds,
            crop: effectiveCropForDisplay,
            showTranslations: settings.translateVisible
        )
    }

    private var mapper: PageCoordinateMapper {
        PageCoordinateMapper(flowLayout: flowLayout, crop: effectiveCropForDisplay, displayWidth: displayWidth)
    }

    private var renderScale: CGFloat {
        let raw = mapper.scale * max(displayScale, 1.0)
        let bucketed = (raw * 4).rounded() / 4
        return min(max(bucketed, 1.0), 3.0)
    }

    private var renderTaskId: String {
        let b = Int((settings.pdfBrightness * 100).rounded())
        return "\(pageIndex)_\(Int((renderScale * 100).rounded()))_\(settings.pdfInverted ? 1 : 0)_\(settings.pdfPaperTint ? 1 : 0)_\(b)"
    }

    public var body: some View {
        let currentMapper = mapper
        let currentFlow = currentMapper.flowLayout

        Group {
            if let draft = reflowDraft, draft.visible {
                reflowCardView(draft: draft, minHeight: currentMapper.displayHeight)
            } else {
                ZStack(alignment: .topLeading) {
                    pageSurfaceCanvas(mapper: currentMapper)

                    if !isVisualCropping {
                        PageInteractionOverlay(
                            mapper: currentMapper,
                            toolMode: toolMode,
                            isPanMode: isPanMode,
                            stylusOnlyInk: settings.stylusOnlyInk,
                            inkWidthPt: settings.inkWidthPt,
                            eraserRadiusPt: eraserRadiusPt,
                            activeColor: activeColor,
                            onTapPoint: onTapPoint,
                            onDragRect: onDragRect,
                            onInkStroke: onInkStroke,
                            onInkLasso: onInkLasso,
                            onEraseBegin: onEraseBegin,
                            onErasePoint: onErasePoint,
                            onEraseEnd: onEraseEnd
                        )
                        .frame(width: currentMapper.displayWidth, height: currentMapper.displayHeight)
                    }

                    stampsOverlayLayer(mapper: currentMapper)

                    foldGapOverlayLayer(flow: currentFlow, mapper: currentMapper)

                    referenceBarsLayer(mapper: currentMapper)

                    if let flashY = highlightFlashY,
                       let flowY = currentFlow.pdfYToFlowY(flashY) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(theme.accent.opacity(0.24))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(theme.accent, lineWidth: 1.5))
                            .frame(width: max(40, currentMapper.displayWidth - 20), height: 28)
                            .offset(x: 10, y: max(0, CGFloat(flowY) * currentMapper.scale - 14))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }

                    if isVisualCropping {
                        VisualCropOverlayLayer(
                            pageSize: pageSize,
                            displaySize: CGSize(width: currentMapper.displayWidth, height: currentMapper.displayHeight),
                            scale: currentMapper.scale,
                            draftCrop: draftCropInsets,
                            onUpdate: { next in onUpdateDraftCrop?(next) }
                        )
                    } else {
                        pageCornerMenuOverlay
                    }
                }
                .frame(width: currentMapper.displayWidth, height: currentMapper.displayHeight, alignment: .topLeading)
                .background(settings.pdfPaperTint ? Color(red: 0.969, green: 0.953, blue: 0.910) : Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
                .task(id: renderTaskId) {
                    await loadRenderedPage()
                }
            }
        }
    }

    private func reflowCardView(draft: ReflowPageDraft, minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("第 \(pageIndex + 1) 页 · 原文重排", systemImage: "doc.plaintext")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                Spacer()
                if isReflowBusy {
                    ProgressView().controlSize(.mini)
                }
                if let onTriggerReflow {
                    Button("重新重排") { onTriggerReflow() }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isReflowBusy)
                }
                Button("恢复原页") {
                    onToggleReflow?(false)
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            Divider()
            MarkdownView(
                text: draft.markdown,
                fontSize: 15,
                imageInverted: settings.imageInverted
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .frame(width: displayWidth, alignment: .topLeading)
        .frame(minHeight: min(max(minHeight, 260), 680), alignment: .topLeading)
        .background(settings.pdfPaperTint ? Color(red: 0.969, green: 0.953, blue: 0.910) : theme.surfaceBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.accent.opacity(0.35), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
    }

    private var pageCornerMenuOverlay: some View {
        HStack(spacing: 4) {
            Spacer()
            if isReflowBusy {
                ProgressView()
                    .controlSize(.mini)
                    .padding(6)
                    .background(.ultraThinMaterial, in: Circle())
            } else {
                Menu {
                    if let draft = reflowDraft {
                        Button {
                            onToggleReflow?(!draft.visible)
                        } label: {
                            Label(draft.visible ? "恢复原页" : "查看重排稿", systemImage: "doc.plaintext")
                        }
                    }
                    if let onTriggerReflow {
                        Button {
                            onTriggerReflow()
                        } label: {
                            Label("用模型重排本页", systemImage: "text.alignleft")
                        }
                    }
                    if let onPasteStampHere {
                        Button {
                            onPasteStampHere()
                        } label: {
                            Label("粘贴图片为贴图", systemImage: "photo.badge.plus")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText.opacity(0.65))
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
    }

    // MARK: - Canvas Drawing

    private func pageSurfaceCanvas(mapper: PageCoordinateMapper) -> some View {
        Canvas { context, size in
            drawPdfSlices(in: &context, size: size, mapper: mapper)
            if settings.layoutBoxesVisible {
                drawLayoutBlocks(in: &context, mapper: mapper)
            }
            drawSearchHighlights(in: &context, mapper: mapper)
            drawAnnotations(in: &context, mapper: mapper)
            drawTextSelection(in: &context, mapper: mapper)
            if settings.foldLinesVisible {
                drawFoldGuideLines(in: &context, size: size, mapper: mapper)
            }
        }
        .frame(width: mapper.displayWidth, height: mapper.displayHeight)
    }

    private func drawPdfSlices(in context: inout GraphicsContext, size: CGSize, mapper: PageCoordinateMapper) {
        let s = mapper.scale
        guard let image = renderedImage else {
            let placeholder = CGRect(origin: .zero, size: size)
            context.fill(Path(placeholder), with: .color(Color.gray.opacity(0.08)))
            return
        }
        let resolved = context.resolve(Image(uiImage: image))
        let fullW = CGFloat(mapper.flowLayout.pdfWidth) * s
        let fullH = CGFloat(mapper.flowLayout.pdfHeight) * s

        for seg in mapper.flowLayout.segments {
            guard case .pdfSlice(let pdfTop, let pdfBottom, let flowTop) = seg else { continue }
            let sliceH = max(0, CGFloat(pdfBottom - pdfTop) * s)
            guard sliceH > 0 else { continue }
            let sliceRect = CGRect(x: 0, y: CGFloat(flowTop) * s, width: size.width, height: sliceH)
            let fullOrigin = CGPoint(
                x: -CGFloat(mapper.visLeft) * s,
                y: CGFloat(flowTop - pdfTop) * s
            )
            let fullRect = CGRect(origin: fullOrigin, size: CGSize(width: fullW, height: fullH))
            context.drawLayer { layerCtx in
                layerCtx.clip(to: Path(sliceRect))
                layerCtx.draw(resolved, in: fullRect)
            }
        }
    }

    private func drawLayoutBlocks(in context: inout GraphicsContext, mapper: PageCoordinateMapper) {
        let dash = StrokeStyle(lineWidth: 1, dash: [4, 3])
        for block in layoutBlocks {
            let slices = mapper.pdfRectToViewSlices(block.bbox)
            let color = layoutCategoryColor(block.category)
            for rect in slices {
                context.stroke(Path(rect), with: .color(color.opacity(0.65)), style: dash)
            }
            if let first = slices.first {
                var tag = context.resolve(
                    Text(block.category).font(.system(size: 9, weight: .medium, design: .monospaced))
                )
                tag.shading = .color(color)
                context.draw(tag, at: CGPoint(x: first.minX + 4, y: first.minY + 6), anchor: .topLeading)
            }
        }
    }

    private func layoutCategoryColor(_ category: String) -> Color {
        if category.contains("title") || category.contains("heading") { return .purple }
        if category.contains("table") || category.contains("figure") || category.contains("image") { return .teal }
        if category.contains("formula") || category.contains("equation") { return .orange }
        return .blue
    }

    private func drawSearchHighlights(in context: inout GraphicsContext, mapper: PageCoordinateMapper) {
        for item in searchHighlights {
            let slices = mapper.pdfRectToViewSlices(item.quad.rect)
            for rect in slices {
                if item.isCurrent {
                    context.fill(Path(rect), with: .color(Color.orange.opacity(0.42)))
                    context.stroke(Path(rect), with: .color(Color.orange), lineWidth: 1.5)
                } else {
                    context.fill(Path(rect), with: .color(Color.yellow.opacity(0.35)))
                }
            }
        }
    }

    private func drawAnnotations(in context: inout GraphicsContext, mapper: PageCoordinateMapper) {
        for annot in annotations {
            if annot.isImageStamp { continue }
            let baseColor = resolveAnnotColor(annot)
            let opacity = resolveAnnotOpacity(annot)

            if annot.isInk {
                drawInkAnnot(annot, color: baseColor.opacity(opacity), in: &context, mapper: mapper)
            } else {
                drawShapeAnnot(annot, color: baseColor, opacity: opacity, in: &context, mapper: mapper)
            }

            if annot.id == selectedAnnotId {
                drawSelectionOutline(for: annot, in: &context, mapper: mapper)
            }
        }
    }

    private func drawShapeAnnot(
        _ annot: StoredAnnot,
        color: Color,
        opacity: Double,
        in context: inout GraphicsContext,
        mapper: PageCoordinateMapper
    ) {
        for q in annot.quads {
            let slices = mapper.pdfRectToViewSlices(q.rect)
            for rect in slices {
                switch annot.type {
                case "Highlight":
                    context.fill(Path(rect), with: .color(color.opacity(min(max(opacity, 0.2), 0.75))))
                case "Underline":
                    var line = Path()
                    let y = rect.maxY - 1
                    line.move(to: CGPoint(x: rect.minX, y: y))
                    line.addLine(to: CGPoint(x: rect.maxX, y: y))
                    context.stroke(line, with: .color(color.opacity(max(opacity, 0.85))), lineWidth: 2.0)
                case "Squiggly":
                    let squiggle = makeSquigglyPath(fromX: rect.minX, toX: rect.maxX, baselineY: rect.maxY - 1.5)
                    context.stroke(squiggle, with: .color(color.opacity(max(opacity, 0.85))), lineWidth: 1.5)
                case "Square":
                    if annot.squareStyle == "fill" {
                        context.fill(Path(rect), with: .color(color.opacity(min(opacity, 0.35))))
                    }
                    context.stroke(Path(rect), with: .color(color.opacity(max(opacity, 0.85))), lineWidth: 1.8)
                default:
                    context.fill(Path(rect), with: .color(color.opacity(min(opacity, 0.45))))
                }
            }
        }
    }

    private func drawInkAnnot(
        _ annot: StoredAnnot,
        color: Color,
        in context: inout GraphicsContext,
        mapper: PageCoordinateMapper
    ) {
        guard let stroke = InkGeometry.decodeContents(annot.contents), !stroke.outline.isEmpty else { return }
        var viewPoints: [CGPoint] = []
        viewPoints.reserveCapacity(stroke.outline.count)
        for p in stroke.outline {
            if let vp = mapper.pdfPointToView(p) {
                viewPoints.append(vp)
            }
        }
        guard viewPoints.count >= 3 else { return }
        var path = Path()
        path.move(to: viewPoints[0])
        for pt in viewPoints.dropFirst() {
            path.addLine(to: pt)
        }
        path.closeSubpath()
        context.fill(path, with: .color(color))
    }

    private func drawSelectionOutline(for annot: StoredAnnot, in context: inout GraphicsContext, mapper: PageCoordinateMapper) {
        guard !annot.quads.isEmpty else { return }
        let minX = annot.quads.map { $0.minX }.min() ?? 0
        let minY = annot.quads.map { $0.minY }.min() ?? 0
        let maxX = annot.quads.map { $0.maxX }.max() ?? 0
        let maxY = annot.quads.map { $0.maxY }.max() ?? 0
        let unionRect = RectPt(x: minX, y: minY, w: max(1, maxX - minX), h: max(1, maxY - minY))
        let slices = mapper.pdfRectToViewSlices(unionRect)
        let dash = StrokeStyle(lineWidth: 1.6, dash: [5, 3])
        for rect in slices {
            let expanded = rect.insetBy(dx: -3, dy: -3)
            context.stroke(Path(roundedRect: expanded, cornerRadius: 3), with: .color(theme.accent), style: dash)
        }
    }

    private func drawTextSelection(in context: inout GraphicsContext, mapper: PageCoordinateMapper) {
        guard let sel = textSelection, sel.pageIndex == pageIndex else { return }
        if sel.isLayoutBlock {
            for rect in mapper.pdfRectToViewSlices(sel.boundingRect) {
                context.stroke(Path(rect), with: .color(theme.accent), lineWidth: 2)
            }
        }
        for q in sel.quads {
            for rect in mapper.pdfRectToViewSlices(q.rect) {
                context.fill(Path(rect), with: .color(theme.accent.opacity(0.28)))
            }
        }
    }

    private func drawFoldGuideLines(in context: inout GraphicsContext, size: CGSize, mapper: PageCoordinateMapper) {
        let dash = StrokeStyle(lineWidth: 1, dash: [4, 4])
        for f in folds where !f.blank && !f.collapsed {
            if f.startPage == pageIndex, let fy = mapper.flowLayout.pdfYToFlowY(f.startY) {
                let y = CGFloat(fy) * mapper.scale
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(p, with: .color(theme.accent.opacity(0.45)), style: dash)
            }
            if f.endPage == pageIndex, let fy = mapper.flowLayout.pdfYToFlowY(f.endY) {
                let y = CGFloat(fy) * mapper.scale
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(p, with: .color(theme.accent.opacity(0.45)), style: dash)
            }
        }
    }

    private func makeSquigglyPath(fromX: CGFloat, toX: CGFloat, baselineY: CGFloat) -> Path {
        var path = Path()
        guard toX > fromX else { return path }
        let step: CGFloat = 4.0
        let amp: CGFloat = 1.6
        var x = fromX
        var up = true
        path.move(to: CGPoint(x: x, y: baselineY))
        while x < toX {
            let nextX = min(toX, x + step)
            let midX = (x + nextX) * 0.5
            let dy = up ? -amp : amp
            path.addLine(to: CGPoint(x: midX, y: baselineY + dy))
            path.addLine(to: CGPoint(x: nextX, y: baselineY))
            x = nextX
            up.toggle()
        }
        return path
    }

    private func resolveAnnotColor(_ annot: StoredAnnot) -> Color {
        if let rgb = annot.colorRgb, rgb.count >= 3 {
            return Color(red: min(max(rgb[0], 0), 1), green: min(max(rgb[1], 0), 1), blue: min(max(rgb[2], 0), 1))
        }
        if let cid = annot.colorId, let preset = annotColors.first(where: { $0.id == cid }) {
            return preset.opaqueColor
        }
        return Color(red: 1.0, green: 0.922, blue: 0.349)
    }

    private func resolveAnnotOpacity(_ annot: StoredAnnot) -> Double {
        if let op = annot.opacity {
            return min(max(op, 0.15), 1.0)
        }
        if let cid = annot.colorId, let preset = annotColors.first(where: { $0.id == cid }) {
            return preset.opacity
        }
        return annot.isInk ? 0.92 : 0.48
    }

    // MARK: - Image Stamps Layer (Draggable & Proportionally Resizable)

    private func stampsOverlayLayer(mapper: PageCoordinateMapper) -> some View {
        let stamps = annotations.filter { $0.isImageStamp }
        return ZStack(alignment: .topLeading) {
            ForEach(stamps) { stamp in
                if let rect = stamp.quads.first?.rect,
                   let firstSlice = mapper.pdfRectToViewSlices(rect).first {
                    StampOverlayItemView(
                        annot: stamp,
                        pdfRect: rect,
                        viewFrame: firstSlice,
                        mapper: mapper,
                        image: stamp.imageAssetId.flatMap { stampImageLoader?($0) },
                        imageInverted: settings.imageInverted,
                        isSelected: stamp.id == selectedAnnotId,
                        theme: theme,
                        onSelect: { onSelectStamp?(stamp) },
                        onCommitRect: { newRect in onUpdateStampRect?(stamp.id, newRect) }
                    )
                }
            }
        }
    }

    // MARK: - Fold Bars & Translation Cards

    private func foldGapOverlayLayer(flow: PageFlowLayout, mapper: PageCoordinateMapper) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(flow.segments.enumerated()), id: \.offset) { _, seg in
                if case .foldGap(let foldIndex, let fold, let flowTop, let flowHeight, _, _, _) = seg {
                    let y = CGFloat(flowTop) * mapper.scale
                    let h = max(22, CGFloat(flowHeight) * mapper.scale)
                    if fold.blank {
                        let foldTypesetAnnots = typesetAnnots.filter { $0.foldIndex == foldIndex }
                        FoldBlankGapCard(
                            fold: fold,
                            typesetAnnots: foldTypesetAnnots,
                            selectedTypesetAnnotId: selectedTypesetAnnotId,
                            theme: theme,
                            showGuideBorder: settings.translateFoldLinesVisible,
                            onEdit: { onEditFold?(foldIndex) },
                            onSelectTypesetAnnot: { ta in onSelectTypesetAnnot?(ta) },
                            onQuickAnnotateText: { text in onAddTypesetAnnot?(foldIndex, text) },
                            onDelete: { onDeleteFold(foldIndex) }
                        )
                        .frame(width: mapper.displayWidth, height: h)
                        .offset(y: y)
                    } else {
                        FoldCollapsedStrip(
                            fold: fold,
                            theme: theme,
                            onExpand: { onToggleFold(foldIndex) },
                            onDelete: { onDeleteFold(foldIndex) }
                        )
                        .frame(width: mapper.displayWidth, height: h)
                        .offset(y: y)
                    }
                }
            }
        }
    }

    // MARK: - Margin Reference Bars (with Summary Preview Popover)

    private struct RefBarCluster: Identifiable {
        let id: String
        let isLeft: Bool
        let barTop: CGFloat
        let barHeight: CGFloat
        let primaryKind: String
        let items: [PageReferenceItem]
    }

    private func buildRefClusters(mapper: PageCoordinateMapper) -> [RefBarCluster] {
        let filtered = references.filter { ref in
            if ref.kind == "chat" { return settings.chatRefsVisible }
            if ref.kind == "note" { return settings.notesRefsVisible }
            return true
        }
        var clusters: [RefBarCluster] = []
        for ref in filtered {
            let yStart = ref.yPt ?? (mapper.flowLayout.visiblePdfTop + 8)
            guard let flowStart = mapper.flowLayout.pdfYToFlowY(yStart) else { continue }
            let flowEnd: Double = {
                if let endY = ref.endYPt, let fe = mapper.flowLayout.pdfYToFlowY(endY) {
                    return max(fe, flowStart + 18)
                }
                return flowStart + 24
            }()
            let barTop = CGFloat(flowStart) * mapper.scale
            let barH = max(18, CGFloat(flowEnd - flowStart) * mapper.scale)
            let placeLeft = (ref.kind == "note" && settings.referenceBarLeft)
                || (!settings.referenceBarRight && settings.referenceBarLeft)

            if let idx = clusters.firstIndex(where: { $0.isLeft == placeLeft && abs($0.barTop - barTop) <= 22 }) {
                var merged = clusters[idx]
                let top = min(merged.barTop, barTop)
                let bottom = max(merged.barTop + merged.barHeight, barTop + barH)
                merged = RefBarCluster(
                    id: merged.id,
                    isLeft: placeLeft,
                    barTop: top,
                    barHeight: max(18, bottom - top),
                    primaryKind: merged.primaryKind,
                    items: merged.items + [ref]
                )
                clusters[idx] = merged
            } else {
                clusters.append(RefBarCluster(
                    id: ref.id,
                    isLeft: placeLeft,
                    barTop: barTop,
                    barHeight: barH,
                    primaryKind: ref.kind,
                    items: [ref]
                ))
            }
        }
        return clusters
    }

    private func referenceBarsLayer(mapper: PageCoordinateMapper) -> some View {
        let clusters = buildRefClusters(mapper: mapper)
        return ZStack(alignment: .topLeading) {
            if settings.referenceBarLeft || settings.referenceBarRight {
                ForEach(clusters) { cluster in
                    let barColor: Color = cluster.primaryKind == "chat" ? theme.accent : Color.green
                    Button {
                        activeRefPopoverClusterId = cluster.id
                    } label: {
                        ZStack(alignment: .top) {
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(barColor.opacity(0.8))
                                .frame(width: 5, height: cluster.barHeight)
                            if cluster.items.count > 1 {
                                Text("\(cluster.items.count)")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 3)
                                    .background(barColor, in: Capsule())
                                    .offset(y: -8)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: Binding(
                        get: { activeRefPopoverClusterId == cluster.id },
                        set: { if !$0 && activeRefPopoverClusterId == cluster.id { activeRefPopoverClusterId = nil } }
                    )) {
                        ReferenceClusterPopoverView(
                            items: cluster.items,
                            theme: theme,
                            onSelect: { ref in
                                activeRefPopoverClusterId = nil
                                onSelectReference(ref)
                            }
                        )
                    }
                    .offset(
                        x: cluster.isLeft ? 2 : max(0, mapper.displayWidth - 15),
                        y: cluster.barTop
                    )
                }
            }
        }
    }

    // MARK: - Async Rendering

    private func loadRenderedPage() async {
        let pdfEngine = engine
        let idx = pageIndex
        let scale = renderScale
        let inv = settings.pdfInverted
        let tint = settings.pdfPaperTint
        let bright = settings.pdfBrightness

        let img: UIImage? = await withCheckedContinuation { continuation in
            PdfRenderQueue.serial.async {
                let result = pdfEngine.renderPage(
                    at: idx,
                    scale: scale,
                    inverted: inv,
                    paperTint: tint,
                    brightness: bright
                )
                continuation.resume(returning: result)
            }
        }
        guard !Task.isCancelled else { return }
        renderedImage = img
    }
}

// MARK: - Fold Subviews

private struct FoldCollapsedStrip: View {
    let fold: FoldMark
    let theme: MudTheme
    let onExpand: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onExpand) {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.expand.vertical")
                        .font(.caption.weight(.semibold))
                    Text(foldSummaryText)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer()
                    Text("点击展开")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryText)
                }
                .foregroundStyle(theme.accent)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("删除折叠")
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.accent.opacity(0.10))
        .overlay(
            Rectangle()
                .stroke(theme.accent.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }

    private var foldSummaryText: String {
        if fold.startPage == fold.endPage {
            return "已折叠区域（第 \(fold.startPage + 1) 页）"
        }
        return "已折叠区域（第 \(fold.startPage + 1)–\(fold.endPage + 1) 页）"
    }
}

private struct FoldBlankGapCard: View {
    let fold: FoldMark
    let typesetAnnots: [TypesetAnnot]
    let selectedTypesetAnnotId: String?
    let theme: MudTheme
    let showGuideBorder: Bool
    let onEdit: () -> Void
    let onSelectTypesetAnnot: (TypesetAnnot) -> Void
    let onQuickAnnotateText: (String) -> Void
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            let trimmed = fold.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                HStack {
                    Spacer()
                    Text("空白插空区域（点击编辑）")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { onEdit() }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(trimmed)
                            .font(.system(size: min(max(CGFloat(fold.fontSize ?? 12.5), 10), 18)))
                            .foregroundStyle(theme.primaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onTapGesture { onEdit() }

                        if !typesetAnnots.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(typesetAnnots) { ta in
                                        let col = Color(
                                            red: ta.colorRgb.count > 0 ? ta.colorRgb[0] : 1.0,
                                            green: ta.colorRgb.count > 1 ? ta.colorRgb[1] : 0.92,
                                            blue: ta.colorRgb.count > 2 ? ta.colorRgb[2] : 0.35
                                        )
                                        let isSel = ta.id == selectedTypesetAnnotId
                                        Button {
                                            onSelectTypesetAnnot(ta)
                                        } label: {
                                            HStack(spacing: 4) {
                                                Circle().fill(col).frame(width: 7, height: 7)
                                                Text(ta.text.prefix(24))
                                                    .font(.caption2)
                                                    .underline(ta.type == "Underline", color: col)
                                                    .lineLimit(1)
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(
                                                ta.type == "Highlight" ? col.opacity(0.28) : theme.surfaceBackground,
                                                in: Capsule()
                                            )
                                            .overlay(
                                                Capsule().stroke(isSel ? theme.accent : col.opacity(0.6), lineWidth: isSel ? 1.5 : 0.8)
                                            )
                                            .foregroundStyle(theme.primaryText)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .padding(.trailing, 54)
                }
            }

            HStack(spacing: 2) {
                if !trimmed.isEmpty {
                    Button {
                        let snippet = String(trimmed.prefix(48))
                        onQuickAnnotateText(snippet)
                    } label: {
                        Image(systemName: "highlighter")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText.opacity(0.8))
                            .padding(5)
                    }
                    .buttonStyle(.plain)
                    .help("批注此译文")
                }

                Button(action: onEdit) {
                    Image(systemName: "pencil.circle.fill")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText.opacity(0.8))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("编辑译文/插空")

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText.opacity(0.7))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .help("移除此译文/插空")
            }
            .padding(2)
        }
        .background(theme.elevatedBackground.opacity(0.95))
        .overlay(
            Rectangle()
                .stroke(
                    showGuideBorder ? theme.accent.opacity(0.45) : theme.borderColor,
                    style: showGuideBorder ? StrokeStyle(lineWidth: 1, dash: [4, 3]) : StrokeStyle(lineWidth: 0.75)
                )
        )
    }
}

// MARK: - Reference Summary Popover & Stamp Item & Visual Crop Overlay

private struct ReferenceClusterPopoverView: View {
    let items: [PageReferenceItem]
    let theme: MudTheme
    let onSelect: (PageReferenceItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("页面引用（\(items.count)）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                Spacer()
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(items) { item in
                        Button {
                            onSelect(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(item.kind == "note" ? "笔记" : "对话")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            (item.kind == "note" ? Color.green : theme.accent).opacity(0.16),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(item.kind == "note" ? Color.green : theme.accent)
                                    Text(item.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(theme.primaryText)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2)
                                        .foregroundStyle(theme.secondaryText)
                                }
                                if !item.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(item.snippet)
                                        .font(.caption2)
                                        .foregroundStyle(theme.secondaryText)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .padding(12)
        .frame(width: 280)
    }
}

private struct StampOverlayItemView: View {
    let annot: StoredAnnot
    let pdfRect: RectPt
    let viewFrame: CGRect
    let mapper: PageCoordinateMapper
    let image: UIImage?
    let imageInverted: Bool
    let isSelected: Bool
    let theme: MudTheme
    let onSelect: () -> Void
    let onCommitRect: (RectPt) -> Void

    @State private var moveDelta: CGSize = .zero
    @State private var scaleFactor: CGFloat = 1.0

    var body: some View {
        let curW = max(24, viewFrame.width * scaleFactor)
        let curH = max(24, viewFrame.height * scaleFactor)
        let curX = viewFrame.minX + moveDelta.width
        let curY = viewFrame.minY + moveDelta.height

        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    let imgView = Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                    if imageInverted {
                        imgView.colorInvert()
                    } else {
                        imgView
                    }
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(theme.elevatedBackground)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(theme.secondaryText)
                        }
                }
            }
            .frame(width: curW, height: curH)
            .clipped()
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(isSelected ? theme.accent : Color.clear, lineWidth: 2)
            )
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { val in
                        moveDelta = val.translation
                    }
                    .onEnded { val in
                        let dxPt = Double(val.translation.width / mapper.scale)
                        let dyPt = Double(val.translation.height / mapper.scale)
                        let next = RectPt(
                            x: max(0, pdfRect.x + dxPt),
                            y: max(0, pdfRect.y + dyPt),
                            w: pdfRect.w,
                            h: pdfRect.h
                        )
                        moveDelta = .zero
                        onCommitRect(next)
                    }
            )

            if isSelected {
                Circle()
                    .fill(theme.accent)
                    .frame(width: 16, height: 16)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .offset(x: 6, y: 6)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { val in
                                let raw = (viewFrame.width + val.translation.width) / max(20, viewFrame.width)
                                scaleFactor = min(max(raw, 0.3), 4.0)
                            }
                            .onEnded { _ in
                                let factor = Double(scaleFactor)
                                let next = RectPt(
                                    x: pdfRect.x,
                                    y: pdfRect.y,
                                    w: max(20, pdfRect.w * factor),
                                    h: max(20, pdfRect.h * factor)
                                )
                                scaleFactor = 1.0
                                onCommitRect(next)
                            }
                    )
            }
        }
        .offset(x: curX, y: curY)
    }
}

private struct VisualCropOverlayLayer: View {
    let pageSize: PageSizePt
    let displaySize: CGSize
    let scale: CGFloat
    let draftCrop: CropInsets
    let onUpdate: (CropInsets) -> Void

    var body: some View {
        let leftPx = min(max(0, CGFloat(draftCrop.left) * scale), displaySize.width * 0.45)
        let rightPx = min(max(0, CGFloat(draftCrop.right) * scale), displaySize.width * 0.45)
        let topPx = min(max(0, CGFloat(draftCrop.top) * scale), displaySize.height * 0.45)
        let bottomPx = min(max(0, CGFloat(draftCrop.bottom) * scale), displaySize.height * 0.45)

        ZStack(alignment: .topLeading) {
            // 外部半透明遮罩
            Color.black.opacity(0.32)
                .frame(width: leftPx, height: displaySize.height)
            Color.black.opacity(0.32)
                .frame(width: rightPx, height: displaySize.height)
                .offset(x: displaySize.width - rightPx)
            Color.black.opacity(0.32)
                .frame(width: max(0, displaySize.width - leftPx - rightPx), height: topPx)
                .offset(x: leftPx)
            Color.black.opacity(0.32)
                .frame(width: max(0, displaySize.width - leftPx - rightPx), height: bottomPx)
                .offset(x: leftPx, y: displaySize.height - bottomPx)

            // 左裁切线
            cropEdgeHandle(
                label: "左 \(Int(draftCrop.left))pt",
                isVertical: true,
                length: displaySize.height
            )
            .offset(x: max(0, leftPx - 14), y: 0)
            .gesture(DragGesture().onChanged { val in
                let pt = Double(val.location.x / max(scale, 0.1))
                var next = draftCrop
                next.left = min(max(0, pt), pageSize.width * 0.45)
                onUpdate(next)
            })

            // 右裁切线
            cropEdgeHandle(
                label: "右 \(Int(draftCrop.right))pt",
                isVertical: true,
                length: displaySize.height
            )
            .offset(x: max(0, displaySize.width - rightPx - 14), y: 0)
            .gesture(DragGesture().onChanged { val in
                let pt = Double((displaySize.width - val.location.x) / max(scale, 0.1))
                var next = draftCrop
                next.right = min(max(0, pt), pageSize.width * 0.45)
                onUpdate(next)
            })

            // 上裁切线
            cropEdgeHandle(
                label: "上 \(Int(draftCrop.top))pt",
                isVertical: false,
                length: displaySize.width
            )
            .offset(x: 0, y: max(0, topPx - 14))
            .gesture(DragGesture().onChanged { val in
                let pt = Double(val.location.y / max(scale, 0.1))
                var next = draftCrop
                next.top = min(max(0, pt), pageSize.height * 0.45)
                onUpdate(next)
            })

            // 下裁切线
            cropEdgeHandle(
                label: "下 \(Int(draftCrop.bottom))pt",
                isVertical: false,
                length: displaySize.width
            )
            .offset(x: 0, y: max(0, displaySize.height - bottomPx - 14))
            .gesture(DragGesture().onChanged { val in
                let pt = Double((displaySize.height - val.location.y) / max(scale, 0.1))
                var next = draftCrop
                next.bottom = min(max(0, pt), pageSize.height * 0.45)
                onUpdate(next)
            })
        }
        .frame(width: displaySize.width, height: displaySize.height, alignment: .topLeading)
    }

    private func cropEdgeHandle(label: String, isVertical: Bool, length: CGFloat) -> some View {
        ZStack {
            if isVertical {
                Rectangle()
                    .fill(Color.blue)
                    .frame(width: 2.5, height: length)
                Text(label)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.blue, in: Capsule())
                    .foregroundStyle(.white)
            } else {
                Rectangle()
                    .fill(Color.blue)
                    .frame(width: length, height: 2.5)
                Text(label)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.blue, in: Capsule())
                    .foregroundStyle(.white)
            }
        }
        .frame(width: isVertical ? 28 : length, height: isVertical ? length : 28)
        .contentShape(Rectangle())
    }
}

// MARK: - UIKit Gesture & Pencil Pressure Layer

private struct PageInteractionOverlay: UIViewRepresentable {
    let mapper: PageCoordinateMapper
    let toolMode: ReaderToolMode
    let isPanMode: Bool
    let stylusOnlyInk: Bool
    let inkWidthPt: Double
    let eraserRadiusPt: Double
    let activeColor: AnnotColorPreset

    let onTapPoint: (Point2D, Bool) -> Void
    let onDragRect: (RectPt) -> Void
    let onInkStroke: ([InkPointPt]) -> Void
    let onInkLasso: (([Point2D]) -> Void)?
    let onEraseBegin: () -> Void
    let onErasePoint: (Point2D) -> Void
    let onEraseEnd: () -> Void

    func makeUIView(context: Context) -> PageInteractionUIView {
        let view = PageInteractionUIView()
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ uiView: PageInteractionUIView, context: Context) {
        uiView.mapper = mapper
        uiView.toolMode = toolMode
        uiView.isPanMode = isPanMode
        uiView.stylusOnlyInk = stylusOnlyInk
        uiView.inkWidthPt = inkWidthPt
        uiView.eraserRadiusPt = eraserRadiusPt
        uiView.activeColor = activeColor
        uiView.onTapPoint = onTapPoint
        uiView.onDragRect = onDragRect
        uiView.onInkStroke = onInkStroke
        uiView.onInkLasso = onInkLasso
        uiView.onEraseBegin = onEraseBegin
        uiView.onErasePoint = onErasePoint
        uiView.onEraseEnd = onEraseEnd
        uiView.syncRecognizerConfig()
    }
}

private final class PageInteractionUIView: UIView, UIGestureRecognizerDelegate {
    var mapper: PageCoordinateMapper?
    var toolMode: ReaderToolMode = .browse
    var isPanMode: Bool = false
    var stylusOnlyInk: Bool = true
    var inkWidthPt: Double = 2.0
    var eraserRadiusPt: Double = 11.0
    var activeColor: AnnotColorPreset = AnnotColorPreset(id: 1, name: "黄", rgb: [1, 0.92, 0.35], opacity: 0.63)

    var onTapPoint: ((Point2D, Bool) -> Void)?
    var onDragRect: ((RectPt) -> Void)?
    var onInkStroke: (([InkPointPt]) -> Void)?
    var onInkLasso: (([Point2D]) -> Void)?
    var onEraseBegin: (() -> Void)?
    var onErasePoint: ((Point2D) -> Void)?
    var onEraseEnd: (() -> Void)?

    private let liveInkLayer = CAShapeLayer()
    private let liveRectLayer = CAShapeLayer()
    private let liveLassoLayer = CAShapeLayer()
    private let eraserCursorLayer = CAShapeLayer()

    private lazy var strokeRecognizer = StylusDragGestureRecognizer(target: self, action: #selector(handleStrokeGesture(_:)))
    private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
    private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
    private lazy var longPressSelectRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressSelect(_:)))

    private var currentInkPoints: [InkPointPt] = []
    private var currentLassoPoints: [Point2D] = []
    private var dragOriginView: CGPoint?
    private var dragCurrentView: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true

        liveInkLayer.lineJoin = .round
        liveInkLayer.lineCap = .round
        layer.addSublayer(liveInkLayer)

        liveRectLayer.lineWidth = 1.5
        layer.addSublayer(liveRectLayer)

        liveLassoLayer.fillColor = UIColor.systemRed.withAlphaComponent(0.12).cgColor
        liveLassoLayer.strokeColor = UIColor.systemRed.withAlphaComponent(0.85).cgColor
        liveLassoLayer.lineWidth = 1.6
        liveLassoLayer.lineDashPattern = [5, 4]
        layer.addSublayer(liveLassoLayer)

        eraserCursorLayer.fillColor = UIColor.systemRed.withAlphaComponent(0.18).cgColor
        eraserCursorLayer.strokeColor = UIColor.systemRed.withAlphaComponent(0.75).cgColor
        eraserCursorLayer.lineWidth = 1.2
        layer.addSublayer(eraserCursorLayer)

        strokeRecognizer.delegate = self
        strokeRecognizer.cancelsTouchesInView = true
        addGestureRecognizer(strokeRecognizer)

        tapRecognizer.delegate = self
        tapRecognizer.cancelsTouchesInView = false
        addGestureRecognizer(tapRecognizer)
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        doubleTap.cancelsTouchesInView = false
        addGestureRecognizer(doubleTap)
        tapRecognizer.require(toFail: doubleTap)

        longPressSelectRecognizer.minimumPressDuration = 0.28
        longPressSelectRecognizer.allowableMovement = 14
        longPressSelectRecognizer.delegate = self
        longPressSelectRecognizer.cancelsTouchesInView = true
        addGestureRecognizer(longPressSelectRecognizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func syncRecognizerConfig() {
        strokeRecognizer.toolMode = toolMode
        strokeRecognizer.stylusOnlyInk = stylusOnlyInk
        doubleTap.isEnabled = toolMode == .browse && !isPanMode
        longPressSelectRecognizer.isEnabled = (toolMode == .browse && !isPanMode)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        if isPanMode { return false }
        if let mapper, mapper.isInsideFoldGap(viewY: point.y) {
            return false
        }
        return true
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if isPanMode { return false }
        if let mapper, mapper.isInsideFoldGap(viewY: touch.location(in: self).y) {
            return false
        }
        let isPencil = (touch.type == .pencil)

        if gestureRecognizer === strokeRecognizer {
            switch toolMode {
            case .ink, .eraser, .inkLasso:
                // 开启仅 Apple Pencil 时，手指触摸完全放行给 ScrollView 滚动/缩放防误触
                return stylusOnlyInk ? isPencil : true
            case .highlight, .underline, .square, .cropBox:
                return true
            case .browse:
                // 浏览模式下，Apple Pencil 可直接拖选文字，手指滑动留给 ScrollView
                return isPencil
            }
        }

        if gestureRecognizer === longPressSelectRecognizer {
            return toolMode == .browse && !isPencil
        }

        if gestureRecognizer === tapRecognizer {
            if (toolMode == .ink || toolMode == .eraser || toolMode == .inkLasso) && (isPencil || !stylusOnlyInk) {
                return false
            }
            return true
        }

        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === tapRecognizer {
            return true
        }
        return false
    }

    // MARK: - Gesture Handlers

    @objc private func handleTapGesture(_ gr: UITapGestureRecognizer) {
        guard gr.state == .ended, let mapper else { return }
        let pt = gr.location(in: self)
        guard !mapper.isInsideFoldGap(viewY: pt.y) else { return }
        onTapPoint?(mapper.viewPointToPdf(pt), gr === doubleTap)
    }

    @objc private func handleLongPressSelect(_ gr: UILongPressGestureRecognizer) {
        guard let mapper else { return }
        let loc = gr.location(in: self)
        switch gr.state {
        case .began:
            dragOriginView = loc
            dragCurrentView = loc
            updateLiveSelectionRect(from: loc, to: loc)
        case .changed:
            dragCurrentView = loc
            if let origin = dragOriginView {
                updateLiveSelectionRect(from: origin, to: loc)
            }
        case .ended:
            if let origin = dragOriginView {
                let rect = makeNormalizedRect(origin, loc)
                clearLiveLayers()
                if rect.width >= 6 || rect.height >= 6 {
                    onDragRect?(mapper.viewRectToPdf(rect))
                }
            }
            dragOriginView = nil
            dragCurrentView = nil
        default:
            clearLiveLayers()
            dragOriginView = nil
            dragCurrentView = nil
        }
    }

    @objc private func handleStrokeGesture(_ gr: StylusDragGestureRecognizer) {
        guard let mapper else { return }
        switch toolMode {
        case .ink:
            handleInkGesture(gr, mapper: mapper)
        case .eraser:
            handleEraserGesture(gr, mapper: mapper)
        case .inkLasso:
            handleLassoGesture(gr, mapper: mapper)
        case .browse, .highlight, .underline, .square, .cropBox:
            handleRectDragGesture(gr, mapper: mapper)
        }
    }

    private func handleLassoGesture(_ gr: StylusDragGestureRecognizer, mapper: PageCoordinateMapper) {
        switch gr.state {
        case .began:
            currentLassoPoints = []
            for (pt, _) in gr.consumeBufferedSamples() {
                currentLassoPoints.append(mapper.viewPointToPdf(pt))
            }
            renderLiveLasso(mapper: mapper)
        case .changed:
            for (pt, _) in gr.consumeBufferedSamples() {
                let pdf = mapper.viewPointToPdf(pt)
                if let last = currentLassoPoints.last, hypot(last.x - pdf.x, last.y - pdf.y) < 1.5 { continue }
                currentLassoPoints.append(pdf)
            }
            renderLiveLasso(mapper: mapper)
        case .ended:
            for (pt, _) in gr.consumeBufferedSamples() {
                currentLassoPoints.append(mapper.viewPointToPdf(pt))
            }
            let finished = currentLassoPoints
            currentLassoPoints = []
            clearLiveLayers()
            if finished.count >= 3 {
                onInkLasso?(finished)
            }
        default:
            currentLassoPoints = []
            clearLiveLayers()
        }
    }

    private func renderLiveLasso(mapper: PageCoordinateMapper) {
        guard currentLassoPoints.count >= 2 else {
            liveLassoLayer.path = nil
            return
        }
        let bezier = UIBezierPath()
        var started = false
        for p in currentLassoPoints {
            guard let vp = mapper.pdfPointToView(p) else { continue }
            if !started {
                bezier.move(to: vp)
                started = true
            } else {
                bezier.addLine(to: vp)
            }
        }
        if started {
            bezier.close()
            liveLassoLayer.path = bezier.cgPath
        }
    }

    private func handleInkGesture(_ gr: StylusDragGestureRecognizer, mapper: PageCoordinateMapper) {
        switch gr.state {
        case .began:
            currentInkPoints = []
            appendInkSamples(gr.consumeBufferedSamples(), mapper: mapper)
            renderLiveInk(mapper: mapper)
        case .changed:
            appendInkSamples(gr.consumeBufferedSamples(), mapper: mapper)
            renderLiveInk(mapper: mapper)
        case .ended:
            appendInkSamples(gr.consumeBufferedSamples(), mapper: mapper)
            let finished = currentInkPoints
            currentInkPoints = []
            clearLiveLayers()
            if !finished.isEmpty {
                onInkStroke?(finished)
            }
        default:
            currentInkPoints = []
            clearLiveLayers()
        }
    }

    private func appendInkSamples(_ samples: [(CGPoint, Double)], mapper: PageCoordinateMapper) {
        for (pt, pressure) in samples {
            let pdf = mapper.viewPointToPdf(pt)
            if let last = currentInkPoints.last, hypot(last.x - pdf.x, last.y - pdf.y) < 0.35 {
                continue
            }
            currentInkPoints.append(InkPointPt(x: pdf.x, y: pdf.y, pressure: pressure))
        }
    }

    private func renderLiveInk(mapper: PageCoordinateMapper) {
        let outline = InkGeometry.generateOutline(points: currentInkPoints, size: inkWidthPt)
        guard !outline.isEmpty else {
            liveInkLayer.path = nil
            return
        }
        let bezier = UIBezierPath()
        var started = false
        for pt in outline {
            guard let vp = mapper.pdfPointToView(pt) else { continue }
            if !started {
                bezier.move(to: vp)
                started = true
            } else {
                bezier.addLine(to: vp)
            }
        }
        if started {
            bezier.close()
            liveInkLayer.fillColor = activeColor.uiColor(alphaScale: 1.0).withAlphaComponent(0.9).cgColor
            liveInkLayer.path = bezier.cgPath
        }
    }

    private func handleEraserGesture(_ gr: StylusDragGestureRecognizer, mapper: PageCoordinateMapper) {
        if gr.state == .began { onEraseBegin?() }
        if gr.state == .began || gr.state == .changed || gr.state == .ended {
            let samples = gr.consumeBufferedSamples()
            for (pt, _) in samples {
                if let pdf = mapper.eraserPointToPdf(pt) {
                    onErasePoint?(pdf)
                }
            }
            if gr.state != .ended, let (loc, _) = samples.last {
                if mapper.eraserPointToPdf(loc) != nil {
                    updateEraserCursor(at: loc, mapper: mapper)
                } else {
                    eraserCursorLayer.path = nil
                }
            }
        }
        if gr.state == .ended || gr.state == .cancelled || gr.state == .failed {
            clearLiveLayers()
            onEraseEnd?()
        }
    }

    private func updateEraserCursor(at point: CGPoint, mapper: PageCoordinateMapper) {
        let radius = max(6, CGFloat(eraserRadiusPt) * mapper.scale)
        let circle = UIBezierPath(
            ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        )
        eraserCursorLayer.path = circle.cgPath
    }

    private func handleRectDragGesture(_ gr: StylusDragGestureRecognizer, mapper: PageCoordinateMapper) {
        let loc = gr.location(in: self)
        switch gr.state {
        case .began:
            dragOriginView = gr.initialPoint ?? loc
            dragCurrentView = loc
            if let origin = dragOriginView {
                updateLiveSelectionRect(from: origin, to: loc)
            }
        case .changed:
            dragCurrentView = loc
            if let origin = dragOriginView {
                updateLiveSelectionRect(from: origin, to: loc)
            }
        case .ended:
            if let origin = dragOriginView {
                let rect = makeNormalizedRect(origin, loc)
                clearLiveLayers()
                if rect.width >= 6 || rect.height >= 6 {
                    onDragRect?(mapper.viewRectToPdf(rect))
                }
            }
            dragOriginView = nil
            dragCurrentView = nil
        default:
            clearLiveLayers()
            dragOriginView = nil
            dragCurrentView = nil
        }
    }

    private func updateLiveSelectionRect(from a: CGPoint, to b: CGPoint) {
        let rect = makeNormalizedRect(a, b)
        let strokeColor: UIColor
        let fillColor: UIColor
        if toolMode == .cropBox {
            strokeColor = UIColor.systemBlue
            fillColor = UIColor.systemBlue.withAlphaComponent(0.14)
            liveRectLayer.lineDashPattern = [5, 3]
        } else if toolMode == .browse {
            strokeColor = UIColor.systemBlue.withAlphaComponent(0.7)
            fillColor = UIColor.systemBlue.withAlphaComponent(0.18)
            liveRectLayer.lineDashPattern = nil
        } else {
            strokeColor = activeColor.uiColor(alphaScale: 1.0).withAlphaComponent(0.9)
            fillColor = activeColor.uiColor(alphaScale: 1.0).withAlphaComponent(0.28)
            liveRectLayer.lineDashPattern = nil
        }
        liveRectLayer.strokeColor = strokeColor.cgColor
        liveRectLayer.fillColor = fillColor.cgColor
        liveRectLayer.path = UIBezierPath(rect: rect).cgPath
    }

    private func clearLiveLayers() {
        liveInkLayer.path = nil
        liveRectLayer.path = nil
        liveLassoLayer.path = nil
        eraserCursorLayer.path = nil
    }

    private func makeNormalizedRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }
}

private final class StylusDragGestureRecognizer: UIGestureRecognizer {
    var toolMode: ReaderToolMode = .browse
    var stylusOnlyInk: Bool = true
    private(set) var initialPoint: CGPoint?

    private var trackedTouch: UITouch?
    private var bufferedSamples: [(CGPoint, Double)] = []

    func consumeBufferedSamples() -> [(CGPoint, Double)] {
        let out = bufferedSamples
        bufferedSamples.removeAll(keepingCapacity: true)
        return out
    }

    override func reset() {
        super.reset()
        trackedTouch = nil
        initialPoint = nil
        bufferedSamples.removeAll(keepingCapacity: false)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if trackedTouch != nil {
            // 若当前非 Apple Pencil 书写且有第二根手指落下，取消单指手势以放行 ScrollView 双指缩放
            let isPencilTracking = trackedTouch?.type == .pencil
            let hasFingerTouch = touches.contains(where: { $0.type != .pencil })
            if !isPencilTracking && hasFingerTouch {
                state = .cancelled
            }
            return
        }
        guard let touch = touches.first else { return }
        if (toolMode == .ink || toolMode == .eraser || toolMode == .inkLasso) && stylusOnlyInk && touch.type != .pencil {
            state = .failed
            return
        }
        trackedTouch = touch
        let loc = touch.location(in: view)
        initialPoint = loc
        recordTouches([touch])

        if toolMode == .ink || toolMode == .eraser || toolMode == .inkLasso {
            state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        let coalesced = event.coalescedTouches(for: tracked) ?? [tracked]
        recordTouches(coalesced)

        if state == .possible {
            if let start = initialPoint {
                let cur = tracked.location(in: view)
                if hypot(cur.x - start.x, cur.y - start.y) >= 4.0 {
                    state = .began
                }
            }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        recordTouches([tracked])
        if state == .began || state == .changed {
            state = .ended
        } else {
            state = .failed
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let tracked = trackedTouch, touches.contains(tracked) else { return }
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    private func recordTouches(_ list: [UITouch]) {
        guard let targetView = view else { return }
        for t in list {
            let pt = t.location(in: targetView)
            let pressure: Double
            if t.type == .pencil && t.maximumPossibleForce > 0 {
                pressure = min(max(Double(t.force / t.maximumPossibleForce), 0.05), 1.0)
            } else {
                pressure = 0.5
            }
            bufferedSamples.append((pt, pressure))
        }
    }
}
