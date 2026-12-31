import SwiftUI
import AppIntents
import UIKit
import Combine
import AVFoundation
import UserNotifications

private final class ReminderPresentation: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderPresentation()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}

@main
struct EchoMemoApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = ReminderPresentation.shared
        MemoShortcuts.updateAppShortcutParameters()
    }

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
    @State private var searchTask: Task<Void, Never>?
    @State private var savedID: UUID?
    @State private var draft: Draft?
    @State private var pendingDeletion: Memory?
    @State private var historyItem: Memory?
    @State private var message: String?
    @State private var showManager = false
    @State private var showHelp = false
    @State private var showConversation = false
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
                    if let searchTask {
                        HStack {
                            ProgressView("正在查找相关记录…")
                            Spacer()
                            Button("取消") {
                                searchTask.cancel()
                                self.searchTask = nil
                            }
                        }.padding()
                    } else {
                        recorder
                    }
                    if let problem = voice.problem {
                        Text(problem).font(.callout).foregroundStyle(.secondary)
                        if voice.denied, let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("前往设置", destination: url)
                        }
                    }
                    if !busy && searchTask == nil {
                        resultsHeader
                        if rows.isEmpty && answer?.summary == nil {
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
        .sheet(isPresented: $showManager) { ManagerView() }
        .sheet(isPresented: $showHelp) { HelpView() }
        .sheet(isPresented: $showConversation) { ConversationView(readAloud: readAloud) }
        .sheet(item: $historyItem) { original in
            RevisionView(item: original) { text in
                savedID = try book.update(original, to: text).id
                answer = nil
            }
        }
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
                searchTask?.cancel()
                searchTask = nil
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
            Button {
                reset()
                showConversation = true
            } label: {
                Label("连续对话", systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(.borderedProminent).disabled(busy)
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
                if let summary = answer.summary { Text(summary).font(.headline).foregroundStyle(Color.pine) }
            }
            HStack {
                Text(answer == nil ? "最近记录" : (answer?.approximate == true ? "可能相关 · 请核对" : "相关记录")).font(.headline)
                Text("\(rows.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if answer == nil {
                    Button { reset(); showManager = true } label: {
                        Label("管理记忆", systemImage: "tray.full").font(.subheadline.weight(.medium))
                    }
                }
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
                Text("试试“用随声记记一下”或“问问随声记”，等 Siri 追问再说内容。点右上角的问号可查看快捷指令。")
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
                Text((item.edited == nil ? "" : "已更新 · ") + item.timestamp).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("朗读", systemImage: "speaker.wave.2") { voice.speak(item.text) }
                    if item.history?.isEmpty == false {
                        Button("修改历史", systemImage: "clock.arrow.circlepath") {
                            voice.stopSpeaking()
                            historyItem = item
                        }
                    }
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
            if let original { savedID = try book.update(original, to: text).id }
            else { savedID = try book.save(text).id }
            answer = nil
            if readAloud { voice.speak(original == nil ? "记住了。" : "已修改。") }
        } else {
            voice.stopSpeaking()
            searchTask?.cancel()
            savedID = nil
            answer = nil
            searchTask = Task { @MainActor in
                defer { if !Task.isCancelled { searchTask = nil } }
                do {
                    let result = try await book.ask(text)
                    guard !Task.isCancelled else { return }
                    answer = result
                    if readAloud && scenePhase == .active { voice.speak(result.spoken) }
                } catch {
                    if !Task.isCancelled {
                        lastInput = text
                        message = error.localizedDescription
                    }
                }
            }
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

private struct RevisionView: View {
    let item: Memory
    let restore: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pending: String?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section("当前内容") { Text(item.text) }
                if let problem { Text(problem).foregroundStyle(.red) }
                Section("以前的版本（最多保留 10 个）") {
                    ForEach(item.history ?? [], id: \.date) { revision in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Memory.timestamp(revision.date)).font(.caption).foregroundStyle(.secondary)
                            Text(revision.text)
                            Button("恢复这个版本") { pending = revision.text }
                                .buttonStyle(.borderless).disabled(revision.text == item.text)
                        }.padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("修改历史")
            .toolbar { Button("完成") { dismiss() } }
            .alert("恢复为这个版本？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { text in
                Button("恢复") {
                    do { try restore(text); dismiss() }
                    catch { problem = error.localizedDescription }
                }
                Button("取消", role: .cancel) {}
            } message: { Text($0) }
        }
    }
}

private struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var status = SemanticSearch.Status.checking
    @State private var downloading = false

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        return "\(version)（构建 \(build)）"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("EchoMemo 版本", value: versionLabel)
                    NavigationLink { AISettingsView() } label: {
                        Label("大语言模型", systemImage: "sparkles")
                    }
                    NavigationLink { BackupView() } label: {
                        Label("备份与恢复", systemImage: "externaldrive")
                    }
                }
                Section("管理记忆") {
                    Text("在首页点“管理记忆”，按类别查看记录，核对不同位置或数量。点任意一条可以编辑或设置一次性提醒。")
                    Text("在连续对话里说“把牛奶加入购物清单”，确认保存后可问“我还要买什么”。在管理记忆里点圆圈标记为已购，再点一次恢复。")
                }
                Section("多轮对话与批量操作") {
                    Text("试试“喝了一瓶牛奶，吃了一个鸡蛋”，或说“护照在抽屉里，明天上午去看牙”。先核对整组改动，再说“确认全部”。说“取消”不写入。")
                    Text("大语言模型设置里有离线、智能混合和 AI 优先。直连时可自愿附带最近 3 轮对话，帮助理解“哪个最快”“就吃这个”等追问。")
                }
                Section("自然对话") {
                    Text("直接说“护照在抽屉里”或“厨房有三袋泡面”，核对后说“确认保存”。再说“护照换到保险柜里了”或“厨房还剩一袋泡面”，核对后说“确认修改”。也可以说“取消”。")
                    Text("说“今天媳妇买了两提牛奶放冰箱了”，核对库存和补货信息。也可以说“明天下午三点跟小王开会”或“总结最近一周的记录”。")
                    Text("如果是其他类型的记录，可以用“记一下”明确保存。")
                }
                Section("更新记忆") {
                    Text("在连续对话里说“记一下，厨房有五袋泡面”，再说“吃了两袋泡面”。核对前后内容并说“确认修改”。问“泡面还剩几袋”可查余量。")
                    Text("查到一条记录后，可说“把这条改成”加完整新内容，或说“撤销修改”。点记录的“…”可查看和恢复最近 10 个历史版本。删除记录也会删除它的历史。")
                }
                Section("语音记事") {
                    Text("点“连续对话”再点“开始语音对话”。先说“记一下，厨房有两袋泡面”，等回答后问“还有什么吃的”。说“删除刚才那条”，核对原文后说“确认删除”或“取消”。对话期间会继续听下一句，说“结束对话”即可停止。")
                    Text("选“记一件事”，点麦克风说一句话。停顿约两秒半或点停止后会自动保存。每次最多录入 55 秒。")
                    Text("点记录右上角的“…”可以修改识别错误、朗读或删除。")
                }
                Section("查找和朗读") {
                    Text("选“问一问”，说出人名、物品或时间，例如“妈妈的生日是几号”。也可以直接问“生日”。")
                    Text("记下“移动电源在背包里”后，可以问“我的充电宝搁哪儿了”。同义词和不同词序也能查，最多朗读前三条。记录中的“明天”按记录当天计算。")
                    Text("记下“厨房有两袋泡面”，可以问“厨房还有什么吃的”。也可以问“冰箱里有哪些水果”。回答会引用原记录，请留意记录时间。")
                    Text("首页扬声器按钮控制本次使用时的自动朗读。")
                }
                Section("本机语义搜索") {
                    switch status {
                    case .checking: Text("正在检查中文模型…")
                    case .ready: Label("中文模型已就绪", systemImage: "checkmark.circle")
                    case .needsDownload, .failed:
                        if status == .failed { Text("暂时无法加载模型，请检查网络后重试。") }
                        Button(downloading ? "正在准备…" : "下载并启用中文模型") {
                            downloading = true
                            Task {
                                status = await SemanticSearch.shared.status(download: true)
                                downloading = false
                            }
                        }.disabled(downloading)
                    case .unavailable: Text("此设备暂不提供中文模型。")
                    }
                    Text("同义词和日期查询随时可用。模型就绪后，查不到时还会在本机比较含义，显示最多三条“可能相关”的原话，只朗读第一条。模型由系统提供，记录不随下载发送。")
                }
                Section("通过 Siri") {
                    Text("先解锁手机，说“用随声记记一下”或“问问随声记”，等 Siri 追问后再说内容。也可以把“随声记”换成“Echo Memo”。")
                    ShortcutsLink(action: { MemoShortcuts.updateAppShortcutParameters() })
                    Text("唤起不准时，在系统“快捷指令”中新建两条个人指令，分别添加 EchoMemo 的“记一件事”和“问一件事”。把输入设为“每次询问”，命名为“帮我存个事”和“翻翻我的记录”。以后直接对 Siri 说指令名。")
                }
                Section("数据与隐私") {
                    Text("记录以文字形式保存在本机，App 不保存录音。删除 App 会移除本地记录。")
                    Text("App 优先在本机识别普通话。如果设备不支持本机识别，音频可能发送给 Apple 处理。Siri 遵循系统设置。你也可以只用键盘。")
                }
            }
            .navigationTitle("使用帮助")
            .task { status = await SemanticSearch.shared.status() }
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}
