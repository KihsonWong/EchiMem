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
        let response = try await restored.ask("护照放在哪里？")
        XCTAssertEqual(response.matches.map(\.text), ["护照在书柜第二层"])
        XCTAssertTrue(response.spoken.contains("书柜第二层"))
        XCTAssertEqual(restored.entries.count, 2)
        let corrected = try restored.save("护照在抽屉", replacing: item.id)
        XCTAssertEqual(corrected.created, item.created)
        let afterEdit = try await restored.ask("护照")
        XCTAssertEqual(afterEdit.matches, [corrected])
        try restored.remove(corrected)
        let afterDelete = try await MemoryBook(file: file).ask("护照")
        XCTAssertTrue(afterDelete.matches.isEmpty)
    }

    func testSemanticSuggestionsKeepOnlyCloseHitsAndAnnounceUncertainty() {
        let old = Memory(id: UUID(), text: "水杯在包里", created: Date(timeIntervalSince1970: 100))
        let new = Memory(id: UUID(), text: "水瓶在门口", created: Date(timeIntervalSince1970: 200))
        let other = Memory(id: UUID(), text: "去游泳", created: Date(timeIntervalSince1970: 300))
        let ranked = SemanticSearch.ranked([(old, 0.8), (other, 0.7), (new, 0.8)], threshold: 0.62)
        XCTAssertEqual(ranked, [new, old])
        XCTAssertTrue(SemanticSearch.ranked([(old, 0.2)], threshold: 0.62).isEmpty)
        let spoken = Answer(question: "喝水的杯子在哪", matches: ranked, approximate: true).spoken
        XCTAssertTrue(spoken.contains("可能相关"))
        XCTAssertTrue(spoken.contains(new.text))
        XCTAssertFalse(spoken.contains(old.text))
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
