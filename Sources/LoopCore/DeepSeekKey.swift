import Foundation
import Security

// 不把密钥写进可复制的应用目录或偏好设置。系统可能弹出解锁提示，读写在独立 actor 中串行执行。
package actor DeepSeekKey {
    private let service: String
    package init(service: String = "local.sightloop.desktop.deepseek") {
        self.service = service
    }

    private var query: [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:service, kSecAttrAccount as String:"DeepSeek API Key",
         kSecAttrSynchronizable as String:false]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            if status == errSecUserCanceled || status == errSecAuthFailed || status == errSecInteractionNotAllowed {
                throw LoopError("请解锁并允许访问登录钥匙串，然后重试。")
            }
            throw LoopError("钥匙串操作失败（\(status)），请重试。")
        }
    }

    package func load() throws -> String? {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let value = String(data:data,encoding:.utf8), !value.isEmpty
        else { throw LoopError("已保存的密钥无法读取，请重新配置。") }
        return value
    }

    package static func normalize(_ value: String) throws -> String {
        let key = value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), (12...512).contains(key.utf8.count),
              key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw LoopError("请输入完整的 DeepSeek API Key，勿包含空格。")
        }
        return key
    }

    @discardableResult package func save(_ input: String) throws -> String {
        let key = try Self.normalize(input)
        let changes = [kSecValueData as String:Data(key.utf8)]
        // 原位更新，避免更换失败时丢失已有密钥。
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecAttrLabel as String] = "SightLoop · DeepSeek API Key"
            entry[kSecValueData as String] = Data(key.utf8)
            try check(SecItemAdd(entry as CFDictionary,nil))
        } else { try check(status) }
        return key
    }

    package func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    // 测试连接只查模型列表，不触发截图、推理、键鼠操作或上传本地任务。
    package static func verify(_ input: String) async throws {
        let key = try normalize(input)
        var request = URLRequest(url:URL(string:"https://api.deepseek.com/models")!)
        request.setValue("Bearer " + key, forHTTPHeaderField:"Authorization")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        let (data,response) = try await session.data(for:request)
        try validateModels(status:(response as? HTTPURLResponse)?.statusCode ?? 0, data:data)
    }

    static func validateModels(status:Int, data:Data) throws {
        struct Models: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        switch status {
        case 200:
            guard let models = try? JSONDecoder().decode(Models.self,from:data),
                  models.data.contains(where:{ $0.id == "deepseek-flash" }) else {
                throw LoopError("未找到 deepseek-flash，请检查当前账号的模型权限。")
            }
        case 401,403: throw LoopError("密钥无效或无访问权限，请检查后再试。")
        case 429: throw LoopError("请求过于频繁，请稍后再试。")
        default: throw LoopError("DeepSeek 连接失败（HTTP \(status)）。")
        }
    }
}
