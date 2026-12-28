import XCTest
@testable import Mud

final class PageLayoutTests: XCTestCase {
    func testColumnsNestedHitAndFullBlockSelection() throws {
        let blocks = PageLayout.blocks([
            .init(text: "左一", rect: RectPt(x: 10, y: 10, w: 80, h: 10)),
            .init(text: "右栏", rect: RectPt(x: 120, y: 10, w: 60, h: 10)),
            .init(text: "左二", rect: RectPt(x: 10, y: 24, w: 70, h: 10))
        ])
        XCTAssertEqual(blocks.count, 2)
        let outer = LayoutBlock(index: 3, category: "image", bbox: RectPt(x: 0, y: 0, w: 200, h: 100), text: "", lineBboxes: [])
        let hit = try XCTUnwrap(LayoutBlock.hit([outer] + blocks, at: Point2D(x: 40, y: 22)))
        let selected = hit.selection(page: 3)
        XCTAssertEqual(selected.pageIndex, 3)
        XCTAssertEqual(selected.text, "左一\n左二")
        XCTAssertEqual(selected.quads.count, 2)
        XCTAssertEqual(selected.boundingRect.h, 24)
        XCTAssertTrue(selected.isLayoutBlock)
        XCTAssertNil(LayoutBlock.hit(blocks, at: Point2D(x: 110, y: 15)))
        XCTAssertEqual(outer.selection(page: 0).quads.first?.rect, outer.bbox)
    }

    func testLocalRecognitionDoesNotOverwriteExistingLayout() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try MudDatabase(dbURL: dir.appendingPathComponent("layout.db"))
        defer { db.close() }
        let repo = ReaderRepo(db: db)
        let box = RectPt(x: 10, y: 20, w: 30, h: 10)
        for text in ["保留原文", "新结果"] {
            let blocks = PageLayout.blocks([.init(text: text, rect: box)])
            let saved = try repo.cacheLocalLayout(blocks, sha256: "doc", page: 2)
            XCTAssertEqual(saved.first?.text, "保留原文")
            XCTAssertEqual(saved.first?.lineBboxes, [box])
        }
        XCTAssertEqual(repo.loadOcrPageText(sha256: "doc", pageIndex: 2)?.lines.first?.text, "保留原文")
    }
}
