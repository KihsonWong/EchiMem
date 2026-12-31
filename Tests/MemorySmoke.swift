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
        let natural = try restored.conversationTurn("护照在背包里", state: "normal", references: [], focus: "")
        precondition(natural.kind == "suggest" && restored.entries.count == 1)
        let passport = try restored.save(natural.text)
        let move = try restored.conversationTurn("它换到保险柜里了", state: "normal", references: [passport], focus: "")
        precondition(move.kind == "preview" && move.index == 0 && move.text == "护照放在保险柜里")
        let config = LLMConfiguration(endpoint: URL(string: "https://example.org/v1/memory/interpret"), clientToken: "test-only-not-a-real-token", enabled: true, shareCandidates: false)
        let request = try LLMClient.request(message: "测试", candidates: [passport], configuration: config)
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        precondition(body["recentConversation"] == nil && (body["candidateMemories"] as? [Any])?.isEmpty == true)
        precondition(!ModelPrivacy.allowed("密 码") && !ModelPrivacy.allowed("138 1234 5678") && !ModelPrivacy.allowed("a@b.com"))
        let health = try LLMClient.request(message: nil, candidates: [], configuration: config)
        precondition(health.url?.path == "/health")
        let weekly = try await restored.ask("总结最近一周的库存")
        precondition(weekly.matches.count == 1 && weekly.spoken.contains("库存1条"))
        let scoped = try restored.llmCandidates(for: "总结最近一周的库存", related: [passport])
        precondition(scoped == weekly.matches, "Expected one scoped candidate, found \(scoped.count)")
        let duplicateCandidates = try restored.llmCandidates(for: "泡面", related: [last, last])
        precondition(duplicateCandidates == [last])
        let purchase = try restored.conversationTurn("今天媳妇买了两提牛奶放冰箱了", state: "normal", references: [], focus: "")
        precondition(purchase.kind == "suggest" && purchase.text.contains("冰箱有2提牛奶"))
        let backup = try restored.backupData()
        let otherFile = FileManager.default.temporaryDirectory.appending(path: "echo-\(UUID()).json")
        let other = MemoryBook(file: otherFile)
        let initial = try other.previewBackup(backup)
        precondition(other.entries.isEmpty && initial.additions.count == 2)
        try other.restoreMissing(initial)
        let reopened = MemoryBook(file: otherFile)
        precondition(reopened.entries == restored.entries)
        let repeated = try reopened.previewBackup(backup)
        precondition(repeated.duplicates == 2 && repeated.additions.isEmpty)
        try reopened.update(passport, to: move.text)
        let conflict = try reopened.previewBackup(backup)
        precondition(conflict.conflicts == [passport] && conflict.duplicates == 1)
        try reopened.restoreMissing(conflict)
        precondition(reopened.entries[0].text == move.text)
        try restored.save("新记录")
        let extra = try restored.backupData()
        let stale = try reopened.previewBackup(extra)
        try reopened.save("预览后添加的内容")
        do {
            try reopened.restoreMissing(stale)
            preconditionFailure("Stale import accepted")
        } catch BookError.changed {}
        let merge = try reopened.previewBackup(extra)
        precondition(merge.additions.count == 1 && merge.conflicts.count == 1)
        try reopened.restoreMissing(merge)
        precondition(reopened.entries.count == 4 && reopened.entries.contains { $0.text == move.text })
        let snapshot = reopened.entries
        var invalid = try JSONSerialization.jsonObject(with: backup) as! [String: Any]
        let rows = invalid["entries"] as! [[String: Any]]
        invalid["entries"] = rows + rows
        let duplicate = try JSONSerialization.data(withJSONObject: invalid)
        invalid["version"] = 999
        let future = try JSONSerialization.data(withJSONObject: invalid)
        for data in [Data("{".utf8), duplicate, future] {
            do {
                _ = try reopened.previewBackup(data)
                preconditionFailure("Invalid backup accepted")
            } catch is BackupError {}
        }
        precondition(MemoryBook(file: otherFile).entries == snapshot)
        print("Natural statements, backup round trip, conflicts, malformed input and stale import passed")
        print("Legacy records, JSCore, quantity recall, stale updates, history and restore passed")
    }
}
