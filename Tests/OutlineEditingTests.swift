import XCTest
@testable import Mud

final class OutlineEditingTests: XCTestCase {
    func testNestedEditRetainsDesktopMetadataAndOriginalTree() throws {
        let original = ReaderRepo.parseOutlineNodes(#"[{"title":"上","page":0,"down":[{"title":"旧名","page":2,"y":42,"image":{"id":"img"}}]}]"#)
        var nodes = original
        let leaf = try XCTUnwrap(nodes.first?.children.first)
        let edit = OutlineEdit(node: leaf, setID: nil, addChild: false)
        XCTAssertTrue(edit.apply(to: &nodes, title: "新名", page: 2))
        XCTAssertEqual(nodes.first?.children.first?.y, 42)
        XCTAssertTrue(edit.apply(to: &nodes, title: "新名", page: 4))
        let child = OutlineEdit(node: leaf, setID: nil, addChild: true)
        XCTAssertTrue(child.apply(to: &nodes, title: "子节", page: 5))
        let saved = ReaderRepo.parseOutlineNodes(ReaderRepo.encodeOutlineNodes(nodes))
        let updated = try XCTUnwrap(saved.first?.children.first)
        XCTAssertEqual(updated.title, "新名")
        XCTAssertEqual(updated.page, 4)
        XCTAssertNil(updated.y)
        XCTAssertTrue(updated.open)
        XCTAssertEqual(updated.children.first?.page, 5)
        XCTAssertEqual((MudJSON.parseDict(updated.extraJSON)?["image"] as? [String: String])?["id"], "img")
        XCTAssertEqual(original.first?.children.first?.title, "旧名")
    }
}
