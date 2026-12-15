import SwiftUI
import UIKit
import Combine
import AVFoundation

@main
struct EchoMemoApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .tint(Color.pine)
        }
    }
}

private extension Color {
    static let pine = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.45, green: 0.86, blue: 0.77, alpha: 1)
            : UIColor(red: 0.02, green: 0.38, blue: 0.34, alpha: 1)
    })
    static let paper = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.06, green: 0.11, blue: 0.11, alpha: 1)
            : UIColor(red: 0.96, green: 0.97, blue: 0.95, alpha: 1)
    })
}

private enum Mode: String, CaseIterable, Identifiable {
    case remember = "记一件事", ask = "问一问"
    var id: Self { self }
    var symbol: String { self == .remember ? "bookmark" : "text.bubble" }
    var example: String { self == .remember ? "我把护照放在书柜第二层了" : "我的护照放哪儿了？" }
}

private struct Draft: Identifiable {
    let id = UUID()
    let mode: Mode
    let original: Memory?
    let text: String
}

@MainActor
private struct HomeView: View {
    @ObservedObject private var book = MemoryBook.shared
    @StateObject private var voice = Voice()
    @Environment(\.scenePhase) private var scenePhase
    @State private var mode = Mode.remember
    @State private var answer: Answer?
    @State private var savedID: UUID?
    @State private var draft: Draft?
    @State private var pendingDeletion: Memory?
    @State private var message: String?
    @State private var showHelp = false
    @State private var readAloud = true
    @State private var lastInput = ""

    private var busy: Bool { voice.phase != .idle }
    private var rows: [Memory] { answer?.matches ?? book.entries }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                if book.readFailed {
                    Text(BookError.read.localizedDescription)
                    Button("重新读取") { book.reload() }
                } else {
                    recorder
                    if let problem = voice.problem {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                        if voice.denied, let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("前往设置", destination: url)
                        }
                    }
                    if !busy {
                        resultsHeader
                        if rows.isEmpty {
                            emptyState
                        } else {
                            ForEach(rows) { item in memoryRow(item) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .background(Color.paper.ignoresSafeArea())
        .sheet(isPresented: $showHelp) { HelpView() }
        .sheet(item: $draft) { draft in
            EntryView(draft: draft) { text in
                try submit(text, original: draft.original)
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
        .confirmationDialog("删除这条记录？", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { item in
            Button("删除", role: .destructive) {
                do {
                    try book.remove(item)
                    voice.stopSpeaking()
                    answer = nil
                } catch { message = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: { Text($0.text) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                voice.cancel()
                voice.stopSpeaking()
            } else if phase == .active && book.readFailed { book.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            guard let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  kind == AVAudioSession.InterruptionType.began.rawValue else { return }
            voice.stopSpeaking()
            if voice.phase == .listening || voice.phase == .finishing {
                voice.cancel()
                message = "录音已中断，这次内容没有提交。"
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").foregroundStyle(Color.pine).font(.title2.bold())
            Text("随声记").font(.title.bold())
            Spacer()
            if voice.speaking && answer == nil {
                Button { voice.stopSpeaking() } label: {
                    Image(systemName: "stop.circle").font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("停止朗读")
            }
            Button {
                readAloud.toggle()
                if !readAloud { voice.stopSpeaking() }
            } label: {
                Image(systemName: readAloud ? "speaker.wave.2" : "speaker.slash")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(readAloud ? "关闭自动朗读" : "开启自动朗读")
            Button { showHelp = true } label: {
                Image(systemName: "questionmark.circle").font(.title2).frame(width: 44, height: 44)
            }
            .accessibilityLabel("使用帮助和隐私")
            .disabled(busy)
        }
    }

    private var recorder: some View {
        VStack(spacing: 18) {
            HStack(spacing: 0) {
                ForEach(Mode.allCases) { option in
                    Button {
                        if mode != option {
                            reset()
                            mode = option
                        }
                    } label: {
                        Label(option.rawValue, systemImage: option.symbol)
                            .font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(mode == option ? Color.white : .secondary)
                            .background(mode == option ? Color(red: 0.03, green: 0.37, blue: 0.33) : .clear, in: Capsule())
                    }
                    .accessibilityAddTraits(mode == option ? .isSelected : [])
                }
            }
            .disabled(busy)
            .padding(4).background(Color.pine.opacity(0.08), in: Capsule())

            Text(prompt).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if busy && !voice.transcript.isEmpty {
                Text(voice.transcript).multilineTextAlignment(.center).textSelection(.enabled)
            } else if !busy {
                Text("比如「\(mode.example)」").font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.top, -9)
            }
            ZStack {
                WaveDecoration(listening: voice.phase == .listening)
                Button(action: microphone) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: voice.phase == .listening
                            ? [.orange, .red] : [Color(red: 0.11, green: 0.63, blue: 0.52), Color(red: 0.02, green: 0.34, blue: 0.32)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        if voice.phase == .requesting || voice.phase == .finishing {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: busy ? "stop.fill" : "mic.fill")
                                .font(.system(size: 36, weight: .medium)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 92, height: 92)
                    .shadow(color: Color.pine.opacity(0.2), radius: 10, y: 5)
                    .padding(10).background(Color.pine.opacity(0.08), in: Circle())
                }
                .disabled(voice.phase == .requesting || voice.phase == .finishing)
                .accessibilityLabel(busy ? "结束并提交" : "语音\(mode.rawValue)")
            }
            if busy {
                Button("取消录音") { voice.cancel() }.frame(minHeight: 40)
            } else {
                Button {
                    let text = voice.transcript.isEmpty ? lastInput : voice.transcript
                    voice.stopSpeaking()
                    voice.cancel()
                    draft = Draft(mode: mode, original: nil, text: text)
                } label: {
                    Label(voice.transcript.isEmpty && lastInput.isEmpty ? "键盘输入" : "确认文字", systemImage: "keyboard")
                        .font(.subheadline.weight(.medium)).frame(minHeight: 40)
                }
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 28))
    }

    private var prompt: String {
        switch voice.phase {
        case .idle: return mode == .remember ? "点一下，说出要记的事" : "点一下，问问以前的记录"
        case .requesting: return "正在准备麦克风…"
        case .listening: return "正在听，停顿后自动提交"
        case .finishing: return "正在识别…"
        }
    }

    private var resultsHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let answer {
                Text("你问「\(answer.question)」").font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                Text(answer == nil ? "最近记录" : "相关记录").font(.headline)
                Text("\(rows.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if let answer {
                    Button {
                        if voice.speaking { voice.stopSpeaking() } else { voice.speak(answer.spoken) }
                    } label: {
                        Image(systemName: voice.speaking ? "stop.circle" : "speaker.wave.2.circle").font(.title2)
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel(voice.speaking ? "停止朗读" : "朗读回答")
                    Button("看全部") { reset() }.font(.subheadline)
                }
            }
        }.padding(.top, 6)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            if answer != nil {
                Text("没有找到相关记录").font(.headline)
                Text("换个说法试试，或只说关键词，比如“护照”。").foregroundStyle(.secondary)
            } else {
                Label("也可以用 Siri", systemImage: "sparkles").foregroundStyle(Color.pine).font(.headline)
                Text("说“用随声记记一件事”，再告诉 Siri 想记住的内容。以后说“问问随声记”就能提问。")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .background(Color.pine.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
    }

    private func memoryRow(_ item: Memory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if savedID == item.id {
                    Label("已保存", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                }
                Text(item.timestamp).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("朗读", systemImage: "speaker.wave.2") { voice.speak(item.text) }
                    Button("编辑", systemImage: "pencil") {
                        voice.stopSpeaking()
                        draft = Draft(mode: .remember, original: item, text: item.text)
                    }
                    Button("删除", systemImage: "trash", role: .destructive) { pendingDeletion = item }
                } label: {
                    Image(systemName: "ellipsis").font(.body.bold()).frame(width: 44, height: 38)
                }.accessibilityLabel("记录选项")
            }.font(.caption)
            Text(item.text).font(.body).lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }

    private func reset() {
        voice.stopSpeaking()
        voice.cancel()
        answer = nil
        savedID = nil
        lastInput = ""
    }

    private func microphone() {
        if voice.phase == .listening {
            voice.finish()
            return
        }
        reset()
        voice.begin { text in
            do { try submit(text) }
            catch {
                lastInput = text
                message = error.localizedDescription
            }
        }
    }

    private func submit(_ text: String, original: Memory? = nil) throws {
        if mode == .remember || original != nil {
            savedID = try book.save(text, replacing: original?.id).id
            answer = nil
            if readAloud { voice.speak(original == nil ? "记住了。" : "已修改。") }
        } else {
            let result = try book.ask(text)
            savedID = nil
            answer = result
            if readAloud { voice.speak(result.spoken) }
        }
        lastInput = ""
    }
}

private struct WaveDecoration: View {
    let listening: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !listening || reduceMotion)) { timeline in
            Canvas { context, size in
                let phase = listening ? timeline.date.timeIntervalSinceReferenceDate * 6 : 0
                let count = Int(size.width / 16)
                for index in 0..<count {
                    let distance = 65 + CGFloat(index) * 7
                    guard distance < size.width / 2 - 2 else { break }
                    let amplitude = 0.35 + 0.65 * abs(sin(Double(index) * 1.23 + phase))
                    let height = (size.width / 2 - distance) * 0.55 * CGFloat(amplitude) + 5
                    for x in [size.width / 2 - distance, size.width / 2 + distance] {
                        let rect = CGRect(x: x - 1.7, y: (size.height - height) / 2, width: 3.4, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.pine.opacity(0.35)))
                    }
                }
            }
        }
        .frame(height: 100).allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct EntryView: View {
    let draft: Draft
    let save: (String) throws -> Void
    @State private var text: String
    @State private var problem: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(draft: Draft, save: @escaping (String) throws -> Void) {
        self.draft = draft
        self.save = save
        _text = State(initialValue: draft.text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(draft.mode.example, text: $text, axis: .vertical)
                        .lineLimit(4...12).focused($focused)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) }
                }
            }
            .navigationTitle(draft.original == nil ? draft.mode.rawValue : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.mode == .remember ? "保存" : "提问") {
                        do {
                            try save(text)
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}

private struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("语音记事") {
                    Text("选“记一件事”，点麦克风说一句话。停顿约两秒半或点停止后会自动保存。每次最多录入 55 秒。")
                    Text("点记录右上角的“…”可以修改识别错误、朗读或删除。")
                }
                Section("查找和朗读") {
                    Text("选“问一问”，说出人名、物品或时间，例如“妈妈的生日是几号”。也可以直接问“生日”。")
                    Text("按关键词和日期查找原文，最多朗读前三条。原话里的“明天”是相对于记录当天而言的。如果查不到，可以换用记录里的原词。")
                    Text("首页扬声器按钮控制本次使用时的自动朗读。")
                }
                Section("通过 Siri") {
                    Text("说“用随声记记一件事”或“问问随声记”，再根据提示说出内容。锁屏时可能需要先解锁。")
                }
                Section("数据与隐私") {
                    Text("记录以文字形式保存在本机，App 不保存录音。删除 App 会移除本地记录。")
                    Text("App 优先在本机识别普通话。如果设备不支持本机识别，音频可能发送给 Apple 处理。Siri 遵循系统设置。你也可以只用键盘。")
                }
            }
            .navigationTitle("使用帮助")
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
