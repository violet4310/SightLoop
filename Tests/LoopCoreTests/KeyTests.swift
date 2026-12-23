import Foundation
import Testing
@testable import LoopCore

@Test func keyValidation() throws {
    let token = "sk-" + UUID().uuidString
    #expect(try DeepSeekKey.normalize(" " + token + "\n") == token)
    for invalid in ["", "not-a-key", token + "\n" + token, "sk-short ", token + " 2"] {
        #expect(throws: LoopError.self) { try DeepSeekKey.normalize(invalid) }
    }
}

@Test func connectionResults() throws {
    let models = Data(#"{"data":[{"id":"deepseek-flash"}]}"#.utf8)
    try DeepSeekKey.validateModels(status:200,data:models)
    for status in [401,403,429,500] {
        #expect(throws: LoopError.self) { try DeepSeekKey.validateModels(status:status,data:models) }
    }
    #expect(throws: LoopError.self) { try DeepSeekKey.validateModels(status:200,data:Data()) }
}

// 真钥匙串回归单独启用，只操作随机命名的测试项，CI 和常规离线测试不需要用户钥匙串。
@Test(.enabled(if: ProcessInfo.processInfo.environment["SIGHTLOOP_TEST_KEYCHAIN"] == "1"))
func keychainRoundTrip() async throws {
    let service = "local.sightloop.test." + UUID().uuidString
    let store = DeepSeekKey(service:service)
    let reopened = DeepSeekKey(service:service)
    let a = "sk-" + UUID().uuidString, b = "sk-" + UUID().uuidString
    #expect(try await store.load() == nil)
    do {
        try await store.save(a)
        #expect(try await reopened.load() == a)
        try await reopened.save(b)
        #expect(try await store.load() == b)
        try await store.remove()
        #expect(try await reopened.load() == nil)
    } catch {
        try? await store.remove()
        throw error
    }
}
