import SwiftUI
import LoopCore

// 演示只替换三个设备接口，任务版本、流式队列、暂停与重看均走正式 Harness。
final class Rehearsal: Eyes, Brain, @unchecked Sendable {
    struct State: Sendable {
        var number: UInt64 = 1
        var focused = false
        var text = ""
        var pointed = false
        var scene: LoopCore.Scene {
            let value: UInt8 = text.isEmpty ? (focused ? 60 : 0) : 140
            return LoopCore.Scene(number, [value, pointed ? 10 : 0])
        }
    }
    private let lock = NSLock()
    private var state = State()
    func start() async throws {}
    func stop() async {}
    func latest() -> LoopCore.Scene { lock.withLock { state.scene } }

    func snapshot(edge: Int, region: Region?) async throws -> Viewport {
        let value = lock.withLock { state }
        return try await MainActor.run {
            let canvas = ImageRenderer(content: Pad(value: value))
            canvas.scale = 2
            guard let image = canvas.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]) else {
                throw LoopError("演示画面生成失败")
            }
            return Viewport(value.scene, Picture(data, image.width, image.height))
        }
    }

    func plan(_ context: Context) -> Plan {
        let value = lock.withLock { state }
        let text = String((context.instructions.last ?? "").prefix(120))
        return Plan { emit in
            try await Task.sleep(for: .milliseconds(650))
            if !value.focused {
                try emit(.act(.move(Point(500,550))))
                try await Task.sleep(for: .milliseconds(550))
                try emit(.act(.click(Point(500,550))))
            } else if text != value.text {
                try emit(.act(.key("cmd+a")))
                try await Task.sleep(for: .milliseconds(650))
                try emit(.act(.type(text)))
            } else {
                try emit(.done("已在模拟便签写入「" + text + "」。全程未访问真实桌面。"))
            }
        }
    }

    @MainActor final class Writer: Hands {
        let world: Rehearsal
        init(_ world: Rehearsal) { self.world = world }
        func release() {}
        func perform(_ action: Action) async throws {
            try await Task.sleep(for: .milliseconds(280))
            try Task.checkCancellation()
            world.lock.withLock {
                world.state.number += 1
                switch action {
                case .click: world.state.focused = true
                case .move: world.state.pointed = true
                case .type(let text): world.state.text = text
                default: break
                }
            }
        }
    }
}

private struct Pad: View {
    let value: Rehearsal.State
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("模拟便签", systemImage: "note.text").font(.title2.bold())
            Text(value.text.isEmpty ? (value.focused ? "│" : "在此输入…") : value.text)
                .font(.title3).foregroundStyle(value.text.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading).padding()
                .background(.white, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(value.focused ? Color.teal : .clear, lineWidth: 2))
                .overlay { if value.pointed { Image(systemName: "cursorarrow").font(.title) } }
        }
        .padding(40).frame(width: 600, height: 300)
        .background(Color(red: 0.91, green: 0.96, blue: 0.96)).environment(\.colorScheme, .light)
    }
}
