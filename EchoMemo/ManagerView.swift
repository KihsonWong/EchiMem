import SwiftUI
import UserNotifications

@MainActor
struct ManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var book = MemoryBook.shared
    @State private var report = MemoryInsights()
    @State private var reminders: [UUID: Date] = [:]
    @State private var filter = "全部"
    @State private var search = ""
    @State private var newItem = ""
    @State private var message: String?
    private let filters = ["全部", "待核对", "提醒", "购物清单", "库存", "物品位置", "人物", "日程", "其他"]

    private var rows: [Memory] {
        book.entries.filter { entry in
            guard search.isEmpty || entry.text.localizedStandardContains(search) else { return false }
            switch filter {
            case "全部": return true
            case "待核对": return report.conflicts.contains(entry.id)
            case "提醒": return reminders[entry.id] != nil
            default: return report.categories[entry.id] == filter
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { SyncView() } label: { Label("手动云同步", systemImage: "icloud") }
                    Picker("查看", selection: $filter) { ForEach(filters, id: \.self) { Text($0) } }
                    if !report.conflicts.isEmpty && filter != "待核对" {
                        Button { filter = "待核对"; search = "" } label: {
                            Label("\(report.conflicts.count) 条记录可能矛盾，点此核对", systemImage: "exclamationmark.triangle")
                        }
                    }
                }
                if filter == "购物清单" {
                    HStack {
                        TextField("输入一件要买的东西", text: $newItem)
                        Button("加入") { addItem() }.disabled(newItem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section {
                    if rows.isEmpty { Text("没有符合条件的记录").foregroundStyle(.secondary) }
                    ForEach(rows) { item in
                        HStack(spacing: 12) {
                            if report.categories[item.id] == "购物清单" {
                                let purchased = item.text.hasPrefix("已购：")
                                Button {
                                    do { try book.toggleShopping(item) }
                                    catch { message = error.localizedDescription }
                                } label: {
                                    Image(systemName: purchased ? "checkmark.circle.fill" : "circle").font(.title2)
                                }.buttonStyle(.borderless).accessibilityLabel(purchased ? "改为待购" : "标为已购")
                            }
                            NavigationLink {
                                MemoryDetail(item: item, reminder: reminders[item.id])
                            } label: { row(item) }
                        }
                    }
                } header: { Text("\(filter) · \(rows.count) 条") }
                  footer: { Text("类别和矛盾提示由本机规则推断。请结合原文和时间核对。点记录可编辑或设置本机提醒。") }
            }
            .navigationTitle("管理记忆")
            .searchable(text: $search, prompt: "按原文筛选")
            .toolbar { Button("完成") { dismiss() } }
            .task(id: book.entries) {
                do { report = try book.insights() } catch { message = error.localizedDescription }
                let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
                guard !Task.isCancelled else { return }
                var times: [UUID: Date] = [:]
                for request in requests {
                    if let id = UUID(uuidString: request.identifier), let trigger = request.trigger as? UNCalendarNotificationTrigger {
                        times[id] = trigger.nextTriggerDate()
                    }
                }
                reminders = times
            }
            .alert("请核对", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") {}
            } message: { Text(message ?? "") }
        }
    }

    private func row(_ item: Memory) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.text).lineLimit(4)
            HStack {
                if let category = report.categories[item.id] { MemoryBadge(title: category) }
                Text(item.timestamp).font(.caption).foregroundStyle(.secondary)
            }
            if report.conflicts.contains(item.id) {
                Label("请核对位置或数量", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if let time = reminders[item.id] {
                Label(time.formatted(), systemImage: "bell").font(.caption)
            }
        }
    }

    private func addItem() {
        let text = "待购：" + newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !book.entries.contains(where: { $0.text == text }) else { message = "清单里已有这一项。"; return }
        do { try book.save(text); newItem = ""; search = "" }
        catch { message = error.localizedDescription }
    }
}

@MainActor
private struct MemoryDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var book = MemoryBook.shared
    let item: Memory
    let reminder: Date?
    @State private var text = ""
    @State private var date = Date().addingTimeInterval(3600)
    @State private var message: String?
    @State private var busy = false
    @State private var confirming = false
    private let center = UNUserNotificationCenter.current()

    var body: some View {
        Form {
            Section("\(item.timestamp) · 原文") {
                Text(item.text).textSelection(.enabled)
                TextField("修改记录", text: $text, axis: .vertical).lineLimit(2...10)
                Button("确认修改") {
                    do { try book.update(item, to: text); dismiss() }
                    catch { message = error.localizedDescription }
                }.disabled(text == item.text)
            }
            Section {
                if let reminder { LabeledContent("已设置", value: reminder.formatted()) }
                DatePicker("提醒时间", selection: $date, in: Date()...)
                Button(reminder == nil ? "设置一次性提醒" : "修改提醒时间") { schedule() }
                if reminder != nil {
                    Button("取消提醒", role: .destructive) {
                        center.removePendingNotificationRequests(withIdentifiers: [item.id.uuidString]); dismiss()
                    }
                }
            } footer: {
                Text("每条记录可设置一个本机提醒。通知只显示提示，原文可在应用中查看。提醒时间不随备份或同步迁移。")
            }.disabled(text != item.text)
            if let message { Text(message).foregroundStyle(.secondary) }
            Button("删除这条记录", role: .destructive) { confirming = true }
        }
        .disabled(busy)
        .navigationTitle("核对记忆")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { text = item.text; if let reminder { date = reminder } }
        .confirmationDialog("删除原文、历史和提醒？", isPresented: $confirming, titleVisibility: .visible) {
            Button("确认删除", role: .destructive) {
                do { try book.remove(item); dismiss() } catch { message = error.localizedDescription }
            }
        }
    }

    private func schedule() {
        busy = true
        Task {
            defer { busy = false }
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    message = "请在系统设置中允许 EchoMemo 发送通知。"; return
                }
                guard book.entries.contains(item) else { throw BookError.changed }
                let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                guard let next = trigger.nextTriggerDate(), next > Date() else { message = "请选择未来的时间。"; return }
                let content = UNMutableNotificationContent()
                content.title = "随声记提醒"
                content.body = "请查看 \(item.timestamp) 的记录。"
                content.sound = .default
                try await center.add(UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: trigger))
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}
