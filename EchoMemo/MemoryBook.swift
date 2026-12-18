import Foundation
import Combine
import JavaScriptCore

struct Memory: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var text: String
    let created: Date

    var timestamp: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(created, equalTo: Date(), toGranularity: .year)
            ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm"
        return formatter.string(from: created)
    }
}

struct Answer {
    let question: String
    let matches: [Memory]
    var approximate = false

    var spoken: String {
        guard let first = matches.first else { return "没有找到相关记录，试试换个关键词。" }
        if approximate { return "这条可能相关，请核对。\(first.timestamp)，\(first.text)" }
        if matches.count == 1 { return "你在\(first.timestamp)记下了，\(first.text)" }
        let quotes = matches.prefix(3).map { "\($0.timestamp)，\($0.text)" }.joined(separator: "。")
        return "找到\(matches.count)条记录。" + quotes
    }
}

enum BookError: LocalizedError {
    case empty, missing, read, write, lookup
    var errorDescription: String? {
        switch self {
        case .empty: return "请先说一句话或输入文字。"
        case .missing: return "这条记录已经被删除。"
        case .read: return "暂时无法读取记录。请解锁设备后重试，原文件会保留。"
        case .write: return "保存失败，请检查设备存储空间后重试。"
        case .lookup: return "暂时无法查询，请在最近记录中查看。"
        }
    }
}

// Both the UI and App Intents execute in the app process on the main actor.
@MainActor
final class MemoryBook: ObservableObject {
    static let shared = MemoryBook()
    @Published private(set) var entries: [Memory] = []
    @Published private(set) var readFailed = false
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "memories.json")) {
        self.file = file
        reload()
    }

    func reload() {
        do {
            let data = try Data(contentsOf: file)
            entries = try JSONDecoder().decode([Memory].self, from: data)
            readFailed = false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            entries = []
            readFailed = false
        } catch {
            // Never replace inaccessible or damaged data with an empty list.
            readFailed = true
        }
    }

    private func ensureReadable() throws {
        if readFailed { reload() }
        if readFailed { throw BookError.read }
    }

    private func commit(_ updated: [Memory]) throws {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(updated)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            entries = updated
        } catch { throw BookError.write }
    }

    @discardableResult
    func save(_ input: String, replacing id: UUID? = nil) throws -> Memory {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BookError.empty }
        try ensureReadable()
        var updated = entries
        if let id {
            guard let index = updated.firstIndex(where: { $0.id == id }) else { throw BookError.missing }
            updated[index].text = text
            try commit(updated)
            return updated[index]
        }
        let item = Memory(id: UUID(), text: text, created: Date())
        updated.insert(item, at: 0)
        try commit(updated)
        return item
    }

    func remove(_ item: Memory) throws {
        try ensureReadable()
        guard entries.contains(item) else { throw BookError.missing }
        try commit(entries.filter { $0.id != item.id })
    }

    func deletionMatches(_ query: String) throws -> [Memory] {
        try ensureReadable()
        // Never select a record based on a model's approximate suggestion.
        return try lookup(query).0
    }

    func ask(_ input: String) async throws -> Answer {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw BookError.empty }
        try ensureReadable()
        let (matches, candidates) = try lookup(question)
        guard matches.isEmpty && !candidates.isEmpty else {
            return Answer(question: question, matches: matches)
        }
        let related = try await SemanticSearch.shared.related(to: question, in: candidates)
        try Task.checkCancellation()
        // A concurrent edit or deletion must not surface the previous text.
        let current = related.filter { entries.contains($0) }
        return Answer(question: question, matches: current, approximate: !current.isEmpty)
    }

    private func makeContext() throws -> JSContext {
        guard let url = Bundle.main.url(forResource: "Recall", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext() else { throw BookError.lookup }
        context.evaluateScript(source)
        guard context.exception == nil else { throw BookError.lookup }
        return context
    }

    func conversationTurn(_ input: String, state: String, references: [Memory]) throws -> (kind: String, text: String, index: Int) {
        let context = try makeContext()
        let args: [Any] = [input, state, references.count, references.first?.text ?? ""]
        guard let function = context.objectForKeyedSubscript("conversationTurn"),
              let result = function.call(withArguments: args)?.toDictionary(),
              context.exception == nil, let kind = result["kind"] as? String else { throw BookError.lookup }
        return (kind, result["text"] as? String ?? "", result["index"] as? Int ?? -1)
    }

    private func lookup(_ question: String) throws -> ([Memory], [Memory]) {
        let context = try makeContext()
        // Pass the text as values only, never as part of executable source.
        let rows: [[String: Any]] = entries.map {
            ["text": $0.text, "time": $0.created.timeIntervalSince1970 * 1000]
        }
        guard let function = context.objectForKeyedSubscript("recallPlan"),
              let result = function.call(withArguments: [question, rows, Date().timeIntervalSince1970 * 1000]),
              context.exception == nil,
              let indices = result.forProperty("indices")?.toArray() as? [NSNumber],
              let candidates = result.forProperty("candidates")?.toArray() as? [NSNumber] else {
            throw BookError.lookup
        }
        func records(_ indices: [NSNumber]) -> [Memory] {
            indices.compactMap { number in
                let index = number.intValue
                return entries.indices.contains(index) ? entries[index] : nil
            }
        }
        return (records(indices), records(candidates))
    }
}
