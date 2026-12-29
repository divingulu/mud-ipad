import SwiftUI
import UIKit

// MARK: - Public Enums & Pure Algorithms (Testable)

public enum ConceptLayoutMode: String, CaseIterable, Equatable, Hashable {
    case chapters
    case network
    case force
    case free

    public var label: String {
        switch self {
        case .chapters: return "章节"
        case .network: return "网络"
        case .force: return "力导向"
        case .free: return "自由"
        }
    }

    public var dbMode: String {
        switch self {
        case .chapters: return "chapters"
        case .network, .force: return "network"
        case .free: return "free"
        }
    }

    public var dbNetworkForce: Bool {
        self == .force
    }

    public static func from(dbMode: String, networkForce: Bool) -> ConceptLayoutMode {
        if dbMode == "chapters" { return .chapters }
        if dbMode == "free" { return .free }
        return networkForce ? .force : .network
    }
}

public enum ConceptSubgraphFilter: String, CaseIterable, Equatable, Hashable {
    case all = "全图"
    case neighbors = "相邻"
    case upstream = "上游"
    case downstream = "下游"
}

public struct ConceptChapterGroup: Identifiable, Hashable {
    public var id: String { title }
    public let title: String
    public let startPage: Int
    public let endPage: Int
    public let concepts: [String]
}

public enum ConceptGraphAlgorithms {
    /// 子图 4 档筛选（BFS 沿有向边遍历）。
    public static func subgraphNodes(
        focus: String?,
        filter: ConceptSubgraphFilter,
        relations: [ConceptRelation],
        allNames: [String]
    ) -> Set<String> {
        let allSet = Set(allNames)
        guard filter != .all, let focus, allSet.contains(focus) else {
            return allSet
        }

        switch filter {
        case .all:
            return allSet
        case .neighbors:
            var out: Set<String> = [focus]
            for rel in relations {
                if rel.source == focus && allSet.contains(rel.target) { out.insert(rel.target) }
                if rel.target == focus && allSet.contains(rel.source) { out.insert(rel.source) }
            }
            return out
        case .upstream:
            var revAdj: [String: [String]] = [:]
            for rel in relations where allSet.contains(rel.source) && allSet.contains(rel.target) {
                revAdj[rel.target, default: []].append(rel.source)
            }
            return bfsReachable(start: focus, adj: revAdj)
        case .downstream:
            var fwdAdj: [String: [String]] = [:]
            for rel in relations where allSet.contains(rel.source) && allSet.contains(rel.target) {
                fwdAdj[rel.source, default: []].append(rel.target)
            }
            return bfsReachable(start: focus, adj: fwdAdj)
        }
    }

    private static func bfsReachable(start: String, adj: [String: [String]]) -> Set<String> {
        var visited: Set<String> = [start]
        var queue: [String] = [start]
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            for next in adj[cur] ?? [] {
                if visited.insert(next).inserted {
                    queue.append(next)
                }
            }
        }
        return visited
    }

    /// BFS 最短有向路径。
    public static func shortestDirectedPath(
        from start: String,
        to goal: String,
        relations: [ConceptRelation]
    ) -> [String]? {
        guard !start.isEmpty, !goal.isEmpty else { return nil }
        if start == goal { return [start] }
        var adj: [String: [String]] = [:]
        for rel in relations {
            adj[rel.source, default: []].append(rel.target)
        }
        var visited: Set<String> = [start]
        var parent: [String: String] = [:]
        var queue: [String] = [start]
        var head = 0
        while head < queue.count {
            let cur = queue[head]
            head += 1
            for next in adj[cur] ?? [] {
                if !visited.insert(next).inserted { continue }
                parent[next] = cur
                if next == goal {
                    var path: [String] = [goal]
                    var node = goal
                    while let p = parent[node] {
                        path.append(p)
                        node = p
                    }
                    return path.reversed()
                }
                queue.append(next)
            }
        }
        return nil
    }

    /// 轻量 Fruchterman-Reingold 力导向物理迭代（斥力 + 边引力 + 中心引力，图钉节点不动）。
    public static func forceStep(
        names: [String],
        relations: [ConceptRelation],
        positions: [String: Point2D],
        pinned: [String: Point2D],
        iterations: Int = 1,
        idealLength: Double = 150.0,
        stepScale: Double = 1.0
    ) -> [String: Point2D] {
        guard names.count > 1 else { return positions }
        var pos = positions
        for (idx, name) in names.enumerated() {
            if let pin = pinned[name] {
                pos[name] = pin
            } else if pos[name] == nil {
                let angle = (2.0 * Double.pi * Double(idx)) / Double(names.count)
                let r = max(90.0, Double(names.count) * 18.0)
                pos[name] = Point2D(x: cos(angle) * r, y: sin(angle) * r * 0.78)
            }
        }

        let nameSet = Set(names)
        let activeEdges = relations.filter { nameSet.contains($0.source) && nameSet.contains($0.target) && $0.source != $0.target }
        let k = max(60.0, idealLength)
        let kSq = k * k
        let maxDisp = 28.0 * stepScale

        for _ in 0..<max(1, iterations) {
            var dxMap: [String: Double] = [:]
            var dyMap: [String: Double] = [:]
            for name in names {
                dxMap[name] = 0
                dyMap[name] = 0
            }

            // 1. 节点间斥力
            for i in 0..<names.count {
                let ni = names[i]
                guard let pi = pos[ni] else { continue }
                for j in (i + 1)..<names.count {
                    let nj = names[j]
                    guard let pj = pos[nj] else { continue }
                    var dx = pi.x - pj.x
                    var dy = pi.y - pj.y
                    var dist = hypot(dx, dy)
                    if dist < 0.5 {
                        dx = 0.5 * cos(Double(i + j + 1))
                        dy = 0.5 * sin(Double(i + j + 1))
                        dist = 0.5
                    }
                    let force = (kSq / dist) * 0.42
                    let fx = (dx / dist) * force
                    let fy = (dy / dist) * force
                    dxMap[ni, default: 0] += fx
                    dyMap[ni, default: 0] += fy
                    dxMap[nj, default: 0] -= fx
                    dyMap[nj, default: 0] -= fy
                }
            }

            // 2. 边引力
            for rel in activeEdges {
                guard let ps = pos[rel.source], let pt = pos[rel.target] else { continue }
                let dx = pt.x - ps.x
                let dy = pt.y - ps.y
                let dist = max(1.0, hypot(dx, dy))
                let force = ((dist * dist) / k) * 0.14
                let fx = (dx / dist) * force
                let fy = (dy / dist) * force
                dxMap[rel.source, default: 0] += fx
                dyMap[rel.source, default: 0] += fy
                dxMap[rel.target, default: 0] -= fx
                dyMap[rel.target, default: 0] -= fy
            }

            // 3. 轻中心引力防止孤立点飘远
            for name in names {
                if let pin = pinned[name] {
                    pos[name] = pin
                    continue
                }
                guard let p = pos[name] else { continue }
                let fx = (dxMap[name] ?? 0) - p.x * 0.035
                let fy = (dyMap[name] ?? 0) - p.y * 0.035
                let mag = hypot(fx, fy)
                if mag > 0.01 {
                    let clamped = min(mag, maxDisp)
                    pos[name] = Point2D(
                        x: p.x + (fx / mag) * clamped,
                        y: p.y + (fy / mag) * clamped
                    )
                }
            }
        }

        return pos
    }

    /// 章节分组：优先按文档顶层目录，无目录时回退按每 10 页分段。
    public static func buildChapterGroups(
        names: [String],
        definitions: [ConceptDefinition],
        outline: [OutlineNode],
        pageCount: Int
    ) -> [ConceptChapterGroup] {
        guard !names.isEmpty else { return [] }
        let minPageByConcept = Dictionary(grouping: definitions, by: \.name)
            .mapValues { defs in defs.map(\.page).min() ?? 0 }

        var buckets: [(title: String, start: Int, end: Int)] = []
        let topOutline = outline
            .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.page < $1.page }

        if !topOutline.isEmpty {
            for (idx, item) in topOutline.enumerated() {
                let start = max(0, item.page)
                let nextStart = idx + 1 < topOutline.count ? max(start, topOutline[idx + 1].page - 1) : max(start, pageCount - 1)
                buckets.append((item.title.trimmingCharacters(in: .whitespacesAndNewlines), start, nextStart))
            }
        }

        var grouped: [String: (start: Int, end: Int, items: [String])] = [:]
        var order: [String] = []

        for name in names {
            let page = minPageByConcept[name] ?? 0
            let chosenTitle: String
            let chosenStart: Int
            let chosenEnd: Int

            if let b = buckets.last(where: { page >= $0.start }) {
                chosenTitle = b.title
                chosenStart = b.start
                chosenEnd = b.end
            } else if let firstB = buckets.first {
                chosenTitle = "前置章节"
                chosenStart = 0
                chosenEnd = max(0, firstB.start - 1)
            } else {
                let seg = page / 10
                chosenStart = seg * 10
                chosenEnd = seg * 10 + 9
                chosenTitle = "第 \(chosenStart + 1)-\(chosenEnd + 1) 页"
            }

            if grouped[chosenTitle] == nil {
                grouped[chosenTitle] = (chosenStart, chosenEnd, [name])
                order.append(chosenTitle)
            } else {
                grouped[chosenTitle]?.items.append(name)
            }
        }

        return order.compactMap { title in
            guard let g = grouped[title] else { return nil }
            return ConceptChapterGroup(title: title, startPage: g.start, endPage: g.end, concepts: g.items)
        }.sorted { $0.startPage < $1.startPage }
    }

    /// 计算平行/双向边的法向弯曲偏移量，保证双向边或多重边视觉分离。
    public static func edgeCurveOffset(
        rel: ConceptRelation,
        in relations: [ConceptRelation],
        zoom: CGFloat
    ) -> CGFloat {
        let sameDir = relations.filter { $0.source == rel.source && $0.target == rel.target }
        let hasReverse = relations.contains { $0.source == rel.target && $0.target == rel.source }
        let sameIdx = sameDir.firstIndex(where: { $0.id == rel.id }) ?? 0
        if sameDir.count == 1 {
            return hasReverse ? 24 * zoom : 0
        }
        let centered = CGFloat(sameIdx) - CGFloat(sameDir.count - 1) / 2.0
        let baseShift: CGFloat = hasReverse ? 24 * zoom : 0
        return baseShift + centered * 24 * zoom
    }

    /// 点到二次贝塞尔曲线（或直线）最小距离（采样 16 段线段精确判定）。
    public static func distanceToEdge(
        point: CGPoint,
        p0: CGPoint,
        ctrl: CGPoint,
        p1: CGPoint,
        isCurved: Bool
    ) -> CGFloat {
        if !isCurved {
            return distancePointToSegment(point: point, a: p0, b: p1)
        }
        var best = CGFloat.greatestFiniteMagnitude
        var prev = p0
        let steps = 16
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let mt = 1 - t
            let cur = CGPoint(
                x: mt * mt * p0.x + 2 * mt * t * ctrl.x + t * t * p1.x,
                y: mt * mt * p0.y + 2 * mt * t * ctrl.y + t * t * p1.y
            )
            best = min(best, distancePointToSegment(point: point, a: prev, b: cur))
            prev = cur
        }
        return best
    }

    public static func distancePointToSegment(point: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 {
            return hypot(point.x - a.x, point.y - a.y)
        }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lenSq))
        let projX = a.x + t * dx
        let projY = a.y + t * dy
        return hypot(point.x - projX, point.y - projY)
    }

    /// 解析页码范围字符串（1-based，如 `"1-5, 8, 10-12"`）为有序去重 0-based 页码数组。
    public static func parsePageRange(_ raw: String, maxPageCount: Int) -> [Int] {
        guard maxPageCount > 0 else { return [] }
        var set = Set<Int>()
        let parts = raw
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "～", with: "-")
            .replacingOccurrences(of: "~", with: "-")
            .split(separator: ",")
        for part in parts {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty { continue }
            if token.contains("-") {
                let bounds = token.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                if bounds.count == 2, let s = Int(bounds[0]), let e = Int(bounds[1]) {
                    let lo = max(1, min(s, e))
                    let hi = min(maxPageCount, max(s, e))
                    if lo <= hi {
                        for p in lo...hi { set.insert(p - 1) }
                    }
                }
            } else if let p = Int(token), p >= 1, p <= maxPageCount {
                set.insert(p - 1)
            }
        }
        return set.sorted()
    }
}

// MARK: - Persistence Helper (All 5 Layout Tables + In-Place Edits)

public enum ConceptPersistence {
    public static func savePositions(db: MudDatabase, sha256: String, positions: [String: Point2D]) {
        guard !sha256.isEmpty, !positions.isEmpty else { return }
        _ = try? db.conn.transaction {
            for (name, pt) in positions {
                try db.conn.execute(
                    "INSERT OR REPLACE INTO concept_positions(sha256, name, x, y) VALUES(?, ?, ?, ?)",
                    params: [.text(sha256), .text(name), .double(pt.x), .double(pt.y)]
                )
            }
        }
    }

    public static func saveChapterOffset(db: MudDatabase, sha256: String, title: String, offset: Point2D) {
        guard !sha256.isEmpty, !title.isEmpty else { return }
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_chapter_offsets(sha256, title, x, y) VALUES(?, ?, ?, ?)",
            params: [.text(sha256), .text(title), .double(offset.x), .double(offset.y)]
        )
    }

    public static func setChapterCollapsed(db: MudDatabase, sha256: String, title: String, collapsed: Bool) {
        guard !sha256.isEmpty, !title.isEmpty else { return }
        if collapsed {
            _ = try? db.conn.execute(
                "INSERT OR REPLACE INTO concept_collapsed_chapters(sha256, title) VALUES(?, ?)",
                params: [.text(sha256), .text(title)]
            )
        } else {
            _ = try? db.conn.execute(
                "DELETE FROM concept_collapsed_chapters WHERE sha256 = ? AND title = ?",
                params: [.text(sha256), .text(title)]
            )
        }
    }

    public static func setAllChaptersCollapsed(db: MudDatabase, sha256: String, titles: [String], collapsed: Bool) {
        guard !sha256.isEmpty else { return }
        _ = try? db.conn.transaction {
            try db.conn.execute("DELETE FROM concept_collapsed_chapters WHERE sha256 = ?", params: [.text(sha256)])
            if collapsed {
                for title in titles {
                    try db.conn.execute(
                        "INSERT OR REPLACE INTO concept_collapsed_chapters(sha256, title) VALUES(?, ?)",
                        params: [.text(sha256), .text(title)]
                    )
                }
            }
        }
    }

    public static func setForcePin(db: MudDatabase, sha256: String, name: String, point: Point2D) {
        guard !sha256.isEmpty, !name.isEmpty else { return }
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_force_pins(sha256, name, x, y) VALUES(?, ?, ?, ?)",
            params: [.text(sha256), .text(name), .double(point.x), .double(point.y)]
        )
    }

    public static func removeForcePin(db: MudDatabase, sha256: String, name: String) {
        guard !sha256.isEmpty, !name.isEmpty else { return }
        _ = try? db.conn.execute(
            "DELETE FROM concept_force_pins WHERE sha256 = ? AND name = ?",
            params: [.text(sha256), .text(name)]
        )
    }

    public static func clearAllForcePins(db: MudDatabase, sha256: String) {
        guard !sha256.isEmpty else { return }
        _ = try? db.conn.execute("DELETE FROM concept_force_pins WHERE sha256 = ?", params: [.text(sha256)])
    }

    public static func renameConcept(db: MudDatabase, sha256: String, oldName: String, newName: String) {
        let cleanNew = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sha256.isEmpty, !oldName.isEmpty, !cleanNew.isEmpty, oldName != cleanNew else { return }
        _ = try? db.conn.transaction {
            try db.conn.execute(
                "UPDATE OR IGNORE concept_definitions SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName)]
            )
            try db.conn.execute("DELETE FROM concept_definitions WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(oldName)])

            try db.conn.execute(
                "UPDATE OR IGNORE concept_relations SET source = ? WHERE sha256 = ? AND source = ? AND target <> ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName), .text(cleanNew)]
            )
            try db.conn.execute(
                "UPDATE OR IGNORE concept_relations SET target = ? WHERE sha256 = ? AND target = ? AND source <> ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName), .text(cleanNew)]
            )
            try db.conn.execute(
                "DELETE FROM concept_relations WHERE sha256 = ? AND (source = ? OR target = ?)",
                params: [.text(sha256), .text(oldName), .text(oldName)]
            )

            try db.conn.execute(
                "UPDATE OR IGNORE concept_positions SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName)]
            )
            try db.conn.execute("DELETE FROM concept_positions WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(oldName)])

            try db.conn.execute(
                "UPDATE OR IGNORE concept_importance SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName)]
            )
            try db.conn.execute("DELETE FROM concept_importance WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(oldName)])

            try db.conn.execute(
                "UPDATE OR IGNORE concept_force_pins SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName)]
            )
            try db.conn.execute("DELETE FROM concept_force_pins WHERE sha256 = ? AND name = ?", params: [.text(sha256), .text(oldName)])

            try db.conn.execute(
                "DELETE FROM concept_aliases WHERE sha256 = ? AND alias = ?",
                params: [.text(sha256), .text(cleanNew)]
            )
            try db.conn.execute(
                "UPDATE OR IGNORE concept_aliases SET name = ? WHERE sha256 = ? AND name = ?",
                params: [.text(cleanNew), .text(sha256), .text(oldName)]
            )
        }
    }

    public static func addAlias(db: MudDatabase, sha256: String, alias: String, forName name: String) {
        let a = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sha256.isEmpty, !a.isEmpty, !name.isEmpty, a != name else { return }
        _ = try? db.conn.execute(
            "INSERT OR REPLACE INTO concept_aliases(sha256, alias, name) VALUES(?, ?, ?)",
            params: [.text(sha256), .text(a), .text(name)]
        )
    }

    public static func removeAlias(db: MudDatabase, sha256: String, alias: String) {
        guard !sha256.isEmpty, !alias.isEmpty else { return }
        _ = try? db.conn.execute(
            "DELETE FROM concept_aliases WHERE sha256 = ? AND alias = ?",
            params: [.text(sha256), .text(alias)]
        )
    }

    public static func updateDefinitionQuote(db: MudDatabase, sha256: String, def: ConceptDefinition, newQuote: String) {
        let rectsJson = WorkspaceRepo.encodeRects(def.rects)
        _ = try? db.conn.execute(
            "UPDATE concept_definitions SET quote = ? WHERE sha256 = ? AND name = ? AND page = ? AND rects = ?",
            params: [.text(newQuote), .text(sha256), .text(def.name), .int(Int64(def.page)), .text(rectsJson)]
        )
    }

    public static func deleteDefinition(db: MudDatabase, sha256: String, def: ConceptDefinition) {
        let rectsJson = WorkspaceRepo.encodeRects(def.rects)
        _ = try? db.conn.execute(
            "DELETE FROM concept_definitions WHERE sha256 = ? AND name = ? AND page = ? AND rects = ?",
            params: [.text(sha256), .text(def.name), .int(Int64(def.page)), .text(rectsJson)]
        )
    }

    public static func updateRelation(
        db: MudDatabase,
        sha256: String,
        oldRel: ConceptRelation,
        newSource: String,
        newTarget: String,
        newLabel: String,
        newReason: String
    ) {
        let s = newSource.trimmingCharacters(in: .whitespacesAndNewlines)
        let t = newTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !t.isEmpty, s != t else { return }
        _ = try? db.conn.transaction {
            try db.conn.execute(
                "DELETE FROM concept_relations WHERE sha256 = ? AND source = ? AND target = ? AND label = ?",
                params: [.text(sha256), .text(oldRel.source), .text(oldRel.target), .text(oldRel.label)]
            )
            try db.conn.execute(
                "INSERT OR REPLACE INTO concept_relations(sha256, source, target, label, reason) VALUES(?, ?, ?, ?, ?)",
                params: [.text(sha256), .text(s), .text(t), .text(l.isEmpty ? "相关" : l), .text(newReason)]
            )
        }
    }

    public static func deleteRelation(db: MudDatabase, sha256: String, rel: ConceptRelation) {
        _ = try? db.conn.execute(
            "DELETE FROM concept_relations WHERE sha256 = ? AND source = ? AND target = ? AND label = ?",
            params: [.text(sha256), .text(rel.source), .text(rel.target), .text(rel.label)]
        )
    }
}

// MARK: - Main Concepts Panel View

public struct ConceptsPanelView: View {
    @EnvironmentObject private var appState: AppState

    public let document: LibraryDoc
    public let engine: PdfEngine?
    public let currentPage: Int
    public let onJumpToPage: (Int) -> Void
    public let onToggleFullscreen: (() -> Void)?
    public let onOpenChatThread: ((String) -> Void)?
    public let onOpenNote: ((String) -> Void)?

    private enum DisplayMode: String, CaseIterable {
        case canvas = "画布"
        case list = "列表"
        case review = "复习"
    }

    private enum ActiveSheet: Identifiable {
        case extractScope
        case extractPreview(id: UUID, label: String, result: ExtractedConceptsResult)
        case manualAdd
        case merge(source: String)
        case editRelation(ConceptRelation)

        var id: String {
            switch self {
            case .extractScope: return "extract-scope"
            case .extractPreview(let id, _, _): return "extract-\(id.uuidString)"
            case .manualAdd: return "manual-add"
            case .merge(let source): return "merge-\(source)"
            case .editRelation(let rel): return "edit-rel-\(rel.id)"
            }
        }
    }

    private enum ActiveAlert {
        case deleteConcept(String)
        case extractError(String)
    }

    @State private var graph: ConceptGraph = .empty
    @State private var outlineNodes: [OutlineNode] = []
    @State private var displayMode: DisplayMode = .canvas
    @State private var layoutMode: ConceptLayoutMode = .network
    @State private var subgraphFilter: ConceptSubgraphFilter = .all
    @State private var searchText: String = ""

    // 选中概念与浏览历史栈
    @State private var selectedConcept: String?
    @State private var selectionHistory: [String] = []
    @State private var selectionHistoryPos: Int = -1

    // 有向路径搜索
    @State private var showPathBar: Bool = false
    @State private var pathStart: String = ""
    @State private var pathEnd: String = ""

    // 画布辅助状态（力导向模拟、小图、框选）
    @State private var isForceRunning: Bool = true
    @State private var showMinimap: Bool = false
    @State private var isMarqueeMode: Bool = false
    @State private var marqueeSelected: Set<String> = []

    // 提取状态
    @State private var isExtracting: Bool = false
    @State private var extractProgressText: String = ""
    @State private var activeSheet: ActiveSheet?
    @State private var activeAlert: ActiveAlert?

    public init(
        document: LibraryDoc,
        engine: PdfEngine?,
        currentPage: Int,
        onJumpToPage: @escaping (Int) -> Void,
        onToggleFullscreen: (() -> Void)? = nil,
        onOpenChatThread: ((String) -> Void)? = nil,
        onOpenNote: ((String) -> Void)? = nil
    ) {
        self.document = document
        self.engine = engine
        self.currentPage = currentPage
        self.onJumpToPage = onJumpToPage
        self.onToggleFullscreen = onToggleFullscreen
        self.onOpenChatThread = onOpenChatThread
        self.onOpenNote = onOpenNote
    }

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar
            if displayMode == .canvas {
                canvasModeToolbar
                if showPathBar {
                    pathSearchBar
                }
            }
            searchBar
            Divider()
            mainContent
            if displayMode != .review, let name = selectedConcept, allConceptNames.contains(name) {
                Divider()
                ConceptDetailDrawer(
                    conceptName: name,
                    document: document,
                    engine: engine,
                    graph: graph,
                    allConceptNames: allConceptNames,
                    theme: appState.theme,
                    onJumpToPage: onJumpToPage,
                    onSelectConcept: { selectConcept($0, recordHistory: true) },
                    onSetImportance: { level in
                        appState.workspaceRepo.setConceptImportance(sha256: document.sha256, name: name, level: level)
                        reloadGraph()
                    },
                    onRename: { newName in
                        ConceptPersistence.renameConcept(db: appState.db, sha256: document.sha256, oldName: name, newName: newName)
                        reloadGraph()
                        selectConcept(newName, recordHistory: false)
                        appState.showToast("已重命名为「\(newName)」")
                    },
                    onAddAlias: { alias in
                        ConceptPersistence.addAlias(db: appState.db, sha256: document.sha256, alias: alias, forName: name)
                        reloadGraph()
                    },
                    onRemoveAlias: { alias in
                        ConceptPersistence.removeAlias(db: appState.db, sha256: document.sha256, alias: alias)
                        reloadGraph()
                    },
                    onUpdateQuote: { def, quote in
                        ConceptPersistence.updateDefinitionQuote(db: appState.db, sha256: document.sha256, def: def, newQuote: quote)
                        reloadGraph()
                    },
                    onDeleteDefinition: { def in
                        ConceptPersistence.deleteDefinition(db: appState.db, sha256: document.sha256, def: def)
                        reloadGraph()
                    },
                    onEditRelation: { rel in
                        activeSheet = .editRelation(rel)
                    },
                    onSwapRelation: { rel in
                        ConceptPersistence.updateRelation(
                            db: appState.db,
                            sha256: document.sha256,
                            oldRel: rel,
                            newSource: rel.target,
                            newTarget: rel.source,
                            newLabel: rel.label,
                            newReason: rel.reason
                        )
                        reloadGraph()
                    },
                    onDeleteRelation: { rel in
                        ConceptPersistence.deleteRelation(db: appState.db, sha256: document.sha256, rel: rel)
                        reloadGraph()
                    },
                    onRequestMerge: { activeSheet = .merge(source: name) },
                    onRequestDelete: { activeAlert = .deleteConcept(name) },
                    onOpenChatThread: onOpenChatThread,
                    onOpenNote: onOpenNote,
                    onClose: { selectedConcept = nil }
                )
            }
        }
        .background(appState.theme.surfaceBackground)
        .onAppear {
            loadInitialData()
        }
        .onChange(of: document.sha256) { _, _ in
            selectedConcept = nil
            selectionHistory = []
            selectionHistoryPos = -1
            marqueeSelected = []
            loadInitialData()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .extractScope:
                ConceptExtractScopeSheet(
                    currentPage: currentPage,
                    pageCount: max(document.pageCount, engine?.pageCount ?? 1),
                    currentChapterTitle: currentChapterRange?.title,
                    currentChapterPages: currentChapterRange?.pages,
                    onExtractPages: { label, pages in
                        activeSheet = nil
                        extractBatchConcepts(label: label, pages: pages)
                    }
                )
                .environmentObject(appState)

            case .extractPreview(_, let label, let extracted):
                ConceptExtractPreviewSheet(
                    titleLabel: label,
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
                        selectConcept(def.name, recordHistory: true)
                    },
                    onAddRelation: { rel in
                        appState.workspaceRepo.upsertConceptRelation(sha256: document.sha256, rel: rel)
                        reloadGraph()
                        selectConcept(rel.source, recordHistory: true)
                    }
                )
                .environmentObject(appState)

            case .merge(let source):
                MergeConceptSheet(
                    sourceName: source,
                    candidates: allConceptNames.filter { $0 != source },
                    onMerge: { target in
                        appState.workspaceRepo.mergeConcept(sha256: document.sha256, source: source, target: target)
                        activeSheet = nil
                        reloadGraph()
                        selectConcept(target, recordHistory: true)
                        appState.showToast("已将「\(source)」合并到「\(target)」")
                    }
                )
                .environmentObject(appState)

            case .editRelation(let rel):
                EditRelationSheet(
                    relation: rel,
                    onSave: { newSource, newTarget, newLabel, newReason in
                        ConceptPersistence.updateRelation(
                            db: appState.db,
                            sha256: document.sha256,
                            oldRel: rel,
                            newSource: newSource,
                            newTarget: newTarget,
                            newLabel: newLabel,
                            newReason: newReason
                        )
                        activeSheet = nil
                        reloadGraph()
                        appState.showToast("已更新关系")
                    },
                    onDelete: {
                        ConceptPersistence.deleteRelation(db: appState.db, sha256: document.sha256, rel: rel)
                        activeSheet = nil
                        reloadGraph()
                        appState.showToast("已删除关系")
                    }
                )
                .environmentObject(appState)
            }
        }
        .alert(
            alertTitle,
            isPresented: Binding(
                get: { activeAlert != nil },
                set: { if !$0 { activeAlert = nil } }
            )
        ) {
            switch activeAlert {
            case .deleteConcept(let name):
                Button("取消", role: .cancel) { activeAlert = nil }
                Button("删除", role: .destructive) {
                    appState.workspaceRepo.deleteConcept(sha256: document.sha256, name: name)
                    if selectedConcept == name { selectedConcept = nil }
                    marqueeSelected.remove(name)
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

    // MARK: - Toolbars

    private var topToolbar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text("名词图谱")
                    .font(.headline)
                    .foregroundStyle(appState.theme.primaryText)

                Text("\(allConceptNames.count)")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(appState.theme.accentBg, in: Capsule())
                    .foregroundStyle(appState.theme.accentText)

                // 浏览历史后退 / 前进
                HStack(spacing: 2) {
                    Button {
                        navigateSelectionHistory(delta: -1)
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.caption)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(selectionHistoryPos <= 0)
                    .help("上一概念")

                    Button {
                        navigateSelectionHistory(delta: 1)
                    } label: {
                        Image(systemName: "chevron.forward")
                            .font(.caption)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(selectionHistoryPos < 0 || selectionHistoryPos >= selectionHistory.count - 1)
                    .help("下一概念")
                }

                Spacer()

                Picker("视图模式", selection: $displayMode) {
                    ForEach(DisplayMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 146)

                if let onToggleFullscreen {
                    Button {
                        onToggleFullscreen()
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("切换全屏 / 侧栏")
                }
            }

            HStack(spacing: 6) {
                Button {
                    activeSheet = .extractScope
                } label: {
                    HStack(spacing: 5) {
                        if isExtracting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "text.magnifyingglass")
                        }
                        Text(isExtracting ? (extractProgressText.isEmpty ? "提取中..." : extractProgressText) : "提取名词")
                            .lineLimit(1)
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

                if displayMode == .canvas {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showPathBar.toggle()
                            if showPathBar && pathStart.isEmpty, let sel = selectedConcept {
                                pathStart = sel
                            }
                        }
                    } label: {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                    }
                    .buttonStyle(.bordered)
                    .tint(showPathBar ? appState.theme.accent : nil)
                    .controlSize(.small)
                    .help("有向路径搜索")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(appState.theme.surfaceBackground)
    }

    private var canvasModeToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                // 4 种布局模式
                Picker("布局模式", selection: $layoutMode) {
                    ForEach(ConceptLayoutMode.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)
                .onChange(of: layoutMode) { _, newMode in
                    appState.workspaceRepo.saveConceptLayout(
                        sha256: document.sha256,
                        mode: newMode.dbMode,
                        networkForce: newMode.dbNetworkForce,
                        viewport: graph.viewport
                    )
                    graph.mode = newMode.dbMode
                    graph.networkForce = newMode.dbNetworkForce
                }

                // 子图筛选 4 档
                Menu {
                    ForEach(ConceptSubgraphFilter.allCases, id: \.self) { f in
                        Button {
                            subgraphFilter = f
                        } label: {
                            HStack {
                                Text(f.rawValue)
                                if subgraphFilter == f {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label(subgraphFilter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                // 章节模式：全折 / 全展
                if layoutMode == .chapters && !chapterGroups.isEmpty {
                    let allCollapsed = chapterGroups.allSatisfy { graph.collapsedChapters.contains($0.title) }
                    Button(allCollapsed ? "全展" : "全折") {
                        let titles = chapterGroups.map(\.title)
                        let nextCollapsed = !allCollapsed
                        ConceptPersistence.setAllChaptersCollapsed(
                            db: appState.db,
                            sha256: document.sha256,
                            titles: titles,
                            collapsed: nextCollapsed
                        )
                        graph.collapsedChapters = nextCollapsed ? Set(titles) : []
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                // 力导向模式：暂停/继续 + 全部解固
                if layoutMode == .force {
                    Button {
                        isForceRunning.toggle()
                    } label: {
                        Image(systemName: isForceRunning ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(isForceRunning ? "暂停力导向模拟" : "继续力导向模拟")

                    if !graph.forcePins.isEmpty {
                        Button("全部解固(\(graph.forcePins.count))") {
                            ConceptPersistence.clearAllForcePins(db: appState.db, sha256: document.sha256)
                            graph.forcePins = [:]
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                // 框选组拖开关
                Button {
                    isMarqueeMode.toggle()
                    if !isMarqueeMode { marqueeSelected = [] }
                } label: {
                    Label(isMarqueeMode ? "框选中" : "框选", systemImage: "rectangle.dashed")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .tint(isMarqueeMode ? appState.theme.accent : nil)
                .controlSize(.mini)

                // 小图开关
                Button {
                    showMinimap.toggle()
                } label: {
                    Image(systemName: "map")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .tint(showMinimap ? appState.theme.accent : nil)
                .controlSize(.mini)
                .help("显示/隐藏小图")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private var pathSearchBar: some View {
        let pathResult = activePathNodes
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Menu {
                    Button("清除起点") { pathStart = "" }
                    ForEach(allConceptNames, id: \.self) { name in
                        Button(name) { pathStart = name }
                    }
                } label: {
                    Text(pathStart.isEmpty ? "起点名词" : pathStart)
                        .font(.caption)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    let tmp = pathStart
                    pathStart = pathEnd
                    pathEnd = tmp
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("交换起终点")

                Menu {
                    Button("清除终点") { pathEnd = "" }
                    ForEach(allConceptNames, id: \.self) { name in
                        Button(name) { pathEnd = name }
                    }
                } label: {
                    Text(pathEnd.isEmpty ? "终点名词" : pathEnd)
                        .font(.caption)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button {
                    pathStart = ""
                    pathEnd = ""
                    showPathBar = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }

            if !pathStart.isEmpty && !pathEnd.isEmpty {
                if let nodes = pathResult {
                    Text("最短路径（\(max(0, nodes.count - 1)) 步）：\(nodes.joined(separator: " → "))")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.accentText)
                        .lineLimit(2)
                } else {
                    Text("未找到从「\(pathStart)」到「\(pathEnd)」的有向路径")
                        .font(.caption2)
                        .foregroundStyle(appState.theme.secondaryText)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(appState.theme.secondaryText)
            TextField("筛选名词、别名、摘录或关系...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.callout)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(appState.theme.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(appState.theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(appState.theme.borderColor))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        if allConceptNames.isEmpty {
            emptyStateView
        } else if visibleConceptNames.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(appState.theme.secondaryText)
                Text("当前筛选条件下暂无匹配名词")
                    .font(.subheadline)
                    .foregroundStyle(appState.theme.secondaryText)
                if subgraphFilter != .all {
                    Button("恢复全图显示") {
                        subgraphFilter = .all
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayMode == .canvas {
            ConceptGraphCanvasView(
                names: visibleConceptNames,
                graph: graph,
                layoutMode: layoutMode,
                chapterGroups: chapterGroups,
                selectedConcept: selectedConcept,
                highlightedPath: activePathNodes ?? [],
                isForceRunning: isForceRunning,
                showMinimap: showMinimap,
                isMarqueeMode: isMarqueeMode,
                marqueeSelected: $marqueeSelected,
                theme: appState.theme,
                onSelect: { name in
                    selectConcept(name, recordHistory: true)
                },
                onSelectEdge: { rel in
                    activeSheet = .editRelation(rel)
                },
                onMoveNodes: { moved in
                    for (n, pt) in moved {
                        graph.positions[n] = pt
                        if layoutMode == .force {
                            graph.forcePins[n] = pt
                            ConceptPersistence.setForcePin(db: appState.db, sha256: document.sha256, name: n, point: pt)
                        }
                    }
                    ConceptPersistence.savePositions(db: appState.db, sha256: document.sha256, positions: moved)
                },
                onToggleForcePin: { name, currentPt in
                    if graph.forcePins[name] != nil {
                        graph.forcePins.removeValue(forKey: name)
                        ConceptPersistence.removeForcePin(db: appState.db, sha256: document.sha256, name: name)
                    } else {
                        graph.forcePins[name] = currentPt
                        ConceptPersistence.setForcePin(db: appState.db, sha256: document.sha256, name: name, point: currentPt)
                    }
                },
                onToggleChapterCollapsed: { title in
                    let willCollapse = !graph.collapsedChapters.contains(title)
                    if willCollapse {
                        graph.collapsedChapters.insert(title)
                    } else {
                        graph.collapsedChapters.remove(title)
                    }
                    ConceptPersistence.setChapterCollapsed(db: appState.db, sha256: document.sha256, title: title, collapsed: willCollapse)
                },
                onMoveChapterOffset: { title, offset in
                    graph.chapterOffsets[title] = offset
                    ConceptPersistence.saveChapterOffset(db: appState.db, sha256: document.sha256, title: title, offset: offset)
                },
                onSaveViewport: { vp in
                    graph.viewport = vp
                    appState.workspaceRepo.saveConceptLayout(
                        sha256: document.sha256,
                        mode: layoutMode.dbMode,
                        networkForce: layoutMode.dbNetworkForce,
                        viewport: vp
                    )
                },
                onForceTickCommit: { nextPos in
                    graph.positions = nextPos
                }
            )
        } else if displayMode == .list {
            ConceptListView(
                names: visibleConceptNames,
                graph: graph,
                selectedConcept: selectedConcept,
                theme: appState.theme,
                onSelect: { selectConcept($0, recordHistory: true) },
                onJumpToPage: onJumpToPage
            )
        } else {
            ConceptReviewView(
                names: visibleConceptNames,
                graph: graph,
                chapterGroups: chapterGroups,
                theme: appState.theme,
                onJumpToPage: onJumpToPage,
                onSetImportance: { name, level in
                    appState.workspaceRepo.setConceptImportance(sha256: document.sha256, name: name, level: level)
                    reloadGraph()
                }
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
            Text("可点击「提取名词」按当前页、页码范围或当前章批量提取，或点击「新增」手工建立概念与关系。")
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
        for def in graph.definitions where !def.name.isEmpty { set.insert(def.name) }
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

    private var visibleConceptNames: [String] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searchFiltered: [String]
        if q.isEmpty {
            searchFiltered = allConceptNames
        } else {
            searchFiltered = allConceptNames.filter { name in
                if name.lowercased().contains(q) { return true }
                if graph.aliases.contains(where: { $0.value == name && $0.key.lowercased().contains(q) }) { return true }
                if graph.definitions.contains(where: { $0.name == name && $0.quote.lowercased().contains(q) }) { return true }
                if graph.relations.contains(where: {
                    ($0.source == name || $0.target == name)
                        && ($0.label.lowercased().contains(q) || $0.reason.lowercased().contains(q))
                }) { return true }
                return false
            }
        }
        let subSet = ConceptGraphAlgorithms.subgraphNodes(
            focus: selectedConcept,
            filter: subgraphFilter,
            relations: graph.relations,
            allNames: searchFiltered
        )
        return searchFiltered.filter { subSet.contains($0) }
    }

    private var chapterGroups: [ConceptChapterGroup] {
        ConceptGraphAlgorithms.buildChapterGroups(
            names: visibleConceptNames,
            definitions: graph.definitions,
            outline: outlineNodes,
            pageCount: max(document.pageCount, engine?.pageCount ?? 1)
        )
    }

    private var activePathNodes: [String]? {
        guard showPathBar, !pathStart.isEmpty, !pathEnd.isEmpty else { return nil }
        return ConceptGraphAlgorithms.shortestDirectedPath(from: pathStart, to: pathEnd, relations: graph.relations)
    }

    private var currentChapterRange: (title: String, pages: [Int])? {
        let total = max(document.pageCount, engine?.pageCount ?? 1)
        let sortedOutline = outlineNodes
            .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.page < $1.page }
        guard !sortedOutline.isEmpty else { return nil }
        if let idx = sortedOutline.lastIndex(where: { $0.page <= currentPage }) {
            let start = max(0, sortedOutline[idx].page)
            let end = idx + 1 < sortedOutline.count ? max(start, sortedOutline[idx + 1].page - 1) : max(start, total - 1)
            let clampedEnd = min(end, start + 14) // 单次章节提取上限 15 页防超时
            return (sortedOutline[idx].title, Array(start...clampedEnd))
        }
        return nil
    }

    // MARK: - Actions

    private func loadInitialData() {
        reloadGraph()
        layoutMode = ConceptLayoutMode.from(dbMode: graph.mode, networkForce: graph.networkForce)
        let sets = appState.readerRepo.loadOutlineSets(sha256: document.sha256)
        if let custom = sets.first, !custom.items.isEmpty {
            outlineNodes = custom.items
        } else {
            outlineNodes = engine?.extractOutline() ?? []
        }
    }

    private func reloadGraph() {
        graph = appState.workspaceRepo.loadConceptGraph(sha256: document.sha256)
    }

    private func selectConcept(_ name: String, recordHistory: Bool) {
        selectedConcept = name
        guard recordHistory else { return }
        if selectionHistoryPos >= 0 && selectionHistoryPos < selectionHistory.count {
            if selectionHistory[selectionHistoryPos] == name { return }
            if selectionHistoryPos < selectionHistory.count - 1 {
                selectionHistory = Array(selectionHistory[...selectionHistoryPos])
            }
        }
        selectionHistory.append(name)
        if selectionHistory.count > 40 {
            selectionHistory.removeFirst()
        }
        selectionHistoryPos = selectionHistory.count - 1
    }

    private func navigateSelectionHistory(delta: Int) {
        let next = selectionHistoryPos + delta
        guard next >= 0 && next < selectionHistory.count else { return }
        selectionHistoryPos = next
        selectedConcept = selectionHistory[next]
    }

    private func pageText(at index: Int) -> String {
        let native = (engine?.extractPagePlainText(at: index) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !native.isEmpty { return native }
        if let ocr = appState.readerRepo.loadOcrPageText(sha256: document.sha256, pageIndex: index) {
            return ocr.lines.map(\.text).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func extractBatchConcepts(label: String, pages: [Int]) {
        guard !isExtracting, !pages.isEmpty else { return }
        let limitedPages = Array(pages.prefix(15))
        let pageTexts: [(Int, String)] = limitedPages.compactMap { p in
            let txt = pageText(at: p)
            return txt.isEmpty ? nil : (p, txt)
        }
        guard !pageTexts.isEmpty else {
            activeAlert = .extractError("所选页面（\(label)）均未读取到可用文本，无法提取名词。")
            return
        }

        let settings = appState.settings
        isExtracting = true
        extractProgressText = "0/\(pageTexts.count)"

        Task {
            var allDefs: [ConceptDefinition] = []
            var allRels: [ConceptRelation] = []
            var seenDefKeys = Set<String>()
            var seenRelKeys = Set<String>()
            var lastError: Error?

            for (i, pair) in pageTexts.enumerated() {
                extractProgressText = "\(i + 1)/\(pageTexts.count)"
                do {
                    let res = try await LlmClient.extractConcepts(
                        settings: settings,
                        pageIndex: pair.0,
                        pageText: pair.1
                    )
                    for d in res.definitions {
                        let key = "\(d.name)|\(d.page)|\(d.quote.prefix(24))"
                        if seenDefKeys.insert(key).inserted {
                            allDefs.append(d)
                        }
                    }
                    for r in res.relations {
                        if seenRelKeys.insert(r.id).inserted {
                            allRels.append(r)
                        }
                    }
                } catch {
                    lastError = error
                }
            }

            isExtracting = false
            extractProgressText = ""

            if allDefs.isEmpty && allRels.isEmpty {
                let msg = lastError?.localizedDescription ?? "\(label) 未提取出候选名词或关系。"
                activeAlert = .extractError(msg)
            } else {
                let merged = ExtractedConceptsResult(definitions: allDefs, relations: allRels)
                activeSheet = .extractPreview(id: UUID(), label: label, result: merged)
            }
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
            selectConcept(first, recordHistory: true)
        }
        appState.showToast("已入库 \(definitions.count) 个名词、\(relations.count) 条关系")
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
}

// MARK: - Graph Canvas View

private struct ConceptGraphCanvasView: View {
    let names: [String]
    let graph: ConceptGraph
    let layoutMode: ConceptLayoutMode
    let chapterGroups: [ConceptChapterGroup]
    let selectedConcept: String?
    let highlightedPath: [String]
    let isForceRunning: Bool
    let showMinimap: Bool
    let isMarqueeMode: Bool
    @Binding var marqueeSelected: Set<String>
    let theme: MudTheme

    let onSelect: (String) -> Void
    let onSelectEdge: (ConceptRelation) -> Void
    let onMoveNodes: ([String: Point2D]) -> Void
    let onToggleForcePin: (String, Point2D) -> Void
    let onToggleChapterCollapsed: (String) -> Void
    let onMoveChapterOffset: (String, Point2D) -> Void
    let onSaveViewport: (ConceptViewport) -> Void
    let onForceTickCommit: ([String: Point2D]) -> Void

    @State private var pan: CGSize = .zero
    @State private var panDragDelta: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var pinchBaseZoom: CGFloat?
    @State private var draggingNode: String?
    @State private var nodeDragTranslation: CGSize = .zero
    @State private var draggingChapter: String?
    @State private var chapterDragTranslation: CGSize = .zero
    @State private var marqueeRect: CGRect?
    @State private var forcePositions: [String: Point2D] = [:]
    @State private var didRestoreViewport: Bool = false

    private let minZoom: CGFloat = 0.25
    private let maxZoom: CGFloat = 2.4

    private var pathEdgeSet: Set<String> {
        guard highlightedPath.count >= 2 else { return [] }
        var set = Set<String>()
        for i in 0..<(highlightedPath.count - 1) {
            set.insert("\(highlightedPath[i])->\(highlightedPath[i + 1])")
        }
        return set
    }

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let resolvedPositions = computePositions()
            let collapsedHiddenNodes: Set<String> = layoutMode == .chapters
                ? Set(chapterGroups.filter { graph.collapsedChapters.contains($0.title) }.flatMap(\.concepts))
                : []
            let visibleNames = names.filter { !collapsedHiddenNodes.contains($0) }
            let visibleSet = Set(visibleNames)
            let visibleRelations = graph.relations.filter {
                visibleSet.contains($0.source) && visibleSet.contains($0.target)
            }

            ZStack {
                // 背景手势层（平移 / 框选 / 点击连线命中检测）
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(backgroundDragGesture(center: center, positions: resolvedPositions, visibleNames: visibleNames))
                    .onTapGesture { tapPt in
                        if let hitRel = hitTestRelation(at: tapPt, center: center, positions: resolvedPositions, relations: visibleRelations) {
                            onSelectEdge(hitRel)
                        }
                    }

                // 章节分组背景框（章节模式下）
                if layoutMode == .chapters {
                    chapterBoxesLayer(center: center, positions: resolvedPositions)
                }

                // 网格 + 有向边 + 关系标签 + 框选虚线框
                edgesCanvas(
                    size: geo.size,
                    center: center,
                    positions: resolvedPositions,
                    relations: visibleRelations
                )

                // 节点视图
                ForEach(visibleNames, id: \.self) { name in
                    let worldPt = effectiveWorldPosition(for: name, basePositions: resolvedPositions)
                    let screenPt = worldToScreen(worldPt, center: center)
                    let isInPath = highlightedPath.contains(name)
                    let isPinned = graph.forcePins[name] != nil
                    let isMultiSelected = marqueeSelected.contains(name)

                    ConceptNodeChip(
                        name: name,
                        importance: graph.importance[name] ?? 1,
                        firstPage: firstPage(for: name),
                        isSelected: selectedConcept == name || isMultiSelected,
                        isPathHighlight: isInPath,
                        isPinned: isPinned,
                        isDragging: draggingNode == name || (draggingNode != nil && isMultiSelected && marqueeSelected.contains(draggingNode!)),
                        zoom: zoom,
                        theme: theme
                    )
                    .position(screenPt)
                    .onTapGesture {
                        if isMarqueeMode {
                            if marqueeSelected.contains(name) {
                                marqueeSelected.remove(name)
                            } else {
                                marqueeSelected.insert(name)
                            }
                        } else {
                            onSelect(name)
                        }
                    }
                    .onLongPressGesture(minimumDuration: 0.35) {
                        if layoutMode == .force {
                            onToggleForcePin(name, worldPt)
                        }
                    }
                    .gesture(nodeDragGesture(for: name, basePositions: resolvedPositions))
                }

                // 左下角缩放条（- / 百分比 / + / 适应全图）
                VStack {
                    Spacer()
                    HStack {
                        zoomControls(canvasSize: geo.size, positions: resolvedPositions, visibleNames: visibleNames)
                        Spacer()
                        if showMinimap {
                            minimapOverlay(
                                canvasSize: geo.size,
                                center: center,
                                positions: resolvedPositions,
                                visibleNames: visibleNames
                            )
                        }
                    }
                    .padding(10)
                }
            }
            .simultaneousGesture(pinchGesture)
            .coordinateSpace(name: "conceptCanvas")
            .clipped()
            .background(theme.canvasBackground)
            .onAppear {
                if !didRestoreViewport, let vp = graph.viewport {
                    didRestoreViewport = true
                    zoom = CGFloat(min(max(vp.zoom, Double(minZoom)), Double(maxZoom)))
                    pan = CGSize(width: vp.x, height: vp.y)
                }
                if forcePositions.isEmpty {
                    forcePositions = graph.positions
                }
            }
            .task(id: "\(layoutMode.rawValue)-\(isForceRunning)-\(names.count)") {
                guard layoutMode == .force && isForceRunning && names.count > 1 else { return }
                var cur = computePositions()
                for _ in 0..<80 {
                    if Task.isCancelled { break }
                    cur = ConceptGraphAlgorithms.forceStep(
                        names: names,
                        relations: graph.relations,
                        positions: cur,
                        pinned: graph.forcePins,
                        iterations: 1,
                        idealLength: 148.0,
                        stepScale: 0.65
                    )
                    await MainActor.run {
                        forcePositions = cur
                    }
                    try? await Task.sleep(nanoseconds: 55_000_000)
                }
                if !Task.isCancelled {
                    await MainActor.run {
                        onForceTickCommit(cur)
                    }
                }
            }
        }
    }

    // MARK: - Chapter Boxes

    private func chapterBoxesLayer(center: CGPoint, positions: [String: Point2D]) -> some View {
        ForEach(chapterGroups) { group in
            let isCollapsed = graph.collapsedChapters.contains(group.title)
            let boxWorld = chapterBoxWorldFrame(group: group, positions: positions, collapsed: isCollapsed)
            let tl = worldToScreen(Point2D(x: boxWorld.minX, y: boxWorld.minY), center: center)
            let br = worldToScreen(Point2D(x: boxWorld.maxX, y: boxWorld.maxY), center: center)
            let w = max(130, br.x - tl.x)
            let h = max(36, br.y - tl.y)
            let boxCenter = CGPoint(x: tl.x + w / 2, y: tl.y + h / 2)

            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button {
                        onToggleChapterCollapsed(group.title)
                    } label: {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(theme.accentText)
                    }
                    .buttonStyle(.plain)

                    Text(group.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)

                    Spacer()

                    Text("\(group.concepts.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(theme.surfaceBackground.opacity(0.92))
                .gesture(chapterDragGesture(for: group.title))

                if !isCollapsed {
                    Spacer()
                }
            }
            .frame(width: w, height: h)
            .background(theme.surfaceBackground.opacity(isCollapsed ? 0.92 : 0.45), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderColor, style: StrokeStyle(lineWidth: 1, dash: isCollapsed ? [] : [5, 3])))
            .position(boxCenter)
        }
    }

    private func chapterBoxWorldFrame(group: ConceptChapterGroup, positions: [String: Point2D], collapsed: Bool) -> CGRect {
        let pts = group.concepts.map { effectiveWorldPosition(for: $0, basePositions: positions) }
        guard let first = pts.first else {
            return CGRect(x: -90, y: -30, width: 180, height: 60)
        }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in pts {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        if collapsed {
            return CGRect(x: minX - 80, y: minY - 46, width: max(180, maxX - minX + 160), height: 42)
        }
        return CGRect(x: minX - 86, y: minY - 56, width: max(200, maxX - minX + 172), height: max(96, maxY - minY + 96))
    }

    // MARK: - Edges Canvas

    private func edgesCanvas(
        size: CGSize,
        center: CGPoint,
        positions: [String: Point2D],
        relations: [ConceptRelation]
    ) -> some View {
        let pathEdges = pathEdgeSet
        return Canvas { ctx, _ in
            // 网格点
            let gridStep = max(22, 36 * zoom)
            let rawOffsetX = (center.x + pan.width + panDragDelta.width).truncatingRemainder(dividingBy: gridStep)
            let rawOffsetY = (center.y + pan.height + panDragDelta.height).truncatingRemainder(dividingBy: gridStep)
            let offsetX = rawOffsetX < 0 ? rawOffsetX + gridStep : rawOffsetX
            let offsetY = rawOffsetY < 0 ? rawOffsetY + gridStep : rawOffsetY
            var gx = offsetX
            while gx < size.width {
                var gy = offsetY
                while gy < size.height {
                    ctx.fill(Path(ellipseIn: CGRect(x: gx - 1, y: gy - 1, width: 2, height: 2)), with: .color(theme.borderColor))
                    gy += gridStep
                }
                gx += gridStep
            }

            // 有向边
            for rel in relations {
                guard let geom = edgeScreenGeometry(rel: rel, allRelations: relations, center: center, positions: positions) else { continue }
                let isPathEdge = pathEdges.contains("\(rel.source)->\(rel.target)")
                let isAdjacent = selectedConcept == rel.source || selectedConcept == rel.target
                let strokeColor: Color = isPathEdge ? Color.orange : (isAdjacent ? theme.accent : theme.secondaryText.opacity(0.62))
                let lineWidth: CGFloat = isPathEdge ? 3.0 : (isAdjacent ? 2.0 : 1.3)

                var path = Path()
                path.move(to: geom.p0)
                if geom.isCurved {
                    path.addQuadCurve(to: geom.p1, control: geom.ctrl)
                } else {
                    path.addLine(to: geom.p1)
                }
                ctx.stroke(path, with: .color(strokeColor), lineWidth: lineWidth)

                // 箭头
                let tanX = geom.p1.x - (geom.isCurved ? geom.ctrl.x : geom.p0.x)
                let tanY = geom.p1.y - (geom.isCurved ? geom.ctrl.y : geom.p0.y)
                let tanLen = max(0.001, hypot(tanX, tanY))
                let ax = tanX / tanLen
                let ay = tanY / tanLen
                let arrowLen = (isPathEdge ? 10.0 : 8.0) * max(0.75, min(zoom, 1.25))
                let arrowWing = (isPathEdge ? 5.0 : 4.2) * max(0.75, min(zoom, 1.25))

                var arrow = Path()
                arrow.move(to: geom.p1)
                arrow.addLine(to: CGPoint(x: geom.p1.x - ax * arrowLen - ay * arrowWing, y: geom.p1.y - ay * arrowLen + ax * arrowWing))
                arrow.addLine(to: CGPoint(x: geom.p1.x - ax * arrowLen + ay * arrowWing, y: geom.p1.y - ay * arrowLen - ax * arrowWing))
                arrow.closeSubpath()
                ctx.fill(arrow, with: .color(strokeColor))

                // 关系标签
                if !rel.label.isEmpty && zoom >= 0.50 {
                    let labelCenter = geom.labelPoint
                    let labelText = Text(rel.label)
                        .font(.system(size: max(9, 10.5 * min(zoom, 1.15)), weight: (isPathEdge || isAdjacent) ? .semibold : .regular))
                        .foregroundColor(isPathEdge ? Color.orange : (isAdjacent ? theme.accentText : theme.secondaryText))
                    let resolved = ctx.resolve(labelText)
                    let measured = resolved.measure(in: CGSize(width: 150, height: 24))
                    let bgRect = CGRect(
                        x: labelCenter.x - measured.width / 2 - 5,
                        y: labelCenter.y - measured.height / 2 - 2,
                        width: measured.width + 10,
                        height: measured.height + 4
                    )
                    let pill = Path(roundedRect: bgRect, cornerRadius: 5)
                    ctx.fill(pill, with: .color(theme.surfaceBackground.opacity(0.92)))
                    ctx.stroke(pill, with: .color(isPathEdge ? Color.orange : (isAdjacent ? theme.accent.opacity(0.5) : theme.borderColor)), lineWidth: 0.8)
                    ctx.draw(resolved, at: labelCenter, anchor: .center)
                }
            }

            // 框选矩形
            if let rect = marqueeRect {
                let p = Path(roundedRect: rect, cornerRadius: 4)
                ctx.fill(p, with: .color(theme.accent.opacity(0.12)))
                ctx.stroke(p, with: .color(theme.accent), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        .allowsHitTesting(false)
    }

    private struct EdgeScreenGeometry {
        let p0: CGPoint
        let ctrl: CGPoint
        let p1: CGPoint
        let isCurved: Bool
        let labelPoint: CGPoint
    }

    private func edgeScreenGeometry(
        rel: ConceptRelation,
        allRelations: [ConceptRelation],
        center: CGPoint,
        positions: [String: Point2D]
    ) -> EdgeScreenGeometry? {
        guard positions[rel.source] != nil, positions[rel.target] != nil else { return nil }
        let sp = worldToScreen(effectiveWorldPosition(for: rel.source, basePositions: positions), center: center)
        let tp = worldToScreen(effectiveWorldPosition(for: rel.target, basePositions: positions), center: center)
        let dx = tp.x - sp.x
        let dy = tp.y - sp.y
        let dist = hypot(dx, dy)
        guard dist > 12 else { return nil }

        let ux = dx / dist
        let uy = dy / dist
        let startTrim = min(36 * zoom, dist * 0.25)
        let endTrim = min(40 * zoom, dist * 0.30)
        let p0 = CGPoint(x: sp.x + ux * startTrim, y: sp.y + uy * startTrim)
        let p1 = CGPoint(x: tp.x - ux * endTrim, y: tp.y - uy * endTrim)

        let curveOffset = ConceptGraphAlgorithms.edgeCurveOffset(rel: rel, in: allRelations, zoom: zoom)
        let midRaw = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)
        let ctrl = CGPoint(x: midRaw.x - uy * curveOffset, y: midRaw.y + ux * curveOffset)
        let isCurved = abs(curveOffset) > 0.5
        let labelPoint: CGPoint = isCurved
            ? CGPoint(x: 0.25 * p0.x + 0.5 * ctrl.x + 0.25 * p1.x, y: 0.25 * p0.y + 0.5 * ctrl.y + 0.25 * p1.y)
            : midRaw

        return EdgeScreenGeometry(p0: p0, ctrl: ctrl, p1: p1, isCurved: isCurved, labelPoint: labelPoint)
    }

    private func hitTestRelation(
        at point: CGPoint,
        center: CGPoint,
        positions: [String: Point2D],
        relations: [ConceptRelation]
    ) -> ConceptRelation? {
        var bestRel: ConceptRelation?
        var bestDist: CGFloat = 14.0
        for rel in relations {
            guard let geom = edgeScreenGeometry(rel: rel, allRelations: relations, center: center, positions: positions) else { continue }
            let d = ConceptGraphAlgorithms.distanceToEdge(
                point: point,
                p0: geom.p0,
                ctrl: geom.ctrl,
                p1: geom.p1,
                isCurved: geom.isCurved
            )
            if d < bestDist {
                bestDist = d
                bestRel = rel
            }
        }
        return bestRel
    }

    // MARK: - Bottom-Left Zoom Controls & Minimap

    private func zoomControls(canvasSize: CGSize, positions: [String: Point2D], visibleNames: [String]) -> some View {
        HStack(spacing: 4) {
            Button {
                zoom = max(minZoom, zoom - 0.15)
                saveCurrentViewport()
            } label: {
                Image(systemName: "minus").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)

            Button {
                zoom = 1.0
                pan = .zero
                panDragDelta = .zero
                saveCurrentViewport()
            } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
                    .frame(minWidth: 38)
            }
            .buttonStyle(.borderless)

            Button {
                zoom = min(maxZoom, zoom + 0.15)
                saveCurrentViewport()
            } label: {
                Image(systemName: "plus").frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)

            Divider().frame(height: 16)

            Button {
                fitViewport(canvasSize: canvasSize, positions: positions, visibleNames: visibleNames)
            } label: {
                Image(systemName: "arrow.up.left.and.down.right.magnifyingglass")
                    .font(.caption)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help("适应全图")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(theme.surfaceBackground.opacity(0.94), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
    }

    private func fitViewport(canvasSize: CGSize, positions: [String: Point2D], visibleNames: [String]) {
        let pts = visibleNames.compactMap { positions[$0] }
        guard !pts.isEmpty, canvasSize.width > 40, canvasSize.height > 40 else { return }
        var minX = pts[0].x, maxX = pts[0].x, minY = pts[0].y, maxY = pts[0].y
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let worldW = max(180, (maxX - minX) + 180)
        let worldH = max(120, (maxY - minY) + 120)
        let fitZ = min(max(min(canvasSize.width / CGFloat(worldW), canvasSize.height / CGFloat(worldH)) * 0.88, minZoom), 1.4)
        let midX = (minX + maxX) / 2.0
        let midY = (minY + maxY) / 2.0
        zoom = fitZ
        pan = CGSize(width: -CGFloat(midX) * fitZ, height: -CGFloat(midY) * fitZ)
        panDragDelta = .zero
        saveCurrentViewport()
    }

    private func minimapOverlay(
        canvasSize: CGSize,
        center: CGPoint,
        positions: [String: Point2D],
        visibleNames: [String]
    ) -> some View {
        let mapW: CGFloat = 132
        let mapH: CGFloat = 92
        let pts = visibleNames.compactMap { positions[$0] }

        return Canvas { ctx, _ in
            guard !pts.isEmpty else { return }
            var minX = pts[0].x, maxX = pts[0].x, minY = pts[0].y, maxY = pts[0].y
            for p in pts {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            minX -= 100; maxX += 100; minY -= 80; maxY += 80
            let spanX = max(1, maxX - minX)
            let spanY = max(1, maxY - minY)
            let scale = min((mapW - 12) / CGFloat(spanX), (mapH - 12) / CGFloat(spanY))

            func toMini(_ p: Point2D) -> CGPoint {
                CGPoint(
                    x: 6 + CGFloat(p.x - minX) * scale,
                    y: 6 + CGFloat(p.y - minY) * scale
                )
            }

            // 节点点阵
            for name in visibleNames {
                guard let p = positions[name] else { continue }
                let mp = toMini(p)
                let color: Color = (selectedConcept == name) ? theme.accent : theme.secondaryText
                ctx.fill(Path(ellipseIn: CGRect(x: mp.x - 2, y: mp.y - 2, width: 4, height: 4)), with: .color(color))
            }

            // 当前视口框
            let effPanX = pan.width + panDragDelta.width
            let effPanY = pan.height + panDragDelta.height
            let vpMinX = Double((-center.x - effPanX) / zoom)
            let vpMaxX = Double((canvasSize.width - center.x - effPanX) / zoom)
            let vpMinY = Double((-center.y - effPanY) / zoom)
            let vpMaxY = Double((canvasSize.height - center.y - effPanY) / zoom)
            let tl = toMini(Point2D(x: vpMinX, y: vpMinY))
            let br = toMini(Point2D(x: vpMaxX, y: vpMaxY))
            let vpRect = CGRect(x: tl.x, y: tl.y, width: max(8, br.x - tl.x), height: max(8, br.y - tl.y))
            ctx.stroke(Path(roundedRect: vpRect, cornerRadius: 2), with: .color(theme.accent), lineWidth: 1.2)
        }
        .frame(width: mapW, height: mapH)
        .background(theme.surfaceBackground.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
    }

    // MARK: - Gestures

    private func backgroundDragGesture(center: CGPoint, positions: [String: Point2D], visibleNames: [String]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("conceptCanvas"))
            .onChanged { value in
                if isMarqueeMode {
                    let x = min(value.startLocation.x, value.location.x)
                    let y = min(value.startLocation.y, value.location.y)
                    let w = abs(value.location.x - value.startLocation.x)
                    let h = abs(value.location.y - value.startLocation.y)
                    marqueeRect = CGRect(x: x, y: y, width: w, height: h)
                } else {
                    panDragDelta = value.translation
                }
            }
            .onEnded { value in
                if isMarqueeMode {
                    if let rect = marqueeRect {
                        var picked = Set<String>()
                        for name in visibleNames {
                            let sp = worldToScreen(effectiveWorldPosition(for: name, basePositions: positions), center: center)
                            if rect.contains(sp) {
                                picked.insert(name)
                            }
                        }
                        marqueeSelected = picked
                    }
                    marqueeRect = nil
                } else {
                    pan = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                    panDragDelta = .zero
                    saveCurrentViewport()
                }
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
                saveCurrentViewport()
            }
    }

    private func nodeDragGesture(for name: String, basePositions: [String: Point2D]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("conceptCanvas"))
            .onChanged { value in
                draggingNode = name
                nodeDragTranslation = value.translation
            }
            .onEnded { value in
                let dx = Double(value.translation.width / zoom)
                let dy = Double(value.translation.height / zoom)
                let targets: [String] = (marqueeSelected.contains(name) && marqueeSelected.count > 1)
                    ? Array(marqueeSelected)
                    : [name]
                var moved: [String: Point2D] = [:]
                for n in targets {
                    let base = basePositions[n] ?? Point2D(x: 0, y: 0)
                    let next = Point2D(x: base.x + dx, y: base.y + dy)
                    moved[n] = next
                    forcePositions[n] = next
                }
                draggingNode = nil
                nodeDragTranslation = .zero
                onMoveNodes(moved)
            }
    }

    private func chapterDragGesture(for title: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("conceptCanvas"))
            .onChanged { value in
                draggingChapter = title
                chapterDragTranslation = value.translation
            }
            .onEnded { value in
                let cur = graph.chapterOffsets[title] ?? Point2D(x: 0, y: 0)
                let next = Point2D(
                    x: cur.x + Double(value.translation.width / zoom),
                    y: cur.y + Double(value.translation.height / zoom)
                )
                draggingChapter = nil
                chapterDragTranslation = .zero
                onMoveChapterOffset(title, next)
            }
    }

    private func saveCurrentViewport() {
        onSaveViewport(ConceptViewport(x: Double(pan.width), y: Double(pan.height), zoom: Double(zoom)))
    }

    // MARK: - Position Calculation (4 Layout Modes)

    private func computePositions() -> [String: Point2D] {
        var result: [String: Point2D] = [:]
        guard !names.isEmpty else { return result }

        switch layoutMode {
        case .chapters:
            var cursorY: Double = -Double(max(1, chapterGroups.count) - 1) * 90.0
            for group in chapterGroups {
                let offset = effectiveChapterOffset(for: group.title)
                let cols = max(2, min(4, Int(ceil(sqrt(Double(group.concepts.count))))))
                for (idx, name) in group.concepts.enumerated() {
                    let col = idx % cols
                    let row = idx / cols
                    let baseX = (Double(col) - Double(cols - 1) / 2.0) * 165.0
                    let baseY = cursorY + Double(row) * 74.0
                    result[name] = Point2D(x: baseX + offset.x, y: baseY + offset.y)
                }
                let rows = max(1, Int(ceil(Double(group.concepts.count) / Double(cols))))
                cursorY += Double(rows) * 74.0 + 115.0
            }
            return result

        case .force:
            for (i, name) in names.enumerated() {
                if let pin = graph.forcePins[name] {
                    result[name] = pin
                } else if let fp = forcePositions[name] {
                    result[name] = fp
                } else if let saved = graph.positions[name] {
                    result[name] = saved
                } else {
                    let angle = (2.0 * Double.pi * Double(i)) / Double(names.count) - Double.pi / 2.0
                    let radius = max(110.0, Double(names.count) * 20.0)
                    result[name] = Point2D(x: cos(angle) * radius, y: sin(angle) * radius * 0.78)
                }
            }
            return result

        case .network, .free:
            let count = names.count
            if count <= 10 {
                let radius = count == 1 ? 0.0 : max(115.0, Double(count) * 24.0)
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
                for (i, name) in names.enumerated() {
                    if let saved = graph.positions[name] {
                        result[name] = saved
                    } else {
                        let col = i % cols
                        let row = i / cols
                        result[name] = Point2D(
                            x: (Double(col) - Double(cols - 1) / 2.0) * 160.0,
                            y: (Double(row) - Double(rows - 1) / 2.0) * 84.0
                        )
                    }
                }
            }
            return result
        }
    }

    private func effectiveChapterOffset(for title: String) -> Point2D {
        let base = graph.chapterOffsets[title] ?? Point2D(x: 0, y: 0)
        guard draggingChapter == title else { return base }
        return Point2D(
            x: base.x + Double(chapterDragTranslation.width / zoom),
            y: base.y + Double(chapterDragTranslation.height / zoom)
        )
    }

    private func effectiveWorldPosition(for name: String, basePositions: [String: Point2D]) -> Point2D {
        let base = basePositions[name] ?? Point2D(x: 0, y: 0)
        guard let dragging = draggingNode else { return base }
        let isMoved = (dragging == name) || (marqueeSelected.contains(dragging) && marqueeSelected.contains(name))
        guard isMoved else { return base }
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
}

private struct ConceptNodeChip: View {
    let name: String
    let importance: Int
    let firstPage: Int?
    let isSelected: Bool
    let isPathHighlight: Bool
    let isPinned: Bool
    let isDragging: Bool
    let zoom: CGFloat
    let theme: MudTheme

    var body: some View {
        let clampedLevel = min(max(importance, 1), 3)
        let borderColor: Color = isPathHighlight
            ? Color.orange
            : (isSelected ? theme.accent : (clampedLevel >= 3 ? Color.orange.opacity(0.85) : theme.borderColor))
        let bgColor: Color = isPathHighlight
            ? Color.orange.opacity(0.16)
            : (isSelected ? theme.accentBg : theme.surfaceBackground)

        HStack(spacing: 4) {
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(theme.accent)
            }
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
                .font(.system(size: clampedLevel == 3 ? 13 : 12, weight: (isSelected || isPathHighlight || clampedLevel == 3) ? .semibold : .medium))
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
                .stroke(borderColor, lineWidth: (isSelected || isPathHighlight) ? 2 : 1)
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
                    Button("第 \(firstPage + 1) 页") { onJumpToPage(firstPage) }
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
        .background(isSelected ? theme.accentBg : theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? theme.accent : theme.borderColor, lineWidth: isSelected ? 1.5 : 1))
        .contentShape(Rectangle())
        .onTapGesture { onSelect(name) }
    }
}

// MARK: - Review View (复习模式)

private struct ConceptReviewView: View {
    let names: [String]
    let graph: ConceptGraph
    let chapterGroups: [ConceptChapterGroup]
    let theme: MudTheme
    let onJumpToPage: (Int) -> Void
    let onSetImportance: (String, Int) -> Void

    private enum ReviewOrder: String, CaseIterable {
        case importance = "按重要度"
        case chapter = "按章节顺序"
    }

    @State private var order: ReviewOrder = .importance
    @State private var currentIndex: Int = 0

    private var orderedNames: [String] {
        switch order {
        case .importance:
            return names.sorted { lhs, rhs in
                let li = graph.importance[lhs] ?? 1
                let ri = graph.importance[rhs] ?? 1
                if li != ri { return li > ri }
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
        case .chapter:
            let flat = chapterGroups.flatMap(\.concepts)
            return flat.isEmpty ? names : flat
        }
    }

    var body: some View {
        let items = orderedNames
        let safeIdx = items.isEmpty ? 0 : min(max(currentIndex, 0), items.count - 1)

        VStack(spacing: 12) {
            HStack {
                Picker("复习顺序", selection: $order) {
                    ForEach(ReviewOrder.allCases, id: \.self) { o in
                        Text(o.rawValue).tag(o)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)

                Spacer()

                if !items.isEmpty {
                    Text("\(safeIdx + 1) / \(items.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            if !items.isEmpty {
                let name = items[safeIdx]
                let defs = graph.definitions.filter { $0.name == name }
                let outRels = graph.relations.filter { $0.source == name }
                let inRels = graph.relations.filter { $0.target == name }
                let aliases = graph.aliases.filter { $0.value == name }.map(\.key).sorted()
                let level = min(max(graph.importance[name] ?? 1, 1), 3)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(theme.primaryText)
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach(1...3, id: \.self) { star in
                                    Button {
                                        onSetImportance(name, star)
                                    } label: {
                                        Image(systemName: star <= level ? "star.fill" : "star")
                                            .font(.callout)
                                            .foregroundStyle(star <= level ? Color.orange : theme.secondaryText)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !aliases.isEmpty {
                            Text("别名：\(aliases.joined(separator: "、"))")
                                .font(.caption)
                                .foregroundStyle(theme.secondaryText)
                        }

                        if !defs.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("定义与原文出处 (\(defs.count))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                ForEach(Array(defs.enumerated()), id: \.offset) { _, def in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text("第 \(def.page + 1) 页")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(theme.accentText)
                                            Spacer()
                                            Button("跳页") { onJumpToPage(def.page) }
                                                .font(.caption2)
                                                .buttonStyle(.bordered)
                                                .controlSize(.mini)
                                        }
                                        if !def.quote.isEmpty {
                                            Text(def.quote)
                                                .font(.callout)
                                                .foregroundStyle(theme.primaryText)
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }

                        if !outRels.isEmpty || !inRels.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("关联关系 (\(outRels.count + inRels.count))")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.secondaryText)
                                ForEach(Array(outRels.enumerated()), id: \.offset) { _, rel in
                                    Text("→ [\(rel.label)] \(rel.target)\(rel.reason.isEmpty ? "" : "：\(rel.reason)")")
                                        .font(.caption)
                                        .foregroundStyle(theme.primaryText)
                                }
                                ForEach(Array(inRels.enumerated()), id: \.offset) { _, rel in
                                    Text("← [\(rel.label)] \(rel.source)\(rel.reason.isEmpty ? "" : "：\(rel.reason)")")
                                        .font(.caption)
                                        .foregroundStyle(theme.primaryText)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.surfaceBackground, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.borderColor))
                    .padding(.horizontal, 12)
                }

                HStack(spacing: 12) {
                    Button {
                        currentIndex = max(0, safeIdx - 1)
                    } label: {
                        Label("上一条", systemImage: "chevron.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(safeIdx <= 0)

                    Button {
                        currentIndex = min(items.count - 1, safeIdx + 1)
                    } label: {
                        Label("下一条", systemImage: "chevron.forward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(safeIdx >= items.count - 1)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(theme.canvasBackground)
    }
}

// MARK: - 5-Tab Detail Drawer with In-Place Editing

private struct ConceptDetailDrawer: View {
    @EnvironmentObject private var appState: AppState

    let conceptName: String
    let document: LibraryDoc
    let engine: PdfEngine?
    let graph: ConceptGraph
    let allConceptNames: [String]
    let theme: MudTheme

    let onJumpToPage: (Int) -> Void
    let onSelectConcept: (String) -> Void
    let onSetImportance: (Int) -> Void
    let onRename: (String) -> Void
    let onAddAlias: (String) -> Void
    let onRemoveAlias: (String) -> Void
    let onUpdateQuote: (ConceptDefinition, String) -> Void
    let onDeleteDefinition: (ConceptDefinition) -> Void
    let onEditRelation: (ConceptRelation) -> Void
    let onSwapRelation: (ConceptRelation) -> Void
    let onDeleteRelation: (ConceptRelation) -> Void
    let onRequestMerge: () -> Void
    let onRequestDelete: () -> Void
    let onOpenChatThread: ((String) -> Void)?
    let onOpenNote: ((String) -> Void)?
    let onClose: () -> Void

    private enum DetailTab: String, CaseIterable {
        case source = "原文"
        case relations = "关系"
        case citations = "引用"
        case chats = "对话"
        case notes = "笔记"
    }

    @State private var tab: DetailTab = .source
    @State private var isEditingName: Bool = false
    @State private var draftName: String = ""
    @State private var newAliasText: String = ""
    @State private var editingQuoteDefId: String?
    @State private var draftQuote: String = ""
    @State private var citationHits: [(pageIndex: Int, snippet: String)] = []
    @State private var citationsScannedFor: String = ""

    var body: some View {
        let defs = graph.definitions.filter { $0.name == conceptName }
        let outRels = graph.relations.filter { $0.source == conceptName }
        let inRels = graph.relations.filter { $0.target == conceptName }
        let aliases = graph.aliases.filter { $0.value == conceptName }.map(\.key).sorted()
        let level = min(max(graph.importance[conceptName] ?? 1, 1), 3)

        VStack(alignment: .leading, spacing: 8) {
            // 标题行 + 就地重命名 + 星级 + 操作
            HStack(spacing: 6) {
                if isEditingName {
                    TextField("新名称", text: $draftName)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline)
                        .onSubmit { commitRename() }
                    Button("保存") { commitRename() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    Button("取消") { isEditingName = false }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                } else {
                    Text(conceptName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Button {
                        draftName = conceptName
                        isEditingName = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("重命名")
                }

                HStack(spacing: 2) {
                    ForEach(1...3, id: \.self) { star in
                        Button { onSetImportance(star) } label: {
                            Image(systemName: star <= level ? "star.fill" : "star")
                                .font(.caption)
                                .foregroundStyle(star <= level ? Color.orange : theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                if allConceptNames.count > 1 {
                    Button { onRequestMerge() } label: {
                        Label("合并", systemImage: "arrow.triangle.merge").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button(role: .destructive) { onRequestDelete() } label: {
                    Image(systemName: "trash").font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.caption).foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
            }

            // 别名就地管理行
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(aliases, id: \.self) { alias in
                        HStack(spacing: 3) {
                            Text(alias)
                                .font(.caption2)
                            Button {
                                onRemoveAlias(alias)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(theme.elevatedBackground, in: Capsule())
                        .foregroundStyle(theme.secondaryText)
                    }

                    HStack(spacing: 3) {
                        TextField("+ 别名", text: $newAliasText)
                            .textFieldStyle(.plain)
                            .font(.caption2)
                            .frame(width: 68)
                            .onSubmit { commitAlias() }
                        if !newAliasText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button("加") { commitAlias() }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.plain)
                                .foregroundStyle(theme.accentText)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.elevatedBackground, in: Capsule())
                    .overlay(Capsule().stroke(theme.borderColor))
                }
            }

            // 5-Tab 分段栏
            Picker("详情标签", selection: $tab) {
                ForEach(DetailTab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            // Tab 内容区
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    switch tab {
                    case .source:
                        sourceTabContent(defs: defs)
                    case .relations:
                        relationsTabContent(outRels: outRels, inRels: inRels)
                    case .citations:
                        citationsTabContent(aliases: aliases)
                    case .chats:
                        chatsTabContent(aliases: aliases)
                    case .notes:
                        notesTabContent(aliases: aliases)
                    }
                }
            }
            .frame(maxHeight: 220)
        }
        .padding(12)
        .background(theme.surfaceBackground)
        .onChange(of: conceptName) { _, _ in
            isEditingName = false
            editingQuoteDefId = nil
            citationsScannedFor = ""
            citationHits = []
        }
    }

    @ViewBuilder
    private func sourceTabContent(defs: [ConceptDefinition]) -> some View {
        if defs.isEmpty {
            Text("暂无定义或提及出处。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        } else {
            ForEach(Array(defs.enumerated()), id: \.offset) { _, def in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Button("第 \(def.page + 1) 页") { onJumpToPage(def.page) }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.accentText)
                            .buttonStyle(.plain)
                        if def.mention {
                            Text("提及")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(theme.borderColor, in: Capsule())
                                .foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Button {
                            editingQuoteDefId = def.id
                            draftQuote = def.quote
                        } label: {
                            Image(systemName: "pencil").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.secondaryText)

                        Button(role: .destructive) {
                            onDeleteDefinition(def)
                        } label: {
                            Image(systemName: "trash").font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.danger)
                    }

                    if editingQuoteDefId == def.id {
                        TextField("编辑出处引文", text: $draftQuote, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .lineLimit(2...5)
                        HStack {
                            Button("保存") {
                                onUpdateQuote(def, draftQuote.trimmingCharacters(in: .whitespacesAndNewlines))
                                editingQuoteDefId = nil
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                            Button("取消") { editingQuoteDefId = nil }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    } else if !def.quote.isEmpty {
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
        }
    }

    @ViewBuilder
    private func relationsTabContent(outRels: [ConceptRelation], inRels: [ConceptRelation]) -> some View {
        if outRels.isEmpty && inRels.isEmpty {
            Text("暂无关联关系。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        } else {
            ForEach(Array(outRels.enumerated()), id: \.offset) { _, rel in
                relationCard(rel: rel, direction: "→", peer: rel.target)
            }
            ForEach(Array(inRels.enumerated()), id: \.offset) { _, rel in
                relationCard(rel: rel, direction: "←", peer: rel.source)
            }
        }
    }

    private func relationCard(rel: ConceptRelation, direction: String, peer: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    onSelectConcept(peer)
                } label: {
                    HStack(spacing: 5) {
                        Text(direction).font(.caption.weight(.bold)).foregroundStyle(theme.accentText)
                        Text(rel.label)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(theme.accentBg, in: Capsule())
                            .foregroundStyle(theme.accentText)
                        Text(peer).font(.caption.weight(.semibold)).foregroundStyle(theme.primaryText)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Button { onEditRelation(rel) } label: {
                    Image(systemName: "pencil").font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.secondaryText)

                Button { onSwapRelation(rel) } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.secondaryText)
                .help("反转方向")

                Button(role: .destructive) { onDeleteRelation(rel) } label: {
                    Image(systemName: "trash").font(.caption2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.danger)
            }
            if !rel.reason.isEmpty {
                Text(rel.reason)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderColor))
    }

    @ViewBuilder
    private func citationsTabContent(aliases: [String]) -> some View {
        if citationsScannedFor != conceptName {
            Button {
                scanCitations(aliases: aliases)
            } label: {
                Label("扫描全书引用页码", systemImage: "doc.text.magnifyingglass")
                    .font(.caption)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        } else if citationHits.isEmpty {
            Text("全书未扫描到包含「\(conceptName)」的页面。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        } else {
            ForEach(Array(citationHits.enumerated()), id: \.offset) { _, hit in
                Button {
                    onJumpToPage(hit.pageIndex)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("第 \(hit.pageIndex + 1) 页")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.accentText)
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(theme.accentText)
                        }
                        if !hit.snippet.isEmpty {
                            Text(hit.snippet)
                                .font(.caption)
                                .foregroundStyle(theme.primaryText)
                                .lineLimit(2)
                        }
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func chatsTabContent(aliases: [String]) -> some View {
        let keywords = ([conceptName] + aliases).map { $0.lowercased() }.filter { !$0.isEmpty }
        let matched = appState.workspaceRepo.listChatThreads(sha256: document.sha256).filter { thread in
            let titleL = thread.title.lowercased()
            let quoteL = thread.anchorQuote.lowercased()
            if keywords.contains(where: { titleL.contains($0) || quoteL.contains($0) }) { return true }
            let msgs = appState.workspaceRepo.listChatMessages(threadId: thread.id)
            return msgs.contains { msg in
                msg.parts.contains { p in
                    let t = p.text.lowercased()
                    return keywords.contains { t.contains($0) }
                }
            }
        }
        if matched.isEmpty {
            Text("当前文档暂无提及该名词的对话。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        } else {
            ForEach(matched) { thread in
                Button {
                    if let onOpenChatThread {
                        onOpenChatThread(thread.id)
                    } else {
                        onJumpToPage(thread.pageIndex)
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(thread.title.isEmpty ? "未命名对话" : thread.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                                .lineLimit(1)
                            Text("第 \(thread.pageIndex + 1) 页")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.caption)
                            .foregroundStyle(theme.accentText)
                    }
                    .padding(7)
                    .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func notesTabContent(aliases: [String]) -> some View {
        let keywords = ([conceptName] + aliases).map { $0.lowercased() }.filter { !$0.isEmpty }
        let matched = appState.workspaceRepo.listNotes().filter { note in
            let tl = note.title.lowercased()
            let bl = note.contentMd.lowercased()
            return keywords.contains { tl.contains($0) || bl.contains($0) }
        }
        if matched.isEmpty {
            Text("暂无提及该名词的笔记。")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
        } else {
            ForEach(matched) { note in
                Button {
                    if let onOpenNote {
                        onOpenNote(note.id)
                    } else {
                        UIPasteboard.general.string = note.contentMd
                        appState.showToast("已复制笔记「\(note.title)」内容")
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(note.title.isEmpty ? "未命名笔记" : note.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.primaryText)
                                .lineLimit(1)
                            Text(note.contentMd.prefix(80))
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryText)
                                .lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "note.text")
                            .font(.caption)
                            .foregroundStyle(theme.accentText)
                    }
                    .padding(7)
                    .background(theme.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func commitRename() {
        let clean = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingName = false
        guard !clean.isEmpty, clean != conceptName else { return }
        onRename(clean)
    }

    private func commitAlias() {
        let clean = newAliasText.trimmingCharacters(in: .whitespacesAndNewlines)
        newAliasText = ""
        guard !clean.isEmpty, clean != conceptName else { return }
        onAddAlias(clean)
    }

    private func scanCitations(aliases: [String]) {
        let terms = ([conceptName] + aliases).filter { !$0.isEmpty }
        var seenPages = Set<Int>()
        var hits: [(pageIndex: Int, snippet: String)] = []

        for term in terms {
            if let pdfHits = engine?.searchText(term, maxHits: 80) {
                for h in pdfHits {
                    if seenPages.insert(h.pageIndex).inserted {
                        hits.append((h.pageIndex, h.snippet))
                    }
                }
            }
            let ocrHits = appState.readerRepo.searchOcrLayouts(sha256: document.sha256, query: term)
            for h in ocrHits {
                if seenPages.insert(h.pageIndex).inserted {
                    hits.append((h.pageIndex, h.snippet))
                }
            }
        }
        citationHits = hits.sorted { $0.pageIndex < $1.pageIndex }
        citationsScannedFor = conceptName
    }
}

// MARK: - Batch Extract Scope Sheet

private struct ConceptExtractScopeSheet: View {
    @Environment(\.dismiss) private var dismiss

    let currentPage: Int
    let pageCount: Int
    let currentChapterTitle: String?
    let currentChapterPages: [Int]?
    let onExtractPages: (String, [Int]) -> Void

    private enum ScopeKind: String, CaseIterable {
        case currentPage = "当前页"
        case pageRange = "页码范围"
        case currentChapter = "当前章"
    }

    @State private var scopeKind: ScopeKind = .currentPage
    @State private var rangeText: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("提取范围") {
                    Picker("方式", selection: $scopeKind) {
                        Text("当前页（第 \(currentPage + 1) 页）").tag(ScopeKind.currentPage)
                        Text("页码范围").tag(ScopeKind.pageRange)
                        if let chTitle = currentChapterTitle {
                            Text("当前章：\(chTitle)").tag(ScopeKind.currentChapter)
                        }
                    }
                    .pickerStyle(.inline)
                }

                if scopeKind == .pageRange {
                    Section("输入 1-based 页码范围（共 \(pageCount) 页，单次最多 15 页）") {
                        TextField("例如：1-5 或 2, 4-6", text: $rangeText)
                            .keyboardType(.numbersAndPunctuation)
                    }
                }
            }
            .navigationTitle("提取名词与关系")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始提取") {
                        switch scopeKind {
                        case .currentPage:
                            onExtractPages("第 \(currentPage + 1) 页", [currentPage])
                        case .pageRange:
                            let pages = ConceptGraphAlgorithms.parsePageRange(rangeText, maxPageCount: pageCount)
                            if !pages.isEmpty {
                                onExtractPages("第 \(rangeText) 页", pages)
                            }
                        case .currentChapter:
                            if let title = currentChapterTitle, let pages = currentChapterPages, !pages.isEmpty {
                                onExtractPages("章节「\(title)」", pages)
                            }
                        }
                    }
                    .disabled(scopeKind == .pageRange && ConceptGraphAlgorithms.parsePageRange(rangeText, maxPageCount: pageCount).isEmpty)
                }
            }
        }
        .onAppear {
            let start = currentPage + 1
            let end = min(pageCount, start + 2)
            rangeText = start == end ? "\(start)" : "\(start)-\(end)"
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Edit Relation Sheet (含交换方向)

private struct EditRelationSheet: View {
    @Environment(\.dismiss) private var dismiss

    let relation: ConceptRelation
    let onSave: (String, String, String, String) -> Void
    let onDelete: () -> Void

    @State private var source: String
    @State private var target: String
    @State private var label: String
    @State private var reason: String

    private let presets = ["包含", "依赖", "推导", "对比", "等价", "相关"]

    init(
        relation: ConceptRelation,
        onSave: @escaping (String, String, String, String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.relation = relation
        self.onSave = onSave
        self.onDelete = onDelete
        _source = State(initialValue: relation.source)
        _target = State(initialValue: relation.target)
        _label = State(initialValue: relation.label)
        _reason = State(initialValue: relation.reason)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("方向与端点") {
                    HStack {
                        Text(source)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(target)
                            .font(.subheadline.weight(.semibold))
                    }
                    Button {
                        let tmp = source
                        source = target
                        target = tmp
                    } label: {
                        Label("交换方向", systemImage: "arrow.left.arrow.right")
                    }
                }

                Section("关系标签与依据") {
                    TextField("关系标签", text: $label)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(presets, id: \.self) { p in
                                Button(p) { label = p }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }
                    TextField("关系理由（可选）", text: $reason, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section {
                    Button("删除这条关系", role: .destructive) {
                        onDelete()
                    }
                }
            }
            .navigationTitle("编辑关系")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(source, target, label, reason)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Extract Preview Sheet

private struct ConceptExtractPreviewSheet: View {
    @EnvironmentObject private var appState: AppState

    let titleLabel: String
    let extracted: ExtractedConceptsResult
    let onConfirm: ([ConceptDefinition], [ConceptRelation]) -> Void
    let onCancel: () -> Void

    @State private var selectedDefIndices: Set<Int>
    @State private var selectedRelIndices: Set<Int>

    init(
        titleLabel: String,
        extracted: ExtractedConceptsResult,
        onConfirm: @escaping ([ConceptDefinition], [ConceptRelation]) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.titleLabel = titleLabel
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
                                        HStack {
                                            Text(def.name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(appState.theme.primaryText)
                                            Spacer()
                                            Text("P.\(def.page + 1)")
                                                .font(.caption2)
                                                .foregroundStyle(appState.theme.secondaryText)
                                        }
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
            .navigationTitle("\(titleLabel)提取审核")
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
                                    Button(preset) { labelText = preset }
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
                    Button("保存") { submit() }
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
