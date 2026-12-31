import Foundation
import Combine
#if os(iOS)
import UserNotifications
#endif
import JavaScriptCore

struct Memory: Codable, Identifiable, Equatable, Sendable {
    struct Revision: Codable, Equatable, Sendable {
        let text: String
        let date: Date
    }
    let id: UUID
    var text: String
    let created: Date
    var edited: Date?
    var history: [Revision]?

    var currentDate: Date { edited ?? created }

    // Keep relative days anchored to the revision that introduced the expression.
    var eventBase: Date {
        func relative(_ text: String) -> String? {
            guard let range = text.range(of: "前天|昨天|今天|明天|后天|[昨今明][早晚]", options: .regularExpression) else { return nil }
            return String(text[range])
        }
        guard let marker = relative(text) else { return created }
        var base = currentDate
        for revision in history ?? [] {
            guard relative(revision.text) == marker else { return base }
            base = revision.date
        }
        return created
    }

    var timestamp: String {
        Self.timestamp(currentDate)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

struct Answer {
    let question: String
    let matches: [Memory]
    var approximate = false
    var summary: String?
    var focus: String?

    var spoken: String {
        if let summary { return summary }
        guard let first = matches.first else { return "没有找到相关记录，试试换个关键词。" }
        if approximate { return "这条可能相关，请核对。\(first.timestamp)，\(first.text)" }
        if matches.count == 1 { return "你在\(first.timestamp)记下了，\(first.text)" }
        let quotes = matches.prefix(3).map { "\($0.timestamp)，\($0.text)" }.joined(separator: "。")
        return "找到\(matches.count)条记录。" + quotes
    }
}

enum BookError: LocalizedError {
    case empty, missing, changed, read, write, lookup
    var errorDescription: String? {
        switch self {
        case .empty: return "请先说一句话或输入文字。"
        case .missing: return "这条记录已经被删除。"
        case .changed: return "记录有变化，请重新查看后再修改。"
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
            var item = updated.remove(at: index)
            if item.text == text { return item }
            let previous = Memory.Revision(text: item.text, date: item.currentDate)
            item.history = [previous] + Array((item.history ?? []).prefix(9))
            item.edited = Date()
            item.text = text
            updated.insert(item, at: 0)
            try commit(updated)
            return item
        }
        let item = Memory(id: UUID(), text: text, created: Date())
        updated.insert(item, at: 0)
        try commit(updated)
        return item
    }

    @discardableResult
    func update(_ original: Memory, to text: String) throws -> Memory {
        try ensureReadable()
        guard entries.contains(original) else { throw BookError.changed }
        return try save(text, replacing: original.id)
    }

    func remove(_ item: Memory) throws {
        try ensureReadable()
        guard entries.contains(item) else { throw BookError.missing }
        try commit(entries.filter { $0.id != item.id })
        #if os(iOS)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [item.id.uuidString])
        #endif
    }

    func deletionMatches(_ query: String) throws -> [Memory] {
        try ensureReadable()
        // Never select a record based on a model's approximate suggestion.
        return try lookup(query).matches
    }

    func llmCandidates(for question: String, related: [Memory] = [], limit: Int = 8) throws -> [Memory] {
        try ensureReadable()
        guard ModelPrivacy.allowed(question) else { return [] }
        let lookup = try lookup(question)
        let summary = question.range(of: "总结|汇总|概括|整理|回顾", options: .regularExpression) != nil
        let chars = Array(question.filter { $0.isLetter || $0.isNumber })
        let pairs = Set(zip(chars, chars.dropFirst()).map { String([$0.0, $0.1]) })
        let pool = summary ? [] : lookup.candidates
        let scored = pool.enumerated().compactMap { index, item -> (Memory, Int, Int)? in
            let score = pairs.reduce(0) { $0 + (item.text.contains($1) ? 1 : 0) }
            return score > 0 ? (item, score, index) : nil
        }.sorted { $0.1 == $1.1 ? $0.2 < $1.2 : $0.1 > $1.1 }
        var seen = Set<UUID>()
        let ordered = lookup.matches + (summary ? [] : related + scored.map { $0.0 })
        var allowed: [Memory] = []
        for item in ordered where ModelPrivacy.allowed(item.text) && seen.insert(item.id).inserted {
            allowed.append(item)
            if allowed.count == min(max(limit, 1), 24) { break }
        }
        return allowed
    }

    func ask(_ input: String) async throws -> Answer {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw BookError.empty }
        try ensureReadable()
        let (matches, candidates, summary, focus) = try lookup(question)
        guard matches.isEmpty && !candidates.isEmpty else {
            return Answer(question: question, matches: matches, summary: summary, focus: focus)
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

    func conversationTurn(_ input: String, state: String, references: [Memory], focus: String) throws -> (kind: String, text: String, index: Int, focus: String, changes: [MemoryChange]) {
        try ensureReadable()
        let context = try makeContext()
        let current = references.count == 1 ? entries.firstIndex(of: references[0]) : nil
        let args: [Any] = [input, state, references.count, references.first?.text ?? "", entries.map(\.text), current ?? -1, focus, Date().timeIntervalSince1970 * 1000]
        guard let function = context.objectForKeyedSubscript("conversationTurn"),
              let result = function.call(withArguments: args)?.toDictionary(),
              context.exception == nil, let kind = result["kind"] as? String else { throw BookError.lookup }
        let changes = try (result["changes"] as? [[String: Any]] ?? []).map { row -> MemoryChange in
            guard let index = row["index"] as? Int, let text = row["text"] as? String,
                  index == -1 || entries.indices.contains(index) else { throw BookError.lookup }
            return MemoryChange(original: index == -1 ? nil : entries[index], text: text)
        }
        return (kind, result["text"] as? String ?? "", result["index"] as? Int ?? -1, result["focus"] as? String ?? "", changes)
    }

    private func lookup(_ question: String) throws -> (matches: [Memory], candidates: [Memory], summary: String?, focus: String?) {
        let context = try makeContext()
        // Pass the text as values only, never as part of executable source.
        let rows: [[String: Any]] = entries.map {
            ["text": $0.text, "time": $0.currentDate.timeIntervalSince1970 * 1000, "eventBase": $0.eventBase.timeIntervalSince1970 * 1000]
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
        return (records(indices), records(candidates), result.forProperty("summary")?.toObject() as? String,
                result.forProperty("focus")?.toObject() as? String)
    }
}

// The exported file is deliberately separate from the on-device array format.
// Its version lets future builds reject incompatible archives without touching data.
private struct MemoryArchive: Codable {
    let format: String
    let version: Int
    let exported: Date
    let entries: [Memory]
}

enum BackupError: LocalizedError {
    case invalid, unsupported, oversized, unavailable

    var errorDescription: String? {
        switch self {
        case .invalid: return "备份不完整或格式不正确。手机上的记录未变。"
        case .unsupported: return "无法识别这个备份版本，请选择随声记导出的 JSON 文件。"
        case .oversized: return "备份超过 32 MB，暂时无法处理。"
        case .unavailable: return "无法读取文件，请确认文件已下载到本机。"
        }
    }
}

struct RestorePlan {
    static let byteLimit = 32 * 1024 * 1024
    let exported: Date
    fileprivate let snapshot: [Memory]
    let additions: [Memory]
    let duplicates: Int
    let conflicts: [Memory]
}

extension MemoryBook {
    func backupData() throws -> Data {
        try ensureReadable()
        let archive = MemoryArchive(format: "EchoMemo", version: 1, exported: Date(), entries: entries)
        let data = try JSONEncoder().encode(archive)
        guard data.count <= RestorePlan.byteLimit else { throw BackupError.oversized }
        return data
    }

    func previewBackup(_ data: Data) throws -> RestorePlan {
        try ensureReadable()
        guard data.count <= RestorePlan.byteLimit else { throw BackupError.oversized }
        guard let archive = try? JSONDecoder().decode(MemoryArchive.self, from: data) else { throw BackupError.invalid }
        guard archive.format == "EchoMemo", archive.version == 1 else { throw BackupError.unsupported }
        func valid(_ date: Date) -> Bool { (0...253402300799).contains(date.timeIntervalSince1970) }
        func validText(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard valid(archive.exported) else { throw BackupError.invalid }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        var additions: [Memory] = []
        var conflicts: [Memory] = []
        var duplicates = 0
        for item in archive.entries {
            let history = item.history ?? []
            guard seen.insert(item.id).inserted, validText(item.text), valid(item.created), valid(item.currentDate),
                  history.count <= 10, history.allSatisfy({ validText($0.text) && valid($0.date) }) else {
                throw BackupError.invalid
            }
            if let existing = byID[item.id] {
                if existing == item { duplicates += 1 }
                else { conflicts.append(item) }
            } else {
                additions.append(item)
            }
        }
        return RestorePlan(exported: archive.exported, snapshot: entries, additions: additions,
                           duplicates: duplicates, conflicts: conflicts)
    }

    func restoreMissing(_ plan: RestorePlan) throws {
        try ensureReadable()
        guard entries == plan.snapshot else { throw BookError.changed }
        guard !plan.additions.isEmpty else { return }
        try commit((entries + plan.additions).sorted { $0.currentDate > $1.currentDate })
    }
}

struct MemoryInsights {
    var categories: [UUID: String] = [:]
    var conflicts: Set<UUID> = []
}

extension MemoryBook {
    func insights() throws -> MemoryInsights {
        try ensureReadable()
        let context = try makeContext()
        guard let function = context.objectForKeyedSubscript("memoryInsights"),
              let result = function.call(withArguments: [entries.map(\.text)]), context.exception == nil,
              let names = result.forProperty("categories")?.toArray() as? [String], names.count == entries.count,
              let conflicts = result.forProperty("conflicts")?.toArray() as? [NSNumber] else { throw BookError.lookup }
        var report = MemoryInsights()
        for (entry, name) in zip(entries, names) { report.categories[entry.id] = name }
        for number in conflicts where entries.indices.contains(number.intValue) {
            report.conflicts.insert(entries[number.intValue].id)
        }
        return report
    }

    func toggleShopping(_ item: Memory) throws {
        guard item.text.hasPrefix("待购：") || item.text.hasPrefix("已购：") else { throw BookError.changed }
        let text = (item.text.hasPrefix("待购：") ? "已购：" : "待购：") + item.text.dropFirst(3)
        guard !entries.contains(where: { $0.id != item.id && $0.text == text && text.hasPrefix("待购：") }) else {
            throw BookError.changed
        }
        try update(item, to: text)
    }
}

// Manual sync. Both sets of one-sided entries are opt-in. Absence is not proof
// of deletion, and neither side silently wins an edit conflict.
struct SyncPlan {
    let local: [Memory]
    let remote: [Memory]
    let localOnly: [Memory]
    let remoteOnly: [Memory]
    let conflicts: [Memory]
}

struct SyncResult {
    let before: [Memory]
    let local: [Memory]
    let remoteData: Data?
}

enum SyncChoice: String, CaseIterable { case skip = "跳过", local = "用本机", remote = "用文件" }

extension MemoryBook {
    func previewSync(_ data: Data) throws -> SyncPlan {
        let plan = try previewBackup(data)
        let remote = try JSONDecoder().decode(MemoryArchive.self, from: data).entries
        let ids = Set(remote.map(\.id))
        return SyncPlan(local: entries, remote: remote, localOnly: entries.filter { !ids.contains($0.id) },
                        remoteOnly: plan.additions, conflicts: plan.conflicts)
    }

    func prepareSync(_ plan: SyncPlan, selected: Set<UUID>, choices: [UUID: SyncChoice]) throws -> SyncResult {
        try ensureReadable()
        guard entries == plan.local, Set(entries.map(\.id)).count == entries.count else { throw BookError.changed }
        let outgoing = plan.localOnly.filter { selected.contains($0.id) }
        let incoming = plan.remoteOnly.filter { selected.contains($0.id) }
        let localByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let remoteByID = Dictionary(uniqueKeysWithValues: plan.conflicts.map { ($0.id, $0) })
        let local = entries.map { item in
            choices[item.id] == .remote ? remoteByID[item.id] ?? item : item
        } + incoming
        let remote = plan.remote.map { item in
            choices[item.id] == .local ? localByID[item.id] ?? item : item
        } + outgoing
        var payload: Data?
        if remote != plan.remote {
            let archive = MemoryArchive(format: "EchoMemo", version: 1, exported: Date(), entries: remote)
            let data = try JSONEncoder().encode(archive)
            guard data.count <= RestorePlan.byteLimit else { throw BackupError.oversized }
            payload = data
        }
        return SyncResult(before: entries, local: local, remoteData: payload)
    }

    func applySync(_ result: SyncResult) throws {
        try ensureReadable()
        guard entries == result.before else { throw BookError.changed }
        if result.local != entries { try commit(result.local.sorted { $0.currentDate > $1.currentDate }) }
    }
}

// Compare the actual bytes again inside the coordinated write. A stale sheet
// must never overwrite another editor's work in the Files provider.
enum CoordinatedArchive {
    static func read(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: RestorePlan.byteLimit + 1) else { throw BackupError.unavailable }
        guard data.count <= RestorePlan.byteLimit else { throw BackupError.oversized }
        return data
    }

    static func access(_ url: URL, expected: Data? = nil, replacement: Data? = nil) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<Data, Error> = .failure(BackupError.unavailable)
        let operation: (URL) -> Void = { location in
            result = Result {
                let data = try read(location)
                if let expected, expected != data { throw BookError.changed }
                if let replacement {
                    guard expected != nil else { throw BookError.changed }
                    try replacement.write(to: location, options: .atomic)
                }
                return data
            }
        }
        if replacement == nil {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: operation)
        } else {
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error, byAccessor: operation)
        }
        if let error { throw error }
        return try result.get()
    }
}

struct MemoryChange: Equatable {
    let original: Memory?
    let text: String

    var preview: String {
        if let original { return "修改「\(original.text)」\n→ \(text)" }
        return "新增「\(text)」"
    }
}

extension MemoryBook {
    func correctBatch(_ input: String, changes: [MemoryChange]) throws -> [MemoryChange]? {
        guard !changes.isEmpty else { return nil }
        let context = try makeContext()
        let args: [Any] = [input, changes.map { $0.original?.text ?? "" }, changes.map(\.text)]
        guard let function = context.objectForKeyedSubscript("correctConsumption"),
              let value = function.call(withArguments: args), !value.isNull,
              let row = value.toDictionary(), context.exception == nil,
              let index = row["index"] as? Int, changes.indices.contains(index),
              let original = changes[index].original, let text = row["text"] as? String else { return nil }
        var result = changes
        result[index] = MemoryChange(original: original, text: text)
        return result
    }

    // All changes are validated on a copy, then saved through a single atomic write.
    func applyChanges(_ changes: [MemoryChange], snapshot: [Memory]) throws -> [Memory] {
        try ensureReadable()
        guard entries == snapshot, (1...8).contains(changes.count) else { throw BookError.changed }
        var rest = entries
        var updated: [Memory] = []
        let now = Date()
        for change in changes {
            let text = change.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw BookError.empty }
            if var item = change.original {
                guard let index = rest.firstIndex(of: item), item.text != text else { throw BookError.changed }
                rest.remove(at: index)
                item.history = [.init(text: item.text, date: item.currentDate)] + Array((item.history ?? []).prefix(9))
                item.text = text
                item.edited = now
                updated.append(item)
            } else {
                guard !entries.contains(where: { $0.text == text }), !updated.contains(where: { $0.text == text }) else { throw BookError.changed }
                updated.append(Memory(id: UUID(), text: text, created: now))
            }
        }
        try commit(updated + rest)
        return updated
    }
}

extension LLMAction {
    func reviewedBatch(candidates: [Memory]) throws -> [MemoryChange] {
        guard intent == "batch", confidence >= 0.85, requiresConfirmation,
              let changes, (1...8).contains(changes.count) else { throw LLMError.invalidResponse }
        var targets = Set<UUID>()
        return try changes.map { change in
            let text = change.proposedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ModelPrivacy.allowed(text) else { throw LLMError.invalidResponse }
            if change.intent == "save" && change.targetMemoryID == nil { return MemoryChange(original: nil, text: text) }
            guard change.intent == "update", let item = candidates.first(where: { $0.id.uuidString == change.targetMemoryID }),
                  targets.insert(item.id).inserted, text != item.text else { throw LLMError.invalidResponse }
            return MemoryChange(original: item, text: text)
        }
    }
}
