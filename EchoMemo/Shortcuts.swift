import AppIntents

struct RememberIntent: AppIntent {
    static var title: LocalizedStringResource = "记一件事"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "内容", requestValueDialog: "想让我记住什么？")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let item = try MemoryBook.shared.save(text)
        return .result(dialog: "记住了，\(item.text)")
    }
}

struct RecallIntent: AppIntent {
    static var title: LocalizedStringResource = "问一件事"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "问题", requestValueDialog: "你想问什么？")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = try MemoryBook.shared.ask(question)
        return .result(dialog: "\(answer.spoken)")
    }
}

struct MemoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RememberIntent(), phrases: [
            "用\(.applicationName)记一件事", "用\(.applicationName)记一下"
        ], shortTitle: "记一件事", systemImageName: "mic.fill")
        AppShortcut(intent: RecallIntent(), phrases: [
            "问问\(.applicationName)", "用\(.applicationName)查记录"
        ], shortTitle: "问一件事", systemImageName: "text.bubble.fill")
    }
}
