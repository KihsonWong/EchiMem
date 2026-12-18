import Foundation

// Standalone macOS check for the iOS app's storage model and JavaScriptCore bridge.
@main
struct MemorySmoke {
    @MainActor
    static func main() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "echo-\(UUID()).json")
        let legacy = #"[{"id":"D8F21587-1AEC-463E-A1EA-DD4B98AE1BD7","text":"厨房有两袋泡面和六袋螺蛳粉","created":700000000}]"#
        try Data(legacy.utf8).write(to: file)
        let book = MemoryBook(file: file)
        precondition(!book.readFailed && book.entries.count == 1)
        let original = book.entries[0]
        let preview = try book.conversationTurn("吃了两袋螺蛳粉", state: "normal", references: [], focus: "")
        precondition(preview.kind == "preview" && preview.index == 0 && preview.text == "厨房有两袋泡面和4袋螺蛳粉")
        precondition(book.entries == [original])
        let edited = try book.update(original, to: preview.text)
        precondition(edited.created == original.created && edited.id == original.id)
        do {
            try book.update(original, to: "过期的修改")
            preconditionFailure("An outdated preview must not overwrite a newer edit")
        } catch BookError.changed {}
        let restored = MemoryBook(file: file)
        let answer = try await restored.ask("螺蛳粉还剩几袋？")
        precondition(answer.spoken == "按记录，厨房螺蛳粉还剩4袋。" && answer.focus == "螺蛳粉")
        let item = restored.entries[0]
        precondition(item.history?.first?.text == original.text)
        let undo = try restored.update(item, to: item.history![0].text)
        precondition(undo.text == original.text && undo.history?.first?.text == edited.text)
        let afterUndo = try await restored.ask("螺蛳粉还有多少")
        precondition(afterUndo.spoken.contains("6袋"))
        for n in 1...12 { try restored.update(restored.entries[0], to: "厨房有\(n)袋泡面") }
        let last = MemoryBook(file: file).entries[0]
        precondition(last.history?.count == 10 && last.history?.first?.text == "厨房有11袋泡面")
        print("Legacy records, JSCore, quantity recall, stale updates, history and restore passed")
    }
}
