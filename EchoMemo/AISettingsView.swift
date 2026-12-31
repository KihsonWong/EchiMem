import SwiftUI

@MainActor
struct AISettingsView: View {
    @ObservedObject private var settings = LLMSettings.shared
    @ObservedObject private var metrics = ModelMetrics.shared
    @State private var testing = false
    @State private var message: String?
    @State private var models: [String] = []
    @State private var testPrompt = false
    private var direct: Bool { settings.route != .gateway }
    private var destination: URL? { try? LLMClient.destination(settings.configuration) }
    private var ready: Bool {
        destination != nil && !settings.configuration.clientToken.isEmpty && (!direct || !settings.configuration.model.isEmpty)
    }

    var body: some View {
        Form {
            Section {
                Picker("接入方式", selection: $settings.route) {
                    ForEach(ModelRoute.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if direct { directFields } else { gatewayFields }
                if settings.storageError {
                    Text("钥匙串写入失败，请重新输入或清除密钥。离开前请确认保存正常。")
                        .foregroundStyle(.red)
                }
            } footer: {
                Text("切换接入方式会关闭模型和记忆分享。修改地址还会清空对应密钥。密钥保存在本机钥匙串中。")
            }
            Section {
                if let destination {
                    Text(destination.absoluteString).font(.caption.monospaced()).textSelection(.enabled)
                } else {
                    Text("请检查 HTTPS 地址和接口格式。").foregroundStyle(.secondary)
                }
                Button(direct ? "测试模型响应" : "测试网关连接") {
                    if direct { testPrompt = true } else { runCheck(list: false) }
                }.disabled(!ready)
                if testing { ProgressView("正在连接…") }
                if let message { Text(message).textSelection(.enabled) }
            } header: { Text("实际请求地址") }
            Section {
                Picker("对话模式", selection: $settings.mode) {
                    ForEach(ConversationMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(!ready && !settings.enabled)
                Text("离线只做本机检索。混合模式在复杂问题、总结或本地未命中时使用模型。允许发送候选记忆后，AI 优先也会让模型处理已命中的普通查询。明确的本地指令与确认始终在手机处理。")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("允许发送候选记忆", isOn: $settings.shareCandidates)
                if settings.shareCandidates {
                    if direct { Toggle("附带本次最近 3 轮对话", isOn: $settings.shareContext) }
                    Toggle("分批总结，最多 3 次请求", isOn: $settings.extendedSummary)
                }
            } header: { Text("连续对话") } footer: {
                Text("单次最多 8 条候选原文、时间和编号。开启分批总结后最多 24 条，可能增加费用。共享对话可能包含此前的回答和个人信息。停止、切到后台或闲置 5 分钟后不再沿用上下文。离线模式仅关闭大语言模型。")
            }
            Section {
                LabeledContent("模型请求", value: "\(metrics.today.calls) 次 · 失败 \(metrics.today.failures) 次")
                LabeledContent("已报告 Token", value: "\(metrics.today.tokens) · \(metrics.today.measured) 次有数据")
                Text(metrics.today.last).font(.footnote).foregroundStyle(.secondary)
            } header: { Text("今日调用统计") } footer: {
                Text("含直连测试，不含模型列表与网关健康检查。仅统计服务端返回的总 Token 数，诊断信息不保存原文和密钥。")
            }
            Section("隐私和费用") {
                Text("请核对收件域名，只使用你信任的服务。直连时服务商会收到密钥和请求内容，可能保留日志并收取费用。建议使用独立限额密钥。敏感词过滤可能漏判，请勿输入隐私信息。")
                Text("模型建议的保存、修改和删除需要手机确认。网络异常或返回格式有误时，继续使用本机检索。")
            }
        }
        .disabled(testing)
        .navigationTitle("大语言模型")
        .onChange(of: settings.configuration) { old, new in
            if old.endpoint != new.endpoint || old.clientToken != new.clientToken || old.route != new.route { models = [] }
            if old.endpoint != new.endpoint || old.clientToken != new.clientToken || old.route != new.route || old.model != new.model || old.stream != new.stream { message = nil }
        }
        .alert("发送一次测试请求？", isPresented: $testPrompt) {
            Button("取消", role: .cancel) {}
            Button("测试") { runCheck(list: false) }
        } message: {
            Text("将向 \(destination?.host ?? "") 发送密钥和固定测试句，调用 \(settings.model)。不发送个人记忆。此次调用可能收费。")
        }
    }

    @ViewBuilder private var directFields: some View {
        TextField("HTTPS 地址，如 https://example.com", text: $settings.directURL)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        SecureField("第三方 API Key", text: Binding(get: { settings.apiKey }, set: {
            settings.apiKey = $0.trimmingCharacters(in: .whitespacesAndNewlines)
        })).textInputAutocapitalization(.never).autocorrectionDisabled()
        if !settings.apiKey.isEmpty {
            Button("清除 API Key", role: .destructive) { settings.enabled = false; settings.apiKey = "" }
        }
        if !settings.tested.isEmpty {
            Menu("切换最近测试通过的模型") {
                ForEach(settings.tested, id: \.self) { item in
                    Button("\(item.name) · \(item.route.title)\(item.stream ? "（流式）" : "")") { settings.select(item) }
                }
            }
        }
        LabeledContent("模型") {
            TextField("模型名称", text: $settings.model).multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
        Button("获取可用模型") { runCheck(list: true) }.disabled(destination == nil || settings.apiKey.isEmpty)
        if !models.isEmpty {
            Menu("从 \(models.count) 个模型中选择") {
                ForEach(models, id: \.self) { model in Button(model) { settings.model = model } }
            }
        }
        if settings.route == .responses { Toggle("流式 Responses", isOn: $settings.stream) }
        Text("同一服务的模型共用上面的 Key，切换模型无需重新输入。根地址会自动补上 /v1。若服务商要求流式请求，请开启流式 Responses。模型列表不可用时可直接填写名称并测试。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var gatewayFields: some View {
        TextField("HTTPS 网关地址", text: $settings.endpoint)
            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
        SecureField("网关独立令牌（至少 24 字节）", text: Binding(
            get: { settings.clientToken }, set: { value in
                let token = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if token.lowercased().hasPrefix("sk-") { message = "请切换到直连模式填写模型密钥。" }
                else { settings.clientToken = token }
            })).textInputAutocapitalization(.never).autocorrectionDisabled()
        Text("适用于 1.6 的自建网关，地址以 /v1/memory/interpret 结尾。网关令牌和直连密钥分开保存。")
            .font(.footnote).foregroundStyle(.secondary)
    }

    private func runCheck(list: Bool) {
        let config = settings.configuration
        testing = true
        message = nil
        Task {
            defer { testing = false }
            do {
                if list {
                    models = try await LLMClient.shared.models(configuration: config)
                    message = "已获取模型列表，请从列表中选择，或直接填写模型名称。"
                } else {
                    try await LLMClient.shared.health(configuration: config)
                    settings.recordTest(config)
                    message = config.route == .gateway ? "已连通网关，尚未调用模型。" : "测试通过，模型已返回随声记可以解析的结果。"
                }
            } catch {
                message = error.localizedDescription + (list ? " 可直接填写模型名称并测试。" : "")
            }
        }
    }
}
