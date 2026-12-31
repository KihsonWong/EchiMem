import SwiftUI
import AVFoundation
import Combine

@MainActor
struct ConversationView: View {
    private struct Line: Identifiable {
        let id = UUID()
        let text: String
        let mine: Bool
        var source: String?
    }
    private enum Stage: String { case normal, choose, confirm, edit, create, batch }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var voice = Voice()
    @ObservedObject private var book = MemoryBook.shared
    @ObservedObject private var ai = LLMSettings.shared
    @State private var lines: [Line] = []
    @State private var stage = Stage.normal
    @State private var pendingChanges: [MemoryChange] = []
    @State private var recent: [ConversationPair] = []
    @State private var contextEntries: [Memory] = []
    @State private var contextExpiry = Date.distantPast
    @State private var routeLabel = "本机"
    @State private var references: [Memory] = []
    @State private var saveSnapshot: [Memory]?
    @State private var proposedText: String?
    @State private var focus = ""
    @State private var deadline: Date?
    @State private var running = false
    @State private var input = ""
    @State private var work: Task<Void, Never>?
    @FocusState private var typing: Bool
    let readAloud: Bool
    let voiceFirst: Bool
    @State private var didStart = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                history
                controls
            }
            .padding(.horizontal, 16)
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle("连续对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("结束") { stop(); dismiss() } }
        }
        .task {
            guard !didStart else { return }
            didStart = true
            if voiceFirst { running = true; listen() }
            else { typing = true }
        }
        .onDisappear { stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { stop() }
        }
        .onChange(of: voice.problem) { _, problem in
            if problem != nil { running = false; clearSelection() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                stop()
            }
        }
    }

    private var history: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if lines.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Label(running ? "准备好就说吧" : "从一句话开始", systemImage: "waveform")
                                .font(.title3.bold()).foregroundStyle(Color.pine)
                            Text("直接说想记的事，或问问以前的记录。需要核对时，我会等你确认。")
                                .font(.callout).foregroundStyle(.secondary)
                            if !running {
                                ForEach(["厨房还有什么吃的？", "明天有什么安排？", "总结最近一周的记录"], id: \.self) { example in
                                    Button {
                                        input = example
                                        typing = true
                                    } label: {
                                        HStack {
                                            Text(example)
                                            Spacer()
                                            Image(systemName: "arrow.down.left")
                                        }.padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 15))
                                    }
                                }
                            }
                        }.padding(.top, 10)
                    }
                    ForEach(lines) { line in
                        VStack(alignment: line.mine ? .trailing : .leading, spacing: 5) {
                            Text(line.text).textSelection(.enabled).lineSpacing(4)
                                .foregroundStyle(line.mine ? Color.white : Color.primary)
                                .padding(.horizontal, 15).padding(.vertical, 12)
                                .background(line.mine ? Color(red: 0.02, green: 0.36, blue: 0.32) : Color.card,
                                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            if let source = line.source {
                                Label(source, systemImage: source.hasPrefix("模型 ·") ? "sparkles" : "iphone")
                                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 5)
                            }
                        }
                        .padding(line.mine ? .leading : .trailing, 22)
                        .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
                        .id(line.id)
                    }
                }.padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: lines.last?.id) { _, id in
                if let id { reader.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if let problem = voice.problem { Text(problem).foregroundStyle(.secondary) }
            if work != nil { ProgressView("正在处理…") }
            if running {
                if voice.speaking {
                    Button("打断朗读，继续说", systemImage: "waveform") { voice.stopSpeaking(); listen() }
                        .buttonStyle(.bordered)
                }
                Text(voice.speaking ? "正在朗读，读完会继续听" : voice.phase == .listening ? "正在听…" : "正在准备…")
                    .font(.callout).foregroundStyle(.secondary)
                if !voice.transcript.isEmpty { Text(voice.transcript).lineLimit(3) }
            }
            if stage != .normal && work == nil {
                HStack {
                    Button("取消") { submit("取消") }
                    if stage == .batch { Button("确认全部") { submit("确认全部") } }
                    if stage == .create { Button("确认保存") { submit("确认保存") } }
                    if stage == .edit { Button("确认修改") { submit("确认修改") } }
                    if stage == .confirm {
                        Button("确认删除", role: .destructive) { submit("确认删除") }
                    }
                }.buttonStyle(.bordered)
            }
            if !running {
                HStack {
                    TextField("输入一句话", text: $input, axis: .vertical)
                        .lineLimit(1...4).padding(12).background(Color.card, in: RoundedRectangle(cornerRadius: 18)).focused($typing)
                    Button { submit(input) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).frame(width: 44, height: 44)
                    }.accessibilityLabel("发送")
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.disabled(work != nil)
            }
            Button {
                if running || work != nil { stop() }
                else { typing = false; running = true; listen() }
            } label: {
                Label(running || work != nil ? "停止" : "开始语音对话", systemImage: running || work != nil ? "stop.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, minHeight: 38)
            }.buttonStyle(.borderedProminent)
            Text("\(ai.mode.rawValue) · 说“结束对话”或点停止")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.bottom, 10)
    }

    private func listen() {
        guard running, scenePhase == .active else { stop(); return }
        voice.begin { text in submit(text) }
    }

    private func clearSelection() {
        stage = .normal
        pendingChanges = []
        references = []
        focus = ""
        proposedText = nil
        saveSnapshot = nil
        deadline = nil
    }

    private func resetContext() {
        recent = []
        contextEntries = []
        contextExpiry = .distantPast
    }

    private func stop() {
        resetContext()
        running = false
        work?.cancel()
        work = nil
        voice.cancel()
        voice.stopSpeaking()
        clearSelection()
    }

    private func submit(_ text: String) {
        guard work == nil else { return }
        voice.cancel()
        voice.stopSpeaking()
        input = ""
        routeLabel = "本机"
        if contextExpiry <= Date() {
            resetContext()
            if stage == .normal { clearSelection() }
        }
        lines.append(Line(text: text, mine: true))
        work = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let reply: String
            do { reply = try await respond(text) }
            catch {
                guard !Task.isCancelled else { return }
                clearSelection()
                reply = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            work = nil
            if !lines.isEmpty && !reply.hasPrefix("对话已结束") && !reply.hasPrefix("已取消") {
                if ai.configuration.shareContext {
                    let short = reply.components(separatedBy: "\n候选原文摘录")[0]
                    recent = ConversationPair.filtered(recent + [ConversationPair(user: text, assistant: short)])
                }
                if !references.isEmpty { contextEntries = references }
                contextExpiry = Date().addingTimeInterval(300)
            }
            lines.append(Line(text: reply, mine: false, source: routeLabel))
            guard running else { return }
            if readAloud { voice.speak(reply) { listen() } }
            else { listen() }
        }
    }

    private func confirm(_ item: Memory) -> String {
        references = [item]
        stage = .confirm
        deadline = Date().addingTimeInterval(90)
        return "要删除这条记录吗？\n\(item.timestamp)，\(item.text)\n请说“确认删除”或“取消”。"
    }

    private func choose(_ items: [Memory]) -> String {
        if items.count == 1, let item = items.first { return confirm(item) }
        clearSelection()
        guard !items.isEmpty else { return "没有找到能明确匹配的记录。请换个关键词。" }
        references = Array(items.prefix(3))
        stage = .choose
        let list = references.enumerated().map { "第\($0.offset + 1)条，\($0.element.timestamp)，\($0.element.text)" }
        return "找到多条记录。请说第几条，或说取消。\n" + list.joined(separator: "\n")
    }

    private func preview(_ item: Memory, text: String, name: String = "") -> String {
        guard text != item.text else { return "内容相同，记录没有变化。" }
        references = [item]
        proposedText = text
        focus = name
        stage = .edit
        deadline = Date().addingTimeInterval(90)
        return "原记录，\(item.text)\n准备改为，\(text)\n请说“确认修改”或“取消”。"
    }

    private func previewBatch(_ changes: [MemoryChange]) throws -> String {
        guard (1...8).contains(changes.count) else { throw BookError.lookup }
        clearSelection()
        pendingChanges = changes
        stage = .batch
        saveSnapshot = book.entries
        deadline = Date().addingTimeInterval(90)
        let list = changes.enumerated().map { "\($0.offset + 1). \($0.element.preview)" }.joined(separator: "\n")
        return "请核对以下 \(changes.count) 条记录。\n" + list + "\n说“确认全部”一起写入，或说“取消”。"
    }

    private func respond(_ text: String) async throws -> String {
        if stage == .batch, (deadline ?? .distantPast) > Date(), let saveSnapshot,
           book.entries == saveSnapshot, let revised = try book.correctBatch(text, changes: pendingChanges) {
            return try previewBatch(revised)
        }
        let action = try book.conversationTurn(text, state: stage.rawValue, references: references, focus: focus)
        switch action.kind {
        case "batch": return try previewBatch(action.changes)
        case "commitBatch":
            guard stage == .batch, let saveSnapshot, (deadline ?? .distantPast) > Date() else {
                clearSelection()
                return "确认已过期，请重新说一遍。"
            }
            let written = try book.applyChanges(pendingChanges, snapshot: saveSnapshot)
            clearSelection()
            resetContext()
            references = written
            return "已保存 \(written.count) 条记录。\n" + written.map(\.text).joined(separator: "\n")
        case "end":
            resetContext()
            running = false
            clearSelection()
            return "对话已结束。"
        case "cancel":
            resetContext()
            clearSelection()
            return "已取消，记录没有变化。"
        case "hint":
            return action.text
        case "known", "repeat":
            guard book.entries.indices.contains(action.index) else { throw BookError.changed }
            clearSelection()
            references = [book.entries[action.index]]
            if action.kind == "repeat" { return "按刚才的记录，\(references[0].text)" }
            return "已经记过了，\(references[0].text)"
        case "suggest":
            clearSelection()
            stage = .create
            saveSnapshot = book.entries
            proposedText = action.text
            deadline = Date().addingTimeInterval(90)
            return "要记下这件事吗？\n\(action.text)\n请说“确认保存”或“取消”。"
        case "create":
            guard stage == .create, let proposedText, (deadline ?? .distantPast) > Date() else {
                clearSelection()
                return "确认已过期，请重新说一遍。"
            }
            guard let saveSnapshot, book.entries == saveSnapshot else { throw BookError.changed }
            return try remember(proposedText)
        case "preview":
            guard book.entries.indices.contains(action.index) else { throw BookError.changed }
            return preview(book.entries[action.index], text: action.text, name: action.focus)
        case "apply":
            guard stage == .edit, references.count == 1, let proposedText,
                  (deadline ?? .distantPast) > Date() else {
                clearSelection()
                return "确认已过期，请重新提出修改。"
            }
            let updated = try book.update(references[0], to: proposedText)
            stage = .normal
            self.proposedText = nil
            deadline = nil
            references = [updated]
            return "已更新，\(updated.text)"
        case "history", "undo":
            guard references.count == 1, let item = references.first, book.entries.contains(item) else {
                return "请先查出一条明确的记录，再查看历史或撤销修改。"
            }
            guard let versions = item.history, let previous = versions.first else { return "这条记录还没有修改历史。" }
            if action.kind == "undo" { return preview(item, text: previous.text) }
            let recent = versions.prefix(3).map { "\(Memory.timestamp($0.date))，\($0.text)" }
            return "当前记录，\(item.text)\n最近的历史版本，\n" + recent.joined(separator: "\n")
        case "remove":
            let item = references.first
            let authorized = stage == .confirm && references.count == 1 && (deadline ?? .distantPast) > Date()
            clearSelection()
            guard authorized, let item else { return "确认已过期，请重新选择记录。" }
            try book.remove(item)
            resetContext()
            lines.removeAll()
            return "已删除这条记录。"
        case "save":
            return try remember(action.text)
        case "ask":
            clearSelection()
            let answer = try await book.ask(action.text)
            try Task.checkCancellation()
            if !answer.approximate {
                references = Array(answer.matches.prefix(3))
                focus = answer.focus ?? ""
            }
            let summarize = text.range(of: "总结|汇总|概括|整理|回顾", options: .regularExpression) != nil
            let recommendation = text.range(of: "凑合吃|怎么做|做什么菜|吃点啥好|吃点什么|哪个(做起来)?最快|怎么搭配", options: .regularExpression) != nil
            let direct = !answer.approximate && (!answer.matches.isEmpty || answer.summary != nil)
            if direct && (!ai.shareCandidates || (!summarize && !recommendation && !ai.prioritize)) { return answer.spoken }
            return try await modelFallback(text, local: answer)
        case "find":
            let matches = try book.deletionMatches(action.text)
            if !matches.isEmpty { return choose(matches) }
            return try await modelFallback(text, local: nil)
        case "choose":
            return choose(references)
        case "select":
            if references.indices.contains(action.index) { return confirm(references[action.index]) }
            fallthrough
        case "missing":
            clearSelection()
            return "没有对应的记录，请先查询，或说“删除关于某件事的记录”。"
        default:
            clearSelection()
            return "请说“记一下”加内容，直接提问，或指定一条要删除的记录。"
        }
    }

    private func remember(_ text: String) throws -> String {
        clearSelection()
        let relative = text.range(of: "今天|明天|后天|明早|明晚|今晚|昨天|前天|这周|下周", options: .regularExpression) != nil
        if let existing = book.entries.first(where: { $0.text == text && (!relative || Calendar.current.isDateInToday($0.currentDate)) }) {
            references = [existing]
            return "已经有相同的记录，未重复保存。"
        }
        let item = try book.save(text)
        references = [item]
        return "已记下，\(item.text)"
    }

    private func modelFallback(_ input: String, local: Answer?) async throws -> String {
        let fallback = local?.spoken ?? "没有找到对应记录，请换个说法。"
        let config = ai.configuration
        guard config.enabled, ModelPrivacy.allowed(input) else { return fallback }
        let snapshot = book.entries
        let report = input.range(of: "总结|汇总|概括|整理|回顾", options: .regularExpression) != nil
        let followUp = input.range(of: "^(那|它|这个|这些|哪个|怎么|就吃|就用|刚才|上面|还剩|还有|换一个|第二个|第一个|行，就|行就)", options: .regularExpression) != nil
        var related = local?.matches ?? []
        if followUp && config.shareContext { related += contextEntries.filter { snapshot.contains($0) } }
        let candidates = config.shareCandidates ? try book.llmCandidates(for: input, related: related,
            limit: report && config.extendedSummary ? 24 : 8) : []
        if report && candidates.isEmpty { return fallback }
        if local == nil && candidates.isEmpty { return fallback }
        let history = config.shareContext && !report && local != nil ? recent : []
        let hasLocalAnswer = local.map { !$0.approximate && (!$0.matches.isEmpty || $0.summary != nil) } ?? false
        do {
            var actions: [LLMAction] = []
            for start in stride(from: 0, to: max(1,candidates.count), by: 8) {
                try Task.checkCancellation()
                guard config == ai.configuration, snapshot == book.entries else { return "记录或设置有变化，请重新提问。" }
                let batch = Array(candidates.dropFirst(start).prefix(8))
                let response = try await LLMClient.shared.interpret(message: input, candidates: batch, configuration: config, history: history)
                try Task.checkCancellation()
                guard config == ai.configuration, snapshot == book.entries else { return "记录或设置有变化，请重新提问。" }
                actions.append(response)
            }
            guard let action = actions.first else { return fallback }
            func modelReply(_ text: String) -> String {
                routeLabel = "模型 · \(actions.count) 次请求"
                return text
            }
            if actions.count > 1 {
                guard report, actions.allSatisfy({ ["summarize", "query"].contains($0.intent) && !$0.reply.isEmpty }) else { return fallback }
                let sections = actions.enumerated().map { index, part in
                    let source = candidates[index * 8]
                    return "第\(index+1)组 · \(part.reply)\n原文示例 · \(source.text.prefix(70))"
                }
                return modelReply("已分组汇总 \(candidates.count) 条候选，匹配共 \(local?.matches.count ?? 0) 条。\n" + sections.joined(separator: "\n"))
            }
            if hasLocalAnswer && !["query", "summarize"].contains(action.intent) { routeLabel = "本机回答"; return fallback }
            if report && !["query", "summarize", "clarify"].contains(action.intent) { return fallback }
            if local == nil && action.intent != "delete" { return fallback }
            let target = candidates.first { $0.id.uuidString == action.targetMemoryID }
            let proposed = action.proposedText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            switch action.intent {
            case "batch":
                return modelReply(try previewBatch(action.reviewedBatch(candidates: candidates)))
            case "save":
                guard action.confidence >= 0.8, action.requiresConfirmation, ModelPrivacy.allowed(proposed) else { return fallback }
                clearSelection()
                stage = .create
                saveSnapshot = snapshot
                proposedText = proposed
                deadline = Date().addingTimeInterval(90)
                return modelReply("模型建议保存，\(proposed)\n请说“确认保存”或“取消”。")
            case "update":
                guard action.confidence >= 0.8, action.requiresConfirmation, let target, ModelPrivacy.allowed(proposed) else { return fallback }
                return modelReply("模型建议修改。" + preview(target, text: proposed))
            case "delete":
                guard input.contains("删") || input.contains("忘掉"), action.confidence >= 0.9,
                      action.requiresConfirmation, let target else { return fallback }
                return modelReply(confirm(target))
            case "query", "summarize":
                guard !candidates.isEmpty, !action.reply.isEmpty else { return fallback }
                contextEntries = candidates
                let sources = candidates.prefix(3).map { "\($0.timestamp)  \($0.text.prefix(80))" }
                return modelReply("模型收到\(candidates.count)条候选记录，请核对。\n" + action.reply + "\n候选原文摘录\n" + sources.joined(separator: "\n"))
            case "clarify":
                return modelReply("模型想确认，" + action.reply)
            default: return fallback
            }
        } catch {
            try Task.checkCancellation()
            routeLabel = "模型不可用 · 已用本机"
            return "模型暂时不可用。" + fallback
        }
    }
}
