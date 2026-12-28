import XCTest
@testable import Mud

final class ReaderZoomTests: XCTestCase {
    @MainActor
    func testLockFreezesFitAndManualZoomUntilUnlocked() async {
        let doc = LibraryDoc(src: "test.pdf", sha256: "test", title: "test",
                             fileURL: URL(fileURLWithPath: "/test.pdf"), size: 0, mtimeMs: 0,
                             importedAt: 0, lastOpenedAt: 0, lastPage: 0, pageCount: 1)
        let reader = ReaderViewModel(document: doc)
        reader.toggleZoomLock()
        XCTAssertTrue(reader.session.zoomLocked)
        XCTAssertEqual(reader.session.fit, "manual")
        reader.zoomIn()
        reader.toggleFitWidth()
        XCTAssertFalse(reader.fitWidth)
        XCTAssertEqual(reader.zoom, 1)
        reader.toggleZoomLock()
        reader.setZoom(1.75)
        reader.toggleZoomLock()
        reader.setZoom(2.5)
        reader.zoomOut()
        XCTAssertEqual(reader.session.zoom, 1.75)
        XCTAssertEqual(reader.zoom, 1.75)
        reader.toggleZoomLock()
        reader.toggleFitWidth()
        XCTAssertTrue(reader.fitWidth)
        XCTAssertEqual(reader.zoom, 1)
    }
}
