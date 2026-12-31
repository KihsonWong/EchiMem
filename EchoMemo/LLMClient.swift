import Foundation
import Combine
import Security

enum ModelPrivacy {
    static func allowed(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf16.count <= 1000 else { return false }
        let compact = value.precomposedStringWithCompatibilityMapping
            .components(separatedBy: .whitespacesAndNewlines.union(.punctuationCharacters.subtracting(CharacterSet(charactersIn: "@")))).joined()
        return compact.range(of: #"密码|口令|密钥|验证码|取件码|取货码|电话|手机号|邮箱|电子邮件|身份证|银行卡|卡号|账号|帐号|门禁|社保卡|医保卡|护照号|信用卡|支付码|@|\d{5,}|passw(?:or)?d|apikey|secret|token"#,
                             options: [.regularExpression, .caseInsensitive]) == nil
    }
}

struct LLMConfiguration: Sendable, Equatable {
    let endpoint: URL?
    let clientToken: String
    let enabled: Bool
    let shareCandidates: Bool
}

struct LLMCandidate: Codable, Sendable {
    let id: String
    let text: String
    let timestamp: String
}

struct LLMAction: Codable, Sendable {
    let intent: String
    let confidence: Double
    let targetMemoryID: String?
    let targetSubject: String?
    let proposedText: String?
    let reply: String
    let requiresConfirmation: Bool
}

private struct LLMRequest: Encodable {
    let message: String
    let candidateMemories: [LLMCandidate]
}

@MainActor
final class LLMSettings: ObservableObject {
    static let shared = LLMSettings()

    @Published var endpoint: String { didSet {
        if endpoint != oldValue { enabled = false; clientToken = "" }
        defaults.set(endpoint, forKey: Keys.endpoint)
    } }
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled) } }
    @Published var shareCandidates: Bool { didSet { defaults.set(shareCandidates, forKey: Keys.shareCandidates) } }
    @Published var clientToken: String { didSet { KeychainSecret.set(clientToken) } }

    private var defaults: UserDefaults { .standard }
    private enum Keys {
        static let endpoint = "EchoMemo.llm.endpoint"
        static let enabled = "EchoMemo.llm.enabled"
        static let shareCandidates = "EchoMemo.llm.shareCandidates"
    }

    private init() {
        let defaults = UserDefaults.standard
        endpoint = defaults.string(forKey: Keys.endpoint) ?? ""
        enabled = defaults.bool(forKey: Keys.enabled)
        shareCandidates = defaults.object(forKey: Keys.shareCandidates) as? Bool ?? false
        clientToken = KeychainSecret.get()
    }

    var configuration: LLMConfiguration {
        LLMConfiguration(endpoint: URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
                         clientToken: clientToken,
                         enabled: enabled,
                         shareCandidates: shareCandidates)
    }
}

enum LLMError: LocalizedError {
    case disabled, missingEndpoint, insecureEndpoint, badResponse, invalidResponse, message(String)

    var errorDescription: String? {
        switch self {
        case .disabled: return "大语言模型功能未启用。"
        case .missingEndpoint: return "请先设置模型服务器地址。"
        case .insecureEndpoint: return "模型服务器必须使用 HTTPS。"
        case .badResponse: return "模型服务器暂时无法连接，已回退到本机模式。"
        case .invalidResponse: return "模型服务器返回的数据格式不正确，已回退到本机模式。"
        case .message(let value): return value
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LLMClient {
    static let shared = LLMClient()
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    static func request(message: String?, candidates: [Memory], configuration: LLMConfiguration) throws -> URLRequest {
        guard let endpoint = configuration.endpoint, endpoint.host != nil else { throw LLMError.missingEndpoint }
        guard endpoint.scheme?.lowercased() == "https", endpoint.user == nil, endpoint.password == nil,
              endpoint.query == nil, endpoint.fragment == nil, endpoint.path.hasSuffix("/v1/memory/interpret") else {
            throw LLMError.message("请填写以 /v1/memory/interpret 结尾的 HTTPS 网关地址。")
        }
        let token = configuration.clientToken
        guard token.utf8.count >= 24, !token.hasPrefix("sk-"), token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw LLMError.message("请填写独立的网关令牌，不能使用模型密钥。")
        }
        let health = endpoint.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("health")
        var request = URLRequest(url: message == nil ? health : endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let message {
            guard configuration.enabled, ModelPrivacy.allowed(message) else { throw LLMError.disabled }
            let safe = configuration.shareCandidates ? candidates.filter { ModelPrivacy.allowed($0.text) }.prefix(8).map {
                LLMCandidate(id: $0.id.uuidString, text: $0.text, timestamp: $0.timestamp)
            } : []
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(LLMRequest(message: message, candidateMemories: safe))
        }
        return request
    }

    func interpret(message: String, candidates: [Memory], configuration: LLMConfiguration) async throws -> LLMAction {
        let request = try Self.request(message: message, candidates: candidates, configuration: configuration)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 32000,
              let action = try? JSONDecoder().decode(LLMAction.self, from: data),
              (0...1).contains(action.confidence), action.reply.count <= 2000 else { throw LLMError.invalidResponse }
        return action
    }

    func health(configuration: LLMConfiguration) async throws {
        let request = try Self.request(message: nil, candidates: [], configuration: configuration)
        let (data, response) = try await session.data(for: request)
        struct Health: Decodable { let ok: Bool }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONDecoder().decode(Health.self, from: data))?.ok == true else { throw LLMError.badResponse }
    }
}

private enum KeychainSecret {
    private static let service = "io.github.echomemo.llm"
    private static let account = "client-token"

    static func get() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let value = result as? Data else { return "" }
        return String(data: value, encoding: .utf8) ?? ""
    }

    static func set(_ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        if value.isEmpty {
            SecItemDelete(query as CFDictionary)
            return
        }
        let data = Data(value.utf8)
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query as CFDictionary, attributes as CFDictionary) != errSecSuccess {
            var item = query
            item.merge(attributes) { _, new in new }
            SecItemAdd(item as CFDictionary, nil)
        }
    }
}
