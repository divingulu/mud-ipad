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
    public let activeColor: AnnotColorPreset
    public let annotations: [StoredAnnot]
    public let annotColors: [AnnotColorPreset]
    public let selectedAnnotId: Int64?
    public let folds: [FoldMark]
    public let searchHighlights: [SearchHighlightQuad]
    public let textSelection: TextSelectionResult?
    public let layoutBlocks: [LayoutBlock]
    public let references: [PageReferenceItem]

    public let onTapPoint: (Point2D, Bool) -> Void
    public let onDragRect: (RectPt) -> Void
    public let onInkStroke: ([InkPointPt]) -> Void
    public let onEraseBegin: () -> Void
    public let onErasePoint: (Point2D) -> Void
    public let onEraseEnd: () -> Void
    public let onToggleFold: (Int) -> Void
    public let onDeleteFold: (Int) -> Void
    public let onSelectReference: (PageReferenceItem) -> Void

    @Environment(\.displayScale) private var displayScale
    @State private var renderedImage: UIImage?

    public init(
        engine: PdfEngine,
        pageIndex: Int,
        displayWidth: CGFloat,
        settings: AppSettings,
        theme: MudTheme,
        cropInsets: CropInsets,
        toolMode: ReaderToolMode,
        activeColor: AnnotColorPreset,
        annotations: [StoredAnnot],
        annotColors: [AnnotColorPreset],
        selectedAnnotId: Int64?,
        folds: [FoldMark],
        searchHighlights: [SearchHighlightQuad],
        textSelection: TextSelectionResult?,
        layoutBlocks: [LayoutBlock],
        references: [PageReferenceItem],
        onTapPoint: @escaping (Point2D, Bool) -> Void,
        onDragRect: @escaping (RectPt) -> Void,
        onInkStroke: @escaping ([InkPointPt]) -> Void,
        onEraseBegin: @escaping () -> Void,
        onErasePoint: @escaping (Point2D) -> Void,
        onEraseEnd: @escaping () -> Void,
        onToggleFold: @escaping (Int) -> Void,
        onDeleteFold: @escaping (Int) -> Void,
        onSelectReference: @escaping (PageReferenceItem) -> Void
    ) {
        self.engine = engine
        self.pageIndex = pageIndex
        self.displayWidth = displayWidth
        self.settings = settings
        self.theme = theme
        self.cropInsets = cropInsets
        self.toolMode = toolMode
        self.activeColor = activeColor
        self.annotations = annotations
        self.annotColors = annotColors
        self.selectedAnnotId = selectedAnnotId
        self.folds = folds
        self.searchHighlights = searchHighlights
        self.textSelection = textSelection
        self.layoutBlocks = layoutBlocks
        self.references = references
        self.onTapPoint = onTapPoint
        self.onDragRect = onDragRect
        self.onInkStroke = onInkStroke
        self.onEraseBegin = onEraseBegin
        self.onErasePoint = onErasePoint
        self.onEraseEnd = onEraseEnd
        self.onToggleFold = onToggleFold
        self.onDeleteFold = onDeleteFold
        self.onSelectReference = onSelectReference
    }

    private var pageSize: PageSizePt {
        engine.pageSize(at: pageIndex)
    }

    private var flowLayout: PageFlowLayout {
        FoldFlowLayout.buildPageFlow(
            pageIndex: pageIndex,
            pdfWidth: pageSize.width,
            pdfHeight: pageSize.height,
            folds: folds,
            crop: cropInsets,
            showTranslations: settings.translateVisible
        )
    }

    private var mapper: PageCoordinateMapper {
        PageCoordinateMapper(flowLayout: flowLayout, crop: cropInsets, displayWidth: displayWidth)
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

        ZStack(alignment: .topLeading) {
            pageSurfaceCanvas(mapper: currentMapper)

            PageInteractionOverlay(
                mapper: currentMapper,
                toolMode: toolMode,
                stylusOnlyInk: settings.stylusOnlyInk,
                inkWidthPt: settings.inkWidthPt,
                activeColor: activeColor,
                onTapPoint: onTapPoint,
                onDragRect: onDragRect,
                onInkStroke: onInkStroke,
                onEraseBegin: onEraseBegin,
                onErasePoint: onErasePoint,
                onEraseEnd: onEraseEnd
            )
            .frame(width: currentMapper.displayWidth, height: currentMapper.displayHeight)

            foldGapOverlayLayer(flow: currentFlow, mapper: currentMapper)

            referenceBarsLayer(mapper: currentMapper)
        }
        .frame(width: currentMapper.displayWidth, height: currentMapper.displayHeight, alignment: .topLeading)
        .background(settings.pdfPaperTint ? Color(red: 0.969, green: 0.953, blue: 0.910) : Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
        .task(id: renderTaskId) {
            await loadRenderedPage()
        }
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

    // MARK: - Fold Bars & Translation Cards

    private func foldGapOverlayLayer(flow: PageFlowLayout, mapper: PageCoordinateMapper) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(flow.segments.enumerated()), id: \.offset) { _, seg in
                if case .foldGap(let foldIndex, let fold, let flowTop, let flowHeight, _, _, _) = seg {
                    let y = CGFloat(flowTop) * mapper.scale
                    let h = max(22, CGFloat(flowHeight) * mapper.scale)
                    if fold.blank {
                        FoldBlankGapCard(
                            fold: fold,
                            theme: theme,
                            showGuideBorder: settings.translateFoldLinesVisible,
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

    // MARK: - Margin Reference Bars

    private func referenceBarsLayer(mapper: PageCoordinateMapper) -> some View {
        let filtered = references.filter { ref in
            if ref.kind == "chat" { return settings.chatRefsVisible }
            if ref.kind == "note" { return settings.notesRefsVisible }
            return true
        }
        return ZStack(alignment: .topLeading) {
            if settings.referenceBarLeft || settings.referenceBarRight {
                ForEach(filtered) { ref in
                    let yStart = ref.yPt ?? (mapper.flowLayout.visiblePdfTop + 8)
                    if let flowStart = mapper.flowLayout.pdfYToFlowY(yStart) {
                        let flowEnd: Double = {
                            if let endY = ref.endYPt, let fe = mapper.flowLayout.pdfYToFlowY(endY) {
                                return max(fe, flowStart + 18)
                            }
                            return flowStart + 24
                        }()
                        let barTop = CGFloat(flowStart) * mapper.scale
                        let barH = max(18, CGFloat(flowEnd - flowStart) * mapper.scale)
                        let barColor: Color = ref.kind == "chat" ? theme.accent : Color.green
                        let placeLeft = (ref.kind == "note" && settings.referenceBarLeft)
                            || (!settings.referenceBarRight && settings.referenceBarLeft)

                        Button {
                            onSelectReference(ref)
                        } label: {
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(barColor.opacity(0.75))
                                .frame(width: 5, height: barH)
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.plain)
                        .help("\(ref.label): \(ref.snippet.prefix(40))")
                        .offset(
                            x: placeLeft ? 2 : max(0, mapper.displayWidth - 15),
                            y: barTop
                        )
                    }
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
    let theme: MudTheme
    let showGuideBorder: Bool
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            let trimmed = fold.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                HStack {
                    Spacer()
                    Text("空白插空区域")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(trimmed)
                        .font(.system(size: min(max(CGFloat(fold.fontSize ?? 12.5), 10), 18)))
                        .foregroundStyle(theme.primaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText.opacity(0.7))
                    .padding(6)
            }
            .buttonStyle(.plain)
            .help("移除此译文/插空")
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

// MARK: - UIKit Gesture & Pencil Pressure Layer

private struct PageInteractionOverlay: UIViewRepresentable {
    let mapper: PageCoordinateMapper
    let toolMode: ReaderToolMode
    let stylusOnlyInk: Bool
    let inkWidthPt: Double
    let activeColor: AnnotColorPreset

    let onTapPoint: (Point2D, Bool) -> Void
    let onDragRect: (RectPt) -> Void
    let onInkStroke: ([InkPointPt]) -> Void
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
        uiView.stylusOnlyInk = stylusOnlyInk
        uiView.inkWidthPt = inkWidthPt
        uiView.activeColor = activeColor
        uiView.onTapPoint = onTapPoint
        uiView.onDragRect = onDragRect
        uiView.onInkStroke = onInkStroke
        uiView.onEraseBegin = onEraseBegin
        uiView.onErasePoint = onErasePoint
        uiView.onEraseEnd = onEraseEnd
        uiView.syncRecognizerConfig()
    }
}

private final class PageInteractionUIView: UIView, UIGestureRecognizerDelegate {
    var mapper: PageCoordinateMapper?
    var toolMode: ReaderToolMode = .browse
    var stylusOnlyInk: Bool = true
    var inkWidthPt: Double = 2.0
    var activeColor: AnnotColorPreset = AnnotColorPreset(id: 1, name: "黄", rgb: [1, 0.92, 0.35], opacity: 0.63)

    var onTapPoint: ((Point2D, Bool) -> Void)?
    var onDragRect: ((RectPt) -> Void)?
    var onInkStroke: (([InkPointPt]) -> Void)?
    var onEraseBegin: (() -> Void)?
    var onErasePoint: ((Point2D) -> Void)?
    var onEraseEnd: (() -> Void)?

    private let liveInkLayer = CAShapeLayer()
    private let liveRectLayer = CAShapeLayer()
    private let eraserCursorLayer = CAShapeLayer()

    private lazy var strokeRecognizer = StylusDragGestureRecognizer(target: self, action: #selector(handleStrokeGesture(_:)))
    private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
    private lazy var tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(handleTapGesture(_:)))
    private lazy var longPressSelectRecognizer = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressSelect(_:)))

    private var currentInkPoints: [InkPointPt] = []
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
        doubleTap.isEnabled = toolMode == .browse
        longPressSelectRecognizer.isEnabled = (toolMode == .browse)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        if let mapper, mapper.isInsideFoldGap(viewY: point.y) {
            return false
        }
        return true
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let mapper, mapper.isInsideFoldGap(viewY: touch.location(in: self).y) {
            return false
        }
        let isPencil = (touch.type == .pencil)

        if gestureRecognizer === strokeRecognizer {
            switch toolMode {
            case .ink, .eraser:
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
            if (toolMode == .ink || toolMode == .eraser) && (isPencil || !stylusOnlyInk) {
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
        case .browse, .highlight, .underline, .square, .cropBox:
            handleRectDragGesture(gr, mapper: mapper)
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
        let radius = max(10, CGFloat(11.0) * mapper.scale)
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
        if (toolMode == .ink || toolMode == .eraser) && stylusOnlyInk && touch.type != .pencil {
            state = .failed
            return
        }
        trackedTouch = touch
        let loc = touch.location(in: view)
        initialPoint = loc
        recordTouches([touch])

        if toolMode == .ink || toolMode == .eraser {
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
