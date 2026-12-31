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
        let yesterday = Date().addingTimeInterval(-86400)
        var appointment = Memory(id: UUID(), text: "明天上午九点去看牙", created: yesterday, edited: Date(),
                                 history: [.init(text: "明天去看牙", date: yesterday)])
        precondition(appointment.eventBase == yesterday)
        appointment.text = "后天去看牙"
        precondition(appointment.eventBase == appointment.edited)
        try checkDirectModels()
        try checkBatches()
        try await checkManagement()
        print("Natural statements, backup round trip, conflicts, malformed input and stale import passed")
        print("Legacy records, JSCore, quantity recall, stale updates, history and restore passed")
    }

    @MainActor
    static func checkManagement() async throws {
        func freshFile() -> URL { FileManager.default.temporaryDirectory.appending(path: "echo-\(UUID()).json") }
        let left = MemoryBook(file: freshFile()), right = MemoryBook(file: freshFile())
        let original = try left.save("护照在书房抽屉里")
        try right.restoreMissing(right.previewBackup(left.backupData()))
        let move = try right.update(original, to: "护照在背包里")
        let extra = try right.save("厨房还有一袋方便面和5袋螺蛳粉")
        let item = try left.save("待购：牛奶")
        let shopping = try await left.ask("我还要买什么")
        precondition(shopping.matches == [item])
        try left.toggleShopping(item)
        let empty = try await left.ask("购物清单")
        precondition(empty.matches.isEmpty && empty.spoken.contains("没有待购项"))
        try left.toggleShopping(left.entries[0])
        let file = freshFile()
        try right.backupData().write(to: file)
        let data = try CoordinatedArchive.access(file)
        let preview = try left.previewSync(data)
        precondition(preview.conflicts == [move] && preview.localOnly.count == 1 && preview.remoteOnly == [extra])
        let skip = try left.prepareSync(preview, selected: [], choices: [:])
        precondition(skip.remoteData == nil && skip.local == left.entries)
        let localWins = try left.prepareSync(preview, selected: [], choices: [original.id: .local])
        let check = try left.previewSync(localWins.remoteData!)
        precondition(check.conflicts.isEmpty && check.remote.contains(original))
        let result = try left.prepareSync(preview, selected: [item.id, extra.id], choices: [original.id: .remote])
        _ = try CoordinatedArchive.access(file, expected: data, replacement: result.remoteData)
        try left.applySync(result)
        precondition(left.entries.count == 3 && left.entries.contains(move) && left.entries.contains(extra))
        let merged = try left.previewSync(CoordinatedArchive.access(file))
        precondition(merged.localOnly.isEmpty && merged.remoteOnly.isEmpty && merged.conflicts.isEmpty)
        do {
            _ = try CoordinatedArchive.access(file, expected: data, replacement: data)
            preconditionFailure("Stale cloud state accepted")
        } catch BookError.changed {}
        let another = try left.save("我的护照放在钱包里")
        let report = try left.insights()
        precondition(report.conflicts == Set([another.id, original.id]) && report.categories[item.id] == "购物清单")
        do {
            try left.applySync(result)
            preconditionFailure("Stale local state accepted")
        } catch BookError.changed {}
        print("Shopping, conflict detection, coordinated file access and both sync directions passed")
    }

    static func checkDirectModels() throws {
        let key = "test-only-model-credential"
        func config(_ address: String, _ route: ModelRoute = .responses, share: Bool = false, enabled: Bool = true) -> LLMConfiguration {
            LLMConfiguration(endpoint: URL(string: address), clientToken: key, enabled: enabled,
                             shareCandidates: share, route: route, model: "gpt-6.2-sol")
        }
        let base = "https://example.org"
        let example = Memory(id: UUID(), text: "冰箱有三盒牛奶", created: Date())
        let sensitive = Memory(id: UUID(), text: "我的密码是保密的", created: Date())
        for address in [base, base + "/", base + "/v1/", base + "/v1", base + "/v1/chat/completions", base + "/v1/responses"] {
            let route = config(address)
            let path = try LLMClient.destination(route)
            let list = try LLMClient.destination(route, models: true)
            let chat = try LLMClient.destination(config(address, .chat))
            precondition(path.absoluteString == base + "/v1/responses" && list.path == "/v1/models" && chat.path == "/v1/chat/completions")
        }
        let prefix = try LLMClient.destination(config(base + "/openai/v1/"))
        precondition(prefix.path == "/openai/v1/responses")
        for url in ["http://example.org", base + "?key=fake", base + "#test", "https://test@example.org"] {
            precondition((try? LLMClient.destination(config(url))) == nil)
        }
        let gpt = config(base)
        var other = config(base, .chat)
        other.model = "vendor/deepseek-example"
        let selection = TestedModel(other)
        let switched = selection.applying(to: gpt)
        let saved = try JSONEncoder().encode(selection)
        precondition(!String(decoding: saved, as: UTF8.self).contains(key))
        let back = TestedModel(gpt).applying(to: switched)
        precondition(switched == other && back == gpt)
        let alternate = try LLMClient.request(message: nil, candidates: [], configuration: switched)
        let chatBody = try JSONSerialization.jsonObject(with: alternate.httpBody!) as! [String: Any]
        precondition(alternate.url?.host == "example.org" && alternate.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
        precondition(chatBody["model"] as? String == other.model && chatBody["max_tokens"] as? Int == 1600)
        let disabled = config(base, share: true, enabled: false)
        precondition((try? LLMClient.request(message: "测试", candidates: [], configuration: disabled)) == nil)
        precondition((try? LLMClient.request(message: "电话", candidates: [], configuration: config(base))) == nil)
        let check = try LLMClient.request(message: nil, candidates: [example], configuration: disabled)
        let checkText = String(decoding: check.httpBody!, as: UTF8.self)
        precondition(checkText.contains("连接测试") && !checkText.contains(example.text) && !checkText.contains(key))
        for route in [ModelRoute.responses, .chat] {
            for share in [true, false] {
                let request = try LLMClient.request(message: "我想喝什么", candidates: [sensitive] + Array(repeating: example, count: 10), configuration: config(base, route, share: share))
                precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
                let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                precondition(body["model"] as? String == "gpt-6.2-sol" && body["store"] as? Bool == false)
                let list = body[route == .chat ? "messages" : "input"] as! [[String: String]]
                let input = list.last!["content"]!
                let user = try JSONSerialization.jsonObject(with: Data(input.utf8)) as! [String: Any]
                let candidates = user["candidateMemories"] as! [[String: String]]
                precondition(candidates.count == (share ? 8 : 0) && !input.contains(sensitive.text) && !input.contains(key))
            }
        }
        let text = #"{"intent":"query","confidence":0.9,"reply":"有牛奶","requiresConfirmation":false}"#
        let chat: [String: Any] = ["choices": [["message": ["content": "```json\n" + text + "\n```"]]]]
        let answer = try LLMClient.decodeAction(JSONSerialization.data(withJSONObject: chat), route: .chat)
        precondition(answer.reply == "有牛奶")
        let output: [[String: Any]] = [["type":"reasoning"], ["type":"message", "content":[["type":"output_text", "text":text]]]]
        let response: [String: Any] = ["status":"completed", "output":output]
        let result = try LLMClient.decodeAction(JSONSerialization.data(withJSONObject: response), route: .responses)
        precondition(result.reply == answer.reply)
        let event: [String: Any] = ["type":"response.completed", "response":response]
        let eventJSON = try JSONSerialization.data(withJSONObject: event)
        let stream = Data("event: response.completed\r\ndata: \(String(decoding: eventJSON, as: UTF8.self))\r\n\r\n".utf8)
        let final = try LLMClient.decodeAction(stream, route: .responses)
        precondition(final.intent == "query")
        let incomplete = try JSONSerialization.data(withJSONObject: ["status":"incomplete", "output_text": text])
        let unsafe = try JSONSerialization.data(withJSONObject: ["output_text": text.replacingOccurrences(of: "query", with: "delete")])
        for data in [incomplete, unsafe, Data("data: {}".utf8), Data("<html>".utf8)] {
            precondition((try? LLMClient.decodeAction(data, route: .responses)) == nil)
        }
        print("Direct model endpoints, privacy controls, model test, JSON and complete SSE replies passed")
    }

    @MainActor
    static func checkBatches() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "echo-\(UUID()).json")
        let book = MemoryBook(file: file)
        let eggs = try book.save("冰箱有三个鸡蛋和两根火腿肠")
        let milk = try book.save("冰箱有两瓶牛奶")
        let snapshot = book.entries
        let proposal = try book.conversationTurn("喝了一瓶牛奶，吃了一个鸡蛋", state: "normal", references: [], focus: "")
        precondition(proposal.kind == "batch" && proposal.changes.count == 2 && book.entries == snapshot)
        let revised = try book.correctBatch("鸡蛋用了两个", changes: proposal.changes)
        precondition(revised?.last?.text == "冰箱有1个鸡蛋和两根火腿肠" && book.entries == snapshot)
        let changed = try book.applyChanges(proposal.changes, snapshot: snapshot)
        precondition(changed.map(\.text) == ["冰箱有1瓶牛奶", "冰箱有2个鸡蛋和两根火腿肠"])
        precondition(changed[0].id == milk.id && changed[1].history?.first?.text == eggs.text)
        precondition(MemoryBook(file: file).entries == changed)
        do {
            _ = try book.applyChanges(proposal.changes, snapshot: snapshot)
            preconditionFailure("Stale batch committed")
        } catch BookError.changed {}
        do {
            _ = try book.applyChanges([.init(original: nil, text: "新增"),.init(original: milk, text: "过期")],snapshot: changed)
            preconditionFailure("Invalid batch accepted")
        } catch BookError.changed {}
        precondition(book.entries == changed)
        let action = LLMAction(changes: [.init(intent: "update", targetMemoryID: milk.id.uuidString, proposedText: "冰箱有0瓶牛奶")],
                               intent: "batch", confidence: 0.95, targetMemoryID: nil, targetSubject: nil,
                               proposedText: nil, reply: "请核对", requiresConfirmation: true)
        precondition((try? action.reviewedBatch(candidates: [eggs])) == nil)
        let verified = try action.reviewedBatch(candidates: changed)
        precondition(verified.count == 1 && verified.first?.original == changed[0])
        for n in 1...25 { try book.save("第\(n)个测试项目") }
        let extended = try book.llmCandidates(for: "总结今天的记录", limit: 100)
        let standard = try book.llmCandidates(for: "总结今天的记录")
        precondition(extended.count == 24 && standard.count == 8)
        var config = LLMConfiguration(endpoint: URL(string: "https://example.org"), clientToken: "test-only", enabled: true,
                                      shareCandidates: true, route: .responses, model: "fixture")
        let recent = [ConversationPair(user: "过期",assistant: "旧"),.init(user: "鸡蛋",assistant: "有三个"),
                      .init(user: "秘密",assistant: "账号"),.init(user: "你好",assistant: "好")]
        func requestBody() throws -> String {
            let req = try LLMClient.request(message: "哪个", candidates: [], configuration: config, history: recent)
            return String(decoding: req.httpBody!, as: UTF8.self)
        }
        let plain = try requestBody()
        precondition(!plain.contains("有三个"))
        config.shareContext = true
        let contextual = try requestBody()
        precondition(contextual.contains("有三个") && !contextual.contains("过期") && !contextual.contains("秘密"))
        config = LLMConfiguration(endpoint: config.endpoint, clientToken: config.clientToken, enabled: true,
                                  shareCandidates: false, route: .responses, model: "fixture", shareContext: true)
        let noShare = try requestBody()
        precondition(!noShare.contains("有三个"))
        precondition(LLMClient.totalTokens(Data(#"{"usage":{"total_tokens":42}}"#.utf8)) == 42)
        print("Batch atomicity, candidate validation, reporting limits and conversation privacy passed")
    }
}
