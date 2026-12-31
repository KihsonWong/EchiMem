import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw BackupError.invalid }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
struct BackupView: View {
    @ObservedObject private var book = MemoryBook.shared
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var preview: RestorePlan?
    @State private var confirming = false
    @State private var message: String?
    @State private var busy = false

    private var filename: String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyyMMdd-HHmmss"
        return "EchoMemo-\(date.string(from: Date()))"
    }

    var body: some View {
        List {
            Section {
                LabeledContent("本机记录", value: "\(book.entries.count) 条")
                Button {
                    do {
                        document = BackupDocument(try book.backupData())
                        exporting = true
                    } catch { message = error.localizedDescription }
                } label: { Label("导出到文件", systemImage: "square.and.arrow.up") }
                .disabled(book.entries.isEmpty || busy)
            } footer: {
                Text("备份是未加密的 JSON 文件，包含所有记录和修改历史。请保存到受信任的位置，避免分享给他人。卸载前请把备份保存在 App 以外。")
            }
            Section {
                Button {
                    preview = nil
                    message = nil
                    importing = true
                } label: { Label("选择备份文件", systemImage: "square.and.arrow.down") }
                .disabled(busy)
                if busy { ProgressView("正在读取备份…") }
            } footer: {
                Text("先预览再恢复。按记录编号补回缺失的记录，已有记录一律保留。备份中包含的已删除记录也会恢复。")
            }
            if let message { Section { Text(message).textSelection(.enabled) } }
            if let plan = preview { previewSection(plan) }
        }
        .navigationTitle("备份与恢复")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: filename) { result in
            document = nil
            switch result {
            case .success(let url): message = "已导出 \(url.lastPathComponent)"
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .failure(let error): message = error.localizedDescription
            case .success(let url): readBackup(url)
            }
        }
        .alert("补回 \(preview?.additions.count ?? 0) 条记录？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("确认恢复") {
                guard let plan = preview else { return }
                do {
                    try book.restoreMissing(plan)
                    message = "已补回 \(plan.additions.count) 条记录，原有记录未被替换。"
                } catch { message = error.localizedDescription }
                preview = nil
            }
        } message: { Text("会同时恢复这些记录的历史版本。已有记录保持不变。") }
    }

    private func previewSection(_ plan: RestorePlan) -> some View {
        Section("恢复预览") {
            LabeledContent("导出时间", value: Memory.timestamp(plan.exported))
            LabeledContent("将补回", value: "\(plan.additions.count) 条")
            LabeledContent("相同，跳过", value: "\(plan.duplicates) 条")
            LabeledContent("版本不同，保留本机", value: "\(plan.conflicts.count) 条")
            if !plan.additions.isEmpty {
                DisclosureGroup("查看将补回的内容") {
                    ForEach(plan.additions) { item in Text(item.text) }
                }
            }
            if !plan.conflicts.isEmpty {
                DisclosureGroup("查看跳过的备份版本") {
                    ForEach(plan.conflicts) { item in Text(item.text).textSelection(.enabled) }
                }
            }
            Button("补回缺失记录") { confirming = true }.disabled(plan.additions.isEmpty)
            Button("取消预览", role: .cancel) { preview = nil }
        }
    }

    private func readBackup(_ url: URL) {
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let handle = try FileHandle(forReadingFrom: url)
                    defer { try? handle.close() }
                    guard let data = try handle.read(upToCount: RestorePlan.byteLimit + 1) else { throw BackupError.unavailable }
                    return data
                }.value
                preview = try book.previewBackup(data)
            } catch { message = error.localizedDescription }
        }
    }
}
