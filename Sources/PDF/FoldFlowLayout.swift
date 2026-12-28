import Foundation

public enum PageSegment: Hashable {
    case pdfSlice(pdfTop: Double, pdfBottom: Double, flowTop: Double)
    case foldGap(
        foldIndex: Int,
        fold: FoldMark,
        flowTop: Double,
        flowHeight: Double,
        isStartEdge: Bool,
        isEndEdge: Bool,
        isWholePageFold: Bool
    )

    public var flowTop: Double {
        switch self {
        case .pdfSlice(_, _, let top): return top
        case .foldGap(_, _, let top, _, _, _, _): return top
        }
    }

    public var flowHeight: Double {
        switch self {
        case .pdfSlice(let top, let bottom, _): return max(0, bottom - top)
        case .foldGap(_, _, _, let height, _, _, _): return height
        }
    }
}

public struct PageFlowLayout: Hashable {
    public var pageIndex: Int
    public var pdfWidth: Double
    public var pdfHeight: Double
    public var flowHeight: Double
    public var segments: [PageSegment]
    public var visiblePdfTop: Double
    public var visiblePdfBottom: Double

    public func pdfYToFlowY(_ pdfY: Double) -> Double? {
        for seg in segments {
            if case .pdfSlice(let top, let bottom, let flowTop) = seg {
                if pdfY >= top - 0.5 && pdfY <= bottom + 0.5 {
                    return flowTop + (pdfY - top)
                }
            }
        }
        return nil
    }

    public func flowYToPdfY(_ flowY: Double) -> Double {
        for seg in segments {
            let fTop = seg.flowTop
            let fBottom = fTop + seg.flowHeight
            if flowY >= fTop && flowY <= fBottom {
                switch seg {
                case .pdfSlice(let pdfTop, _, _):
                    return pdfTop + (flowY - fTop)
                case .foldGap(_, let fold, _, _, _, _, _):
                    return fold.endY
                }
            }
        }
        return visiblePdfBottom
    }
}

public enum FoldFlowLayout {
    public static let collapsedBarPt: Double = 22.0

    private struct PageFoldOp {
        let foldIndex: Int
        let fold: FoldMark
        let effStartY: Double
        let effEndY: Double
        let sortY: Double
        let isStartEdge: Bool
        let isEndEdge: Bool
        let isWholePageFold: Bool
    }

    public static func buildPageFlow(
        pageIndex: Int,
        pdfWidth: Double,
        pdfHeight: Double,
        folds: [FoldMark],
        crop: CropInsets = CropInsets(),
        showTranslations: Bool = true
    ) -> PageFlowLayout {
        let visTop = min(max(crop.top, 0), max(0, pdfHeight - 20))
        let visBottom = max(visTop + 20, pdfHeight - max(crop.bottom, 0))
        let visHeight = max(20, visBottom - visTop)

        var ops: [PageFoldOp] = []
        for (idx, fold) in folds.enumerated() {
            if fold.blank {
                if !showTranslations && !fold.text.isEmpty { continue }
                if fold.endPage == pageIndex {
                    let y = min(max(fold.endY, visTop), visBottom)
                    ops.append(PageFoldOp(
                        foldIndex: idx,
                        fold: fold,
                        effStartY: y,
                        effEndY: y,
                        sortY: y,
                        isStartEdge: false,
                        isEndEdge: true,
                        isWholePageFold: false
                    ))
                }
            } else if fold.collapsed {
                if pageIndex < fold.startPage || pageIndex > fold.endPage { continue }
                let sY = pageIndex == fold.startPage ? min(max(fold.startY, visTop), visBottom) : visTop
                let eY = pageIndex == fold.endPage ? min(max(fold.endY, sY), visBottom) : visBottom
                let whole = pageIndex > fold.startPage && pageIndex < fold.endPage
                ops.append(PageFoldOp(
                    foldIndex: idx,
                    fold: fold,
                    effStartY: sY,
                    effEndY: eY,
                    sortY: sY,
                    isStartEdge: pageIndex == fold.startPage,
                    isEndEdge: pageIndex == fold.endPage,
                    isWholePageFold: whole
                ))
            }
        }

        if ops.isEmpty {
            return PageFlowLayout(
                pageIndex: pageIndex,
                pdfWidth: pdfWidth,
                pdfHeight: pdfHeight,
                flowHeight: visHeight,
                segments: [.pdfSlice(pdfTop: visTop, pdfBottom: visBottom, flowTop: 0)],
                visiblePdfTop: visTop,
                visiblePdfBottom: visBottom
            )
        }

        ops.sort { a, b in
            if a.sortY != b.sortY { return a.sortY < b.sortY }
            if a.fold.blank != b.fold.blank { return !a.fold.blank && b.fold.blank }
            return a.effEndY < b.effEndY
        }

        var segments: [PageSegment] = []
        var pdfCursor = visTop
        var flowCursor = 0.0

        for op in ops {
            let fold = op.fold
            if fold.blank {
                let gapH = estimateGapHeight(fold: fold, pdfWidth: pdfWidth)
                if gapH <= 0 { continue }
                let insertY = min(max(op.effEndY, visTop), visBottom)
                if insertY > pdfCursor {
                    segments.append(.pdfSlice(pdfTop: pdfCursor, pdfBottom: insertY, flowTop: flowCursor))
                    flowCursor += (insertY - pdfCursor)
                    pdfCursor = insertY
                }
                segments.append(.foldGap(
                    foldIndex: op.foldIndex,
                    fold: fold,
                    flowTop: flowCursor,
                    flowHeight: gapH,
                    isStartEdge: false,
                    isEndEdge: true,
                    isWholePageFold: false
                ))
                flowCursor += gapH
            } else {
                let startY = min(max(op.effStartY, visTop), visBottom)
                let endY = min(max(op.effEndY, startY), visBottom)
                if startY > pdfCursor {
                    segments.append(.pdfSlice(pdfTop: pdfCursor, pdfBottom: startY, flowTop: flowCursor))
                    flowCursor += (startY - pdfCursor)
                }
                segments.append(.foldGap(
                    foldIndex: op.foldIndex,
                    fold: fold,
                    flowTop: flowCursor,
                    flowHeight: collapsedBarPt,
                    isStartEdge: op.isStartEdge,
                    isEndEdge: op.isEndEdge,
                    isWholePageFold: op.isWholePageFold
                ))
                flowCursor += collapsedBarPt
                pdfCursor = max(pdfCursor, endY)
            }
        }

        if pdfCursor < visBottom {
            segments.append(.pdfSlice(pdfTop: pdfCursor, pdfBottom: visBottom, flowTop: flowCursor))
            flowCursor += (visBottom - pdfCursor)
        }

        if segments.isEmpty {
            segments.append(.pdfSlice(pdfTop: visTop, pdfBottom: visBottom, flowTop: 0))
            flowCursor = visHeight
        }

        return PageFlowLayout(
            pageIndex: pageIndex,
            pdfWidth: pdfWidth,
            pdfHeight: pdfHeight,
            flowHeight: flowCursor,
            segments: segments,
            visiblePdfTop: visTop,
            visiblePdfBottom: visBottom
        )
    }

    public static func estimateGapHeight(fold: FoldMark, pdfWidth: Double) -> Double {
        if fold.gapHeight > 4 { return fold.gapHeight }
        if let tb = fold.typesetBox, tb.count == 4, tb[3] > 4 { return tb[3] + 8 }
        if !fold.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let width = max(120, fold.boxW ?? (pdfWidth * 0.8))
            let fontSize = min(max(fold.fontSize ?? 10.5, 8), 18)
            let charsPerLine = max(8, width / (fontSize * 0.95))
            let lines = fold.text.components(separatedBy: "\n").reduce(0) { acc, line in
                acc + max(1, Int(ceil(Double(line.count) / charsPerLine)))
            }
            return max(24, Double(lines) * fontSize * 1.45 + 12)
        }
        return 36
    }
}
