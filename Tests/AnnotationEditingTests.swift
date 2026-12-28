import XCTest
@testable import Mud

final class AnnotationEditingTests: XCTestCase {
    func testOnlyOriginalPlainAnnotationCanBeEdited() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try MudDatabase(dbURL: dir.appendingPathComponent("annots.db"))
        defer { db.close() }
        let repo = ReaderRepo(db: db)
        let mark = repo.insertAnnotation(StoredAnnot(
            id: 0, sha256: "test", pageIndex: 2, type: "Highlight",
            quads: [.fromRect(x0: 1, y0: 2, x1: 50, y1: 14)], colorRgb: nil,
            opacity: nil, colorId: nil, squareStyle: nil, contents: "原文", createdAt: 1
        ))
        XCTAssertNil(try repo.editContents(of: mark, to: "mud-img://image"))
        let updated = try XCTUnwrap(repo.editContents(of: mark, to: "新注释"))
        XCTAssertNil(try repo.editContents(of: mark, to: "过期修改"))
        XCTAssertEqual(repo.loadAnnotations(sha256: "test"), [updated])
        var link = mark
        link.contents = "mud-chat://target"
        XCTAssertFalse(link.canEditContents)
    }
}
