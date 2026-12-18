import SwiftUI
import AVFoundation
import Combine

@MainActor
struct ConversationView: View {
    private struct Line: Identifiable {
        let id = UUID()
        let text: String
        let mine: Bool
    }
    private enum Stage: String { case normal, choose, confirm }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var voice = Voice()
    @ObservedObject private var book = MemoryBook.shared
    @State private var lines: [Line] = []
    @State private var stage = Stage.normal
    @State private var references: [Memory] = []
    @State private var deadline: Date?
    @State private var running = false
    @State private var input = ""
    @State private var work: Task<Void, Never>?
    @FocusState private var typing: Bool
    let readAloud: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                history
                controls
            }
            .padding(.horizontal, 16)
            .navigationTitle("连续对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("结束") { stop(); dismiss() } }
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
                    Text("说“记一下”来保存，直接提问来查找。要删除，请说“删掉刚才那条”或“删除关于护照的记录”。")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(lines) { line in
                        Text(line.text).textSelection(.enabled)
                            .padding(12)
                            .background(line.mine ? Color.accentColor.opacity(0.14) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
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
                Text(voice.speaking ? "正在朗读，读完会继续听" : voice.phase == .listening ? "正在听…" : "正在准备…")
                    .font(.callout).foregroundStyle(.secondary)
                if !voice.transcript.isEmpty { Text(voice.transcript).lineLimit(3) }
            }
            if stage != .normal && work == nil {
                HStack {
                    Button("取消删除") { submit("取消") }
                    if stage == .confirm {
                        Button("确认删除", role: .destructive) { submit("确认删除") }
                    }
                }.buttonStyle(.bordered)
            }
            if !running {
                HStack {
                    TextField("输入一句话", text: $input, axis: .vertical)
                        .lineLimit(1...4).textFieldStyle(.roundedBorder).focused($typing)
                    Button("发送") { submit(input) }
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
            Text("语音模式会自动接着听。说“结束对话”或点停止。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.bottom, 10)
    }

    private func listen() {
        guard running, scenePhase == .active else { stop(); return }
        voice.begin { text in submit(text) }
    }

    private func clearSelection() {
        stage = .normal
        references = []
        deadline = nil
    }

    private func stop() {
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
            lines.append(Line(text: reply, mine: false))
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

    private func respond(_ text: String) async throws -> String {
        let action = try book.conversationTurn(text, state: stage.rawValue, references: references)
        switch action.kind {
        case "end":
            running = false
            clearSelection()
            return "对话已结束。"
        case "cancel":
            clearSelection()
            return "已取消，没有删除记录。"
        case "remove":
            let item = references.first
            let authorized = stage == .confirm && references.count == 1 && (deadline ?? .distantPast) > Date()
            clearSelection()
            guard authorized, let item else { return "确认已过期，请重新选择记录。" }
            try book.remove(item)
            lines.removeAll()
            return "已删除这条记录。"
        case "save":
            let item = try book.save(action.text)
            references = [item]
            return "已记下，\(item.text)"
        case "ask":
            clearSelection()
            let answer = try await book.ask(action.text)
            try Task.checkCancellation()
            if !answer.approximate { references = Array(answer.matches.prefix(3)) }
            return answer.spoken
        case "find":
            return choose(try book.deletionMatches(action.text))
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
}
