import Foundation

public struct InkPointPt: Hashable {
    public var x: Double
    public var y: Double
    public var pressure: Double

    public init(x: Double, y: Double, pressure: Double = 0.5) {
        self.x = x
        self.y = y
        self.pressure = pressure
    }
}

public struct InkStrokeData: Identifiable, Hashable {
    public var id: String
    public var points: [InkPointPt]
    public var outline: [Point2D]
    public var size: Double

    public init(id: String, points: [InkPointPt], outline: [Point2D], size: Double) {
        self.id = id
        self.points = points
        self.outline = outline
        self.size = size
    }
}

/// 与桌面端和 Android 原生版完全互通的 mud-ink: 序列化、压感轮廓与橡皮擦碰撞检测。
public enum InkGeometry {
    public static let inkPrefix = "mud-ink:"

    public static func buildStroke(points: [InkPointPt], size: Double = 2.0) -> InkStrokeData {
        InkStrokeData(
            id: UUID().uuidString,
            points: points,
            outline: generateOutline(points: points, size: size),
            size: size
        )
    }

    public static func generateOutline(points: [InkPointPt], size: Double) -> [Point2D] {
        guard !points.isEmpty else { return [] }
        if points.count == 1 {
            let p = points[0]
            let r = (size * (0.4 + 0.6 * min(max(p.pressure, 0.1), 1.0))) * 0.5
            return (0..<8).map { i in
                let angle = Double.pi * 2.0 * Double(i) / 8.0
                return Point2D(x: p.x + cos(angle) * r, y: p.y + sin(angle) * r)
            }
        }

        var left: [Point2D] = []
        var right: [Point2D] = []
        left.reserveCapacity(points.count)
        right.reserveCapacity(points.count)

        for i in 0..<points.count {
            let cur = points[i]
            let prev = points[max(0, i - 1)]
            let next = points[min(points.count - 1, i + 1)]
            var dx = next.x - prev.x
            var dy = next.y - prev.y
            let len = hypot(dx, dy)
            if len < 1e-4 {
                dx = 1.0; dy = 0.0
            } else {
                dx /= len; dy /= len
            }
            let nx = -dy
            let ny = dx
            let pFactor = 0.35 + 0.65 * min(max(cur.pressure, 0.05), 1.0)
            let halfW = max(0.35, size * pFactor * 0.5)
            left.append(Point2D(x: cur.x + nx * halfW, y: cur.y + ny * halfW))
            right.append(Point2D(x: cur.x - nx * halfW, y: cur.y - ny * halfW))
        }
        return left + right.reversed()
    }

    public static func encodeContents(_ stroke: InkStrokeData) -> String {
        let obj: [String: Any] = [
            "id": stroke.id,
            "size": stroke.size,
            "points": stroke.points.map { [$0.x, $0.y, $0.pressure] },
            "outline": stroke.outline.map { [$0.x, $0.y] },
        ]
        return inkPrefix + MudJSON.encodeObject(obj)
    }

    public static func decodeContents(_ contents: String) -> InkStrokeData? {
        guard contents.hasPrefix(inkPrefix) else { return nil }
        let jsonStr = String(contents.dropFirst(inkPrefix.count))
        guard let obj = MudJSON.parseDict(jsonStr),
              let ptsRaw = obj["points"] as? [[NSNumber]],
              let outRaw = obj["outline"] as? [[NSNumber]] else {
            return nil
        }
        let points: [InkPointPt] = ptsRaw.compactMap { p in
            guard p.count >= 2 else { return nil }
            return InkPointPt(
                x: p[0].doubleValue,
                y: p[1].doubleValue,
                pressure: p.count >= 3 ? p[2].doubleValue : 0.5
            )
        }
        let outline: [Point2D] = outRaw.compactMap { p in
            guard p.count >= 2 else { return nil }
            return Point2D(x: p[0].doubleValue, y: p[1].doubleValue)
        }
        guard !points.isEmpty, !outline.isEmpty else { return nil }
        let id = (obj["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        let size = (obj["size"] as? NSNumber)?.doubleValue ?? 2.0
        return InkStrokeData(id: id, points: points, outline: outline, size: size)
    }

    public static func boundingQuad(_ stroke: InkStrokeData) -> QuadPt {
        let coords = stroke.outline.isEmpty ? stroke.points.map { Point2D(x: $0.x, y: $0.y) } : stroke.outline
        guard let first = coords.first else {
            return QuadPt.fromRect(x0: 0, y0: 0, x1: 1, y1: 1)
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in coords {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return QuadPt.fromRect(x0: minX, y0: minY, x1: max(maxX, minX + 1), y1: max(maxY, minY + 1))
    }

    public static func hitsPoint(_ stroke: InkStrokeData, x: Double, y: Double, radiusPt: Double = 10.0) -> Bool {
        let threshold = radiusPt + stroke.size * 0.5
        if stroke.points.count == 1 {
            let p = stroke.points[0]
            return hypot(p.x - x, p.y - y) <= threshold
        }
        for i in 1..<stroke.points.count {
            let a = stroke.points[i - 1]
            let b = stroke.points[i]
            if distancePointToSegment(px: x, py: y, ax: a.x, ay: a.y, bx: b.x, by: b.y) <= threshold {
                return true
            }
        }
        return false
    }

    private static func distancePointToSegment(
        px: Double, py: Double,
        ax: Double, ay: Double,
        bx: Double, by: Double
    ) -> Double {
        let dx = bx - ax
        let dy = by - ay
        let lenSq = dx * dx + dy * dy
        if lenSq < 1e-6 { return hypot(px - ax, py - ay) }
        let t = min(max(((px - ax) * dx + (py - ay) * dy) / lenSq, 0), 1)
        let projX = ax + t * dx
        let projY = ay + t * dy
        return hypot(px - projX, py - projY)
    }
}
