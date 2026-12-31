import SwiftUI
import UniformTypeIdentifiers

private struct SyncSource {
    let url: URL
    let bytes: Data
    let plan: SyncPlan
}

@MainActor
struct SyncView: View {
    @ObservedObject private var book = MemoryBook.shared
    @State private var source: SyncSource?
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var choices: [UUID: SyncChoice] = [:]
    @State private var busy = false
    @State private var confirming = false
    @State private var message: String?
    private var changeCount: Int { selected.count + choices.values.filter { $0 != .skip }.count }

    var body: some View {
        List {
            Section {
                NavigationLink("先导出同步副本") { BackupView() }
                Button("选择同步文件并预览") {
                    source = nil; selected = []; choices = [:]; message = nil; selecting = true
                }
                if busy { ProgressView("正在访问文件…") }
                if let message { Text(message).textSelection(.enabled) }
            } footer: {
                Text("首次请另存一份 JSON 到 iCloud 云盘或其他可编辑的文件夹。各设备选择同一个文件，等云盘完成上传后再切换设备。文件为明文，含修改历史。请另留独立备份。")
            }
            if let source {
                Section(source.url.lastPathComponent) {
                    Text("仅本机和仅文件的记录可能曾在另一端删除。请逐条选择，未选的内容保持原状。")
                    if source.plan.remoteOnly.isEmpty && source.plan.localOnly.isEmpty && source.plan.conflicts.isEmpty {
                        Text("两边的记录一致。")
                    }
                }
                additions("写入文件", source.plan.localOnly)
                additions("补到本机", source.plan.remoteOnly)
                if !source.plan.conflicts.isEmpty {
                    Section("版本不同 · 选择要保留的版本") {
                        ForEach(source.plan.conflicts) { remote in
                            if let local = source.plan.local.first(where: { $0.id == remote.id }) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("本机 · \(local.timestamp)\n\(local.text)")
                                    Text("文件 · \(remote.timestamp)\n\(remote.text)")
                                    Picker("选择版本", selection: Binding(get: { choices[remote.id] ?? .skip }, set: { choices[remote.id] = $0 })) {
                                        ForEach(SyncChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                    }.pickerStyle(.segmented)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("同步所选 \(changeCount) 条") { confirming = true }.disabled(changeCount == 0)
                    Button("取消预览", role: .cancel) { self.source = nil }
                } footer: { Text("选用一端版本会替换另一端的同编号记录及其历史。不会同步删除操作或通知。") }
            }
        }
        .disabled(busy)
        .navigationTitle("手动云同步")
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.json]) { result in
            do { load(try result.get()) } catch { message = error.localizedDescription }
        }
        .confirmationDialog("确认同步所选的 \(changeCount) 条及历史？", isPresented: $confirming, titleVisibility: .visible) {
            Button("确认同步") { if let source { sync(source) } }
        }
    }

    @ViewBuilder private func additions(_ title: String, _ items: [Memory]) -> some View {
        if !items.isEmpty {
            Section("\(title) · \(items.count) 条") {
                ForEach(items) { item in
                    Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { included in
                        if included { selected.insert(item.id) } else { selected.remove(item.id) }
                    })) { Text("\(item.timestamp)\n\(item.text)") }
                }
            }
        }
    }

    private func load(_ url: URL) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached { try CoordinatedArchive.access(url) }.value
                source = SyncSource(url: url, bytes: data, plan: try book.previewSync(data))
            } catch { message = error.localizedDescription }
        }
    }

    private func sync(_ source: SyncSource) {
        busy = true
        Task {
            defer { busy = false; self.source = nil }
            var written = false
            do {
                let result = try book.prepareSync(source.plan, selected: selected, choices: choices)
                let url = source.url, bytes = source.bytes, payload = result.remoteData
                _ = try await Task.detached { try CoordinatedArchive.access(url, expected: bytes, replacement: payload) }.value
                written = payload != nil
                try book.applySync(result)
                message = "已处理 \(changeCount) 条。若使用云盘，请在文件 App 中确认上传进度。"
            } catch {
                message = (written ? "文件已写入，本机未合并。" : "") + error.localizedDescription + "请重新预览。"
            }
        }
    }
}
