import XCTest
@testable import EchoMemo

final class MemoryBookTests: XCTestCase {
    @MainActor
    func testSaveRelaunchAskEditAndDelete() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "notes.json")
        let first = MemoryBook(file: file)
        XCTAssertFalse(first.readFailed)
        XCTAssertThrowsError(try first.save("  \n"))
        let item = try first.save("  护照在书柜第二层  ")
        try first.save("雨伞放在门口")
        let restored = MemoryBook(file: file)
        let response = try restored.ask("护照放在哪里？")
        XCTAssertEqual(response.matches.map(\.text), ["护照在书柜第二层"])
        XCTAssertTrue(response.spoken.contains("书柜第二层"))
        XCTAssertEqual(restored.entries.count, 2)
        let corrected = try restored.save("护照在抽屉", replacing: item.id)
        XCTAssertEqual(corrected.created, item.created)
        XCTAssertEqual(try restored.ask("护照").matches, [corrected])
        try restored.remove(corrected)
        XCTAssertTrue(try MemoryBook(file: file).ask("护照").matches.isEmpty)
    }

    @MainActor
    func testUnreadableFileIsNotOverwritten() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let malformed = Data("[".utf8)
        try malformed.write(to: file)
        let book = MemoryBook(file: file)
        XCTAssertTrue(book.readFailed)
        XCTAssertThrowsError(try book.save("钥匙在门口"))
        XCTAssertEqual(try Data(contentsOf: file), malformed)
    }
}
