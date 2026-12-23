import Foundation
import Observation
import LoopCore

@Observable @MainActor
final class Credentials {
    private let store = DeepSeekKey()
    private let environment = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"]?
        .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
    private(set) var saved: String?
    private(set) var busy = false
    private(set) var loaded = false
    private(set) var failed = false
    private(set) var note = ""
    var draft = ""
    var editing = false
    var removing = false
    var key: String { saved ?? environment }
    var needsEntry: Bool { key.isEmpty || editing }
    var hasDraft: Bool { needsEntry && !draft.isEmpty }

    func resetEditor() {
        draft = ""
        editing = false
        removing = false
        note = ""
        failed = false
    }

    func load() {
        guard !loaded else { return }
        run {
            self.saved = try await self.store.load()
            self.loaded = true
        }
    }

    func save(close: @escaping () -> Void = {}) {
        let input = draft
        run {
            self.saved = try await self.store.save(input)
            self.loaded = true
            self.resetEditor()
            close()
        }
    }

    func remove() {
        guard removing else { return }
        run {
            try await self.store.remove()
            self.saved = nil
            self.resetEditor()
            self.note = self.key.isEmpty ? "已移除本机密钥。" : "已移除本机密钥，当前使用环境变量。"
        }
    }

    func test() {
        let input = key
        run {
            try await DeepSeekKey.verify(input)
            self.note = "已连接 DeepSeek Flash"
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; failed = false; note = ""
        Task {
            defer { self.busy = false }
            do { try await operation() }
            catch {
                self.failed = true
                self.note = (error as? LoopError)?.localizedDescription ?? "连接失败，请检查网络后重试。"
            }
        }
    }
}

// 终端配置和 GUI 共用发布包的签名身份。只接收隐藏的 TTY 输入，避免密钥进入命令参数或历史。
enum KeyCommand {
    static func run(_ command: String) async {
        let store = DeepSeekKey()
        do {
            if command == "--configure" {
                var bytes = [CChar](repeating:0,count:1024)
                defer { bytes.withUnsafeMutableBytes { _ = memset_s($0.baseAddress!, $0.count, 0, $0.count) } }
                guard readpassphrase("DeepSeek API Key: ", &bytes,bytes.count,RPP_REQUIRE_TTY) != nil else {
                    throw LoopError("请使用交互式终端配置密钥。")
                }
                let value = String(decoding:bytes.prefix { $0 != 0 }.map { UInt8(bitPattern:$0) },as:UTF8.self)
                try await DeepSeekKey.verify(value)
                try await store.save(value)
                UserDefaults.standard.set(true,forKey:"desktopMode")
                print("DeepSeek Flash 连接成功，已保存到本机钥匙串。")
            } else {
                guard let key = try await store.load() else { throw LoopError("本机尚未保存密钥。") }
                try await DeepSeekKey.verify(key)
                print("已从钥匙串读取，DeepSeek Flash 可用。")
            }
            exit(0)
        } catch {
            print((error as? LoopError)?.localizedDescription ?? "无法连接 DeepSeek，请检查网络。")
            exit(1)
        }
    }
}
