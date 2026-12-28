import CoreGraphics
import XCTest
@testable import Mud

final class InkReaderTests: XCTestCase {
    func testDraggingAboveCroppedPageDoesNotJumpToBottom() {
        let crop = CropInsets(left: 20, top: 30, right: 40, bottom: 50)
        let flow = FoldFlowLayout.buildPageFlow(
            pageIndex: 0, pdfWidth: 600, pdfHeight: 800, folds: [], crop: crop
        )
        let mapper = PageCoordinateMapper(flowLayout: flow, crop: crop, displayWidth: 1080)
        XCTAssertEqual(mapper.viewPointToPdf(CGPoint(x: 200, y: -1)), Point2D(x: 120, y: 30))
        XCTAssertEqual(mapper.viewPointToPdf(CGPoint(x: -2, y: 40)), Point2D(x: 20, y: 50))
        XCTAssertEqual(mapper.viewPointToPdf(CGPoint(x: 1090, y: 1500)), Point2D(x: 560, y: 750))
        XCTAssertNil(mapper.eraserPointToPdf(CGPoint(x: 200, y: -1)))
        XCTAssertNil(mapper.eraserPointToPdf(CGPoint(x: 1090, y: 40)))
        XCTAssertNil(mapper.eraserPointToPdf(CGPoint(x: 200, y: 1500)))
    }

    func testEraserSkipsFoldGapAndResumesInVisibleSlice() {
        let fold = FoldMark(startPage: 0, startY: 100, endPage: 0, endY: 300, collapsed: true)
        let flow = FoldFlowLayout.buildPageFlow(
            pageIndex: 0, pdfWidth: 600, pdfHeight: 800, folds: [fold]
        )
        let mapper = PageCoordinateMapper(flowLayout: flow, crop: CropInsets(), displayWidth: 300)
        XCTAssertEqual(mapper.eraserPointToPdf(CGPoint(x: 10, y: 45)), Point2D(x: 20, y: 90))
        XCTAssertNil(mapper.eraserPointToPdf(CGPoint(x: 10, y: 55)))
        XCTAssertEqual(mapper.eraserPointToPdf(CGPoint(x: 10, y: 66)), Point2D(x: 20, y: 310))
    }
}
