import Foundation
import XCTest
@testable import Mud

final class CompatibilityTests: XCTestCase {
    func testNoteAndImageIDsMatchDesktopRoutesAndStoredKeys() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try MudDatabase(dbURL: directory.appendingPathComponent("test.db"))
        defer { db.close() }
        let repo = WorkspaceRepo(db: db)
        let bytes = Data([1, 2, 3])
        let imageID = repo.saveNoteImage(sha256: nil, width: 1, height: 1, data: bytes)
        let body = "![](/api/db/note-images/\(imageID).png)"
        let note = repo.createNote(contentMd: body)

        // 桌面端先按小写 UUID 匹配路由，再以原字符串精确查库。
        for id in [note.id, imageID] {
            XCTAssertNotNil(UUID(uuidString: id))
            XCTAssertEqual(id, id.lowercased())
        }
        XCTAssertEqual(repo.listNotes().first { $0.id == note.id }?.contentMd, body)
        XCTAssertEqual(repo.loadNoteImage(id: imageID)?.data, bytes)
    }
}
