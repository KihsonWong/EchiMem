import SwiftUI

@MainActor
struct AISettingsView: View {
    @ObservedObject private var settings = LLMSettings.shared
    @State private var testing = false
    @State private var message: String?

    var body: some View {
        Form {
            Section("开关") {
                Toggle("连续对话启用模型", isOn: $settings.enabled)
                Toggle("允许发送候选记忆", isOn: $settings.shareCandidates)
                Text("本地规则优先。未明确命中或请求总结时可使用模型。关闭候选记忆后，模型只能理解新句子，不能根据你的历史记录回答。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("你的模型服务器") {
                TextField("HTTPS 地址", text: $settings.endpoint)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("网关令牌（必填，至少 24 字节）", text: Binding(
                    get: { settings.clientToken }, set: { value in
                        if value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("sk-") {
                            message = "请使用独立的网关令牌。已拒绝保存模型密钥。"
                        } else { settings.clientToken = value }
                    }))
                Text("先填写网关地址，例如 https://example.com/v1/memory/interpret。修改地址会清空令牌并关闭模型。OpenAI API Key 只放在后端环境变量中，不要填到这里。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button(testing ? "正在测试…" : "测试服务器连接") {
                    testing = true
                    message = nil
                    Task {
                        do {
                            try await LLMClient.shared.health(configuration: settings.configuration)
                            message = "已连通网关，尚未调用模型。"
                        } catch { message = error.localizedDescription }
                        testing = false
                    }
                }.disabled(testing || settings.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("隐私和费用") {
                Text("开启后，当前句子会在需要时发给网关和模型。可选分享最多 8 条记录，不发送对话历史。常见敏感词过滤可能漏判，请勿输入私密内容。模型返回的是建议，保存、修改和删除仍需手机确认。")
                Text("请求会产生模型服务费用。网络不可用或服务器出错时，EchoMemo 自动继续使用本机检索。")
            }
            if let message { Section { Text(message).textSelection(.enabled) } }
        }
        .navigationTitle("大语言模型")
    }
}
