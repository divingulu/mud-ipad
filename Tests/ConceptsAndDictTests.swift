import CoreGraphics
import Foundation
import XCTest
@testable import Mud

final class ConceptsAndDictTests: XCTestCase {

    // MARK: - Concept Graph Algorithms & 5-Table Persistence

    func testConceptSubgraphFilterAndShortestDirectedPath() {
        let names = ["A", "B", "C", "D", "E"]
        let rels = [
            ConceptRelation(source: "A", target: "B", label: "推导", reason: ""),
            ConceptRelation(source: "B", target: "C", label: "依赖", reason: ""),
            ConceptRelation(source: "C", target: "D", label: "包含", reason: ""),
            ConceptRelation(source: "E", target: "B", label: "相关", reason: ""),
        ]

        XCTAssertEqual(
            ConceptGraphAlgorithms.subgraphNodes(focus: "B", filter: .all, relations: rels, allNames: names),
            Set(names)
        )
        XCTAssertEqual(
            ConceptGraphAlgorithms.subgraphNodes(focus: "B", filter: .neighbors, relations: rels, allNames: names),
            Set(["A", "B", "C", "E"])
        )
        XCTAssertEqual(
            ConceptGraphAlgorithms.subgraphNodes(focus: "B", filter: .upstream, relations: rels, allNames: names),
            Set(["A", "B", "E"])
        )
        XCTAssertEqual(
            ConceptGraphAlgorithms.subgraphNodes(focus: "B", filter: .downstream, relations: rels, allNames: names),
            Set(["B", "C", "D"])
        )

        XCTAssertEqual(
            ConceptGraphAlgorithms.shortestDirectedPath(from: "A", to: "D", relations: rels),
            ["A", "B", "C", "D"]
        )
        XCTAssertNil(
            ConceptGraphAlgorithms.shortestDirectedPath(from: "D", to: "A", relations: rels)
        )
    }

    func testForceLayoutRespectsPinsAndSeparatesNodes() {
        let names = ["A", "B", "C"]
        let rels = [
            ConceptRelation(source: "A", target: "B", label: "推导", reason: ""),
            ConceptRelation(source: "B", target: "C", label: "推导", reason: ""),
        ]
        let initial: [String: Point2D] = [
            "A": Point2D(x: 0, y: 0),
            "B": Point2D(x: 1, y: 0),
            "C": Point2D(x: 2, y: 0),
        ]
        let pinned: [String: Point2D] = [
            "A": Point2D(x: 0, y: 0),
        ]
        let next = ConceptGraphAlgorithms.forceStep(
            names: names,
            relations: rels,
            positions: initial,
            pinned: pinned,
            iterations: 8
        )

        XCTAssertEqual(next["A"], Point2D(x: 0, y: 0))
        let distAB = hypot((next["B"]?.x ?? 0) - 0, (next["B"]?.y ?? 0) - 0)
        XCTAssertGreaterThan(distAB, 10.0)
    }

    func testEdgeOffsetHitTestingAndPageRangeParsing() {
        let r1 = ConceptRelation(source: "A", target: "B", label: "推导", reason: "")
        let r2 = ConceptRelation(source: "B", target: "A", label: "反向", reason: "")
        let off = ConceptGraphAlgorithms.edgeCurveOffset(rel: r1, in: [r1, r2], zoom: 1.0)
        XCTAssertGreaterThan(abs(off), 10.0)

        let d = ConceptGraphAlgorithms.distancePointToSegment(
            point: CGPoint(x: 50, y: 5),
            a: CGPoint(x: 0, y: 0),
            b: CGPoint(x: 100, y: 0)
        )
        XCTAssertEqual(d, 5.0, accuracy: 0.01)

        let pages = ConceptGraphAlgorithms.parsePageRange("1-3, 5, 2-4", maxPageCount: 10)
        XCTAssertEqual(pages, [0, 1, 2, 3, 4])
    }

    func testConceptFiveLayoutTablesAndInPlaceEdits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try MudDatabase(dbURL: dir.appendingPathComponent("concepts.db"))
        defer { db.close() }
        let repo = WorkspaceRepo(db: db)
        let sha = "doc-sha-1"

        // 1. 4 种布局模式映射与持久化（force -> mode='network', network_force=1）
        let vp = ConceptViewport(x: 120, y: -45, zoom: 1.25)
        repo.saveConceptLayout(
            sha256: sha,
            mode: ConceptLayoutMode.force.dbMode,
            networkForce: ConceptLayoutMode.force.dbNetworkForce,
            viewport: vp
        )

        // 2. 其他 4 张布局表写入
        ConceptPersistence.savePositions(db: db, sha256: sha, positions: ["向量": Point2D(x: 10, y: 20)])
        ConceptPersistence.saveChapterOffset(db: db, sha256: sha, title: "第一章", offset: Point2D(x: 30, y: 40))
        ConceptPersistence.setChapterCollapsed(db: db, sha256: sha, title: "第一章", collapsed: true)
        ConceptPersistence.setForcePin(db: db, sha256: sha, name: "向量", point: Point2D(x: 10, y: 20))

        // 3. 定义、关系、别名与就地编辑
        let def = ConceptDefinition(name: "向量", page: 0, rects: [], quote: "原始定义", mention: false)
        let rel = ConceptRelation(source: "向量", target: "矩阵", label: "组成", reason: "线性代数")
        repo.upsertConceptDefinition(sha256: sha, def: def)
        repo.upsertConceptRelation(sha256: sha, rel: rel)
        ConceptPersistence.addAlias(db: db, sha256: sha, alias: "Vector", forName: "向量")
        ConceptPersistence.updateDefinitionQuote(db: db, sha256: sha, def: def, newQuote: "更新后的定义")
        ConceptPersistence.updateRelation(
            db: db,
            sha256: sha,
            oldRel: rel,
            newSource: "矩阵",
            newTarget: "向量",
            newLabel: "包含",
            newReason: "交换方向"
        )

        let loaded = repo.loadConceptGraph(sha256: sha)
        XCTAssertEqual(ConceptLayoutMode.from(dbMode: loaded.mode, networkForce: loaded.networkForce), .force)
        XCTAssertEqual(loaded.viewport, vp)
        XCTAssertEqual(loaded.positions["向量"], Point2D(x: 10, y: 20))
        XCTAssertEqual(loaded.chapterOffsets["第一章"], Point2D(x: 30, y: 40))
        XCTAssertTrue(loaded.collapsedChapters.contains("第一章"))
        XCTAssertEqual(loaded.forcePins["向量"], Point2D(x: 10, y: 20))
        XCTAssertEqual(loaded.aliases["Vector"], "向量")
        XCTAssertEqual(loaded.definitions.first?.quote, "更新后的定义")
        XCTAssertEqual(loaded.relations.first?.source, "矩阵")
        XCTAssertEqual(loaded.relations.first?.target, "向量")

        // 4. 重命名与清空图钉
        ConceptPersistence.renameConcept(db: db, sha256: sha, oldName: "向量", newName: "矢量")
        ConceptPersistence.clearAllForcePins(db: db, sha256: sha)
        let afterRename = repo.loadConceptGraph(sha256: sha)
        XCTAssertEqual(afterRename.definitions.first?.name, "矢量")
        XCTAssertEqual(afterRename.relations.first?.target, "矢量")
        XCTAssertEqual(afterRename.aliases["Vector"], "矢量")
        XCTAssertTrue(afterRename.forcePins.isEmpty)
    }

    // MARK: - Native openZIM Reader & DictController

    func testZimReaderOpenSearchRedirectAndVersionTagging() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldZimURL = dir.appendingPathComponent("wiki_zh_2024-06.zim")
        let newZimURL = dir.appendingPathComponent("wiki_zh_2025-08.zim")
        let badZimURL = dir.appendingPathComponent("broken.zim")

        try buildMinimalZimFile(at: oldZimURL, title: "中文维基", date: "2024-06")
        try buildMinimalZimFile(at: newZimURL, title: "中文维基", date: "2025-08")
        try Data("not-a-zim".utf8).write(to: badZimURL)

        let reader = try ZimReader.open(fileURL: newZimURL)
        XCTAssertEqual(reader.majorVersion, 6)
        XCTAssertEqual(reader.entryCount, 4)
        let meta = reader.readMetadata()
        XCTAssertEqual(meta.title, "中文维基")
        XCTAssertEqual(meta.date, "2025-08")

        let titleHits = reader.searchTitle(variants: ZimReader.caseVariants(for: "tensor"), limit: 10)
        XCTAssertFalse(titleHits.isEmpty)
        XCTAssertEqual(titleHits.first?.title, "Tensor")

        // 重定向条目自动跟踪到目标正文
        let redirected = try reader.readContent(rawPath: "C/TensorAlias")
        let html = String(data: redirected.data, encoding: .utf8) ?? ""
        XCTAssertTrue(html.contains("Multilinear"))

        // 全文搜索
        let fullHits = reader.searchFullText(query: "multilinear", limit: 10)
        XCTAssertEqual(fullHits.first?.title, "Tensor")

        // DictController 自动扫描、识别同系列新旧版本、记录失败文件、跨词典合并
        let controller = DictController(dictDir: dir)
        controller.reloadCatalog()
        XCTAssertEqual(controller.sources.count, 2)
        XCTAssertEqual(controller.failedFiles.count, 1)
        XCTAssertEqual(controller.failedFiles.first?.filename, "broken.zim")

        let newBook = controller.sources.first { $0.id == "wiki_zh_2025-08.zim" }
        let oldBook = controller.sources.first { $0.id == "wiki_zh_2024-06.zim" }
        XCTAssertEqual(newBook?.isLatest, true)
        XCTAssertEqual(oldBook?.isLatest, false)

        let grouped = controller.searchGrouped(query: "tensor", scope: .zim, mode: .title, limit: 10)
        XCTAssertEqual(grouped.first?.headword, "Tensor")
        XCTAssertEqual(grouped.first?.entries.count, 2)
        XCTAssertEqual(grouped.first?.entries.first?.isLatest, true)
    }

    func testZimHrefResolutionAndHtmlStrip() {
        XCTAssertEqual(
            ZimReader.resolveHref(basePath: "C/wiki/Tensor.html", href: "../img/a.png"),
            "C/img/a.png"
        )
        XCTAssertEqual(
            DictHTMLBuilder.stripHTML("<div><p>Hello &amp; <b>World</b></p></div>"),
            "Hello & World"
        )
    }

    // MARK: - Minimal Uncompressed ZIM v6 Fixture Builder

    private func buildMinimalZimFile(at url: URL, title: String, date: String) throws {
        // 4 个按 (namespace, url) 排序的条目：
        // 0: C/Tensor       (article, cluster 0, blob 0, mime 0 = text/html)
        // 1: C/TensorAlias  (redirect -> 0)
        // 2: M/Date         (article, cluster 0, blob 1, mime 1 = text/plain)
        // 3: M/Title        (article, cluster 0, blob 2, mime 1 = text/plain)
        let htmlBlob = Data("<html><body><h1>Tensor</h1><p>Multilinear algebraic object.</p></body></html>".utf8)
        let dateBlob = Data(date.utf8)
        let titleBlob = Data(title.utf8)

        // 构造未压缩 Cluster 0: info(1B=0x01) + 4 个 uint32 偏移 + 3 个 blob
        var cluster = Data([0x01])
        let off0: UInt32 = 16
        let off1: UInt32 = off0 + UInt32(htmlBlob.count)
        let off2: UInt32 = off1 + UInt32(dateBlob.count)
        let off3: UInt32 = off2 + UInt32(titleBlob.count)
        for o in [off0, off1, off2, off3] { appendU32LE(&cluster, o) }
        cluster.append(htmlBlob)
        cluster.append(dateBlob)
        cluster.append(titleBlob)

        // MIME 表
        var mimeSection = Data()
        mimeSection.append(contentsOf: "text/html".utf8); mimeSection.append(0)
        mimeSection.append(contentsOf: "text/plain".utf8); mimeSection.append(0)
        mimeSection.append(0)

        // 目录条目
        func makeArticleEntry(mime: UInt16, ns: UInt8, cluster: UInt32, blob: UInt32, url: String, title: String) -> Data {
            var d = Data()
            appendU16LE(&d, mime)
            d.append(0) // paramLen
            d.append(ns)
            appendU32LE(&d, 0) // revision
            appendU32LE(&d, cluster)
            appendU32LE(&d, blob)
            d.append(contentsOf: url.utf8); d.append(0)
            d.append(contentsOf: title.utf8); d.append(0)
            return d
        }
        func makeRedirectEntry(ns: UInt8, targetIdx: UInt32, url: String, title: String) -> Data {
            var d = Data()
            appendU16LE(&d, 0xFFFF)
            d.append(0)
            d.append(ns)
            appendU32LE(&d, 0)
            appendU32LE(&d, targetIdx)
            d.append(contentsOf: url.utf8); d.append(0)
            d.append(contentsOf: title.utf8); d.append(0)
            return d
        }

        let entries: [Data] = [
            makeArticleEntry(mime: 0, ns: UInt8(ascii: "C"), cluster: 0, blob: 0, url: "Tensor", title: "Tensor"),
            makeRedirectEntry(ns: UInt8(ascii: "C"), targetIdx: 0, url: "TensorAlias", title: "TensorAlias"),
            makeArticleEntry(mime: 1, ns: UInt8(ascii: "M"), cluster: 0, blob: 1, url: "Date", title: ""),
            makeArticleEntry(mime: 1, ns: UInt8(ascii: "M"), cluster: 0, blob: 2, url: "Title", title: ""),
        ]

        let mimeListPos: UInt64 = 80
        let urlPtrPos: UInt64 = mimeListPos + UInt64(mimeSection.count)
        let titlePtrPos: UInt64 = urlPtrPos + UInt64(entries.count * 8)
        let entriesStart: UInt64 = titlePtrPos + UInt64(entries.count * 4)

        var entryOffsets: [UInt64] = []
        var curOff = entriesStart
        for e in entries {
            entryOffsets.append(curOff)
            curOff += UInt64(e.count)
        }
        let clusterPtrPos: UInt64 = curOff
        let cluster0Pos: UInt64 = clusterPtrPos + 8

        // 80 字节头
        var file = Data(repeating: 0, count: 80)
        writeU32LE(&file, 0, ZimReader.magic)
        writeU16LE(&file, 4, 6) // major
        writeU16LE(&file, 6, 0) // minor
        writeU32LE(&file, 24, UInt32(entries.count))
        writeU32LE(&file, 28, 1) // clusterCount
        writeU64LE(&file, 32, urlPtrPos)
        writeU64LE(&file, 40, titlePtrPos)
        writeU64LE(&file, 48, clusterPtrPos)
        writeU64LE(&file, 56, mimeListPos)

        file.append(mimeSection)
        for off in entryOffsets { appendU64LE(&file, off) }
        for i in 0..<entries.count { appendU32LE(&file, UInt32(i)) }
        for e in entries { file.append(e) }
        appendU64LE(&file, cluster0Pos)
        file.append(cluster)

        try file.write(to: url)
    }

    private func appendU16LE(_ data: inout Data, _ v: UInt16) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
    }

    private func appendU32LE(_ data: inout Data, _ v: UInt32) {
        for i in 0..<4 { data.append(UInt8((v >> (i * 8)) & 0xFF)) }
    }

    private func appendU64LE(_ data: inout Data, _ v: UInt64) {
        for i in 0..<8 { data.append(UInt8((v >> (i * 8)) & 0xFF)) }
    }

    private func writeU16LE(_ data: inout Data, _ offset: Int, _ v: UInt16) {
        data[offset] = UInt8(v & 0xFF)
        data[offset + 1] = UInt8((v >> 8) & 0xFF)
    }

    private func writeU32LE(_ data: inout Data, _ offset: Int, _ v: UInt32) {
        for i in 0..<4 { data[offset + i] = UInt8((v >> (i * 8)) & 0xFF) }
    }

    private func writeU64LE(_ data: inout Data, _ offset: Int, _ v: UInt64) {
        for i in 0..<8 { data[offset + i] = UInt8((v >> (i * 8)) & 0xFF) }
    }
}
