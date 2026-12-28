import Foundation
import Vision

extension LayoutBlock {
    static func hit(_ blocks: [LayoutBlock], at point: Point2D) -> LayoutBlock? {
        blocks.filter {
            let r = $0.bbox
            return point.x >= r.x && point.x <= r.right && point.y >= r.y && point.y <= r.bottom
        }.min { $0.bbox.w * $0.bbox.h < $1.bbox.w * $1.bbox.h }
    }

    func selection(page: Int) -> TextSelectionResult {
        let quads = (lineBboxes.isEmpty ? [bbox] : lineBboxes).map {
            QuadPt.fromRect(x0: $0.x, y0: $0.y, x1: $0.right, y1: $0.bottom)
        }
        return TextSelectionResult(pageIndex: page, text: text, quads: quads, boundingRect: bbox, isLayoutBlock: true)
    }
}

enum PageLayout {
    struct Line {
        let text: String
        let rect: RectPt
    }

    static func recognize(image: CGImage, size: PageSizePt) async throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.automaticallyDetectsLanguage = true
        try Task.checkCancellation()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return Line(text: text, rect: RectPt(x: Double(box.minX) * size.width,
                y: (1 - Double(box.maxY)) * size.height,
                w: Double(box.width) * size.width, h: Double(box.height) * size.height))
        }
    }

    static func blocks(_ lines: [Line]) -> [LayoutBlock] {
        var groups: [[Line]] = []
        for line in lines.sorted(by: { $0.rect.y == $1.rect.y ? $0.rect.x < $1.rect.x : $0.rect.y < $1.rect.y }) {
            let r = line.rect
            guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, r.w > 0, r.h > 0 else { continue }
            // 分栏时相邻两行可能来自不同栏，按水平重叠和行距寻找同栏上一行。
            if let index = groups.indices.reversed().first(where: { index in
                guard let last = groups[index].last?.rect else { return false }
                let height = min(last.h, r.h)
                let gap = r.y - last.bottom
                return gap >= -height * 0.35 && gap <= height * 0.85
                    && max(last.h, r.h) <= height * 1.35
                    && min(last.right, r.right) - max(last.x, r.x) >= min(last.w, r.w) * 0.55
            }) {
                groups[index].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups.enumerated().map { index, group in
            let rects = group.map(\.rect)
            let box = rects.reduce(CGRect.null) { $0.union($1.cgRect) }
            return LayoutBlock(index: index, category: "text",
                bbox: RectPt(x: Double(box.minX), y: Double(box.minY), w: Double(box.width), h: Double(box.height)),
                text: group.map(\.text).joined(separator: "\n"), lineBboxes: rects)
        }
    }
}
