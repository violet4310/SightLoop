import Foundation
import Testing
@testable import LoopCore

private final class Camera: Eyes, @unchecked Sendable {
    private let lock = NSLock()
    private var scene = Scene(1, [0])
    private var stopped = false
    var closed: Bool { lock.withLock { stopped } }
    func start() async throws {}
    func stop() async { lock.withLock { stopped = true } }
    func latest() -> Scene { lock.withLock { scene } }
    func replace() { lock.withLock { scene = Scene(2, [240]) } }
    func snapshot(edge: Int, region: Region?) async throws -> Viewport {
        let image = Picture(Data([1]), edge, 600)
        return Viewport(latest(), image, region == nil ? nil : image)
    }
}

private struct Script: Brain {
    let block: @Sendable (Context) -> Plan
    init(_ block: @escaping @Sendable (Context) -> Plan) { self.block = block }
    func plan(_ context: Context) -> Plan { block(context) }
}

@MainActor private final class Recorder: Hands {
    var sent: [Action] = []
    var releases = 0
    var onEvent = {}
    func perform(_ action: Action) async throws { sent.append(action); onEvent() }
    func release() { releases += 1 }
}

@MainActor private func until(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(4)
    while !condition() {
        if ContinuousClock.now > deadline { throw LoopError("测试超时") }
        try await Task.sleep(for: .milliseconds(10))
    }
}

@MainActor @Test func interruptsStreamingAndDiscardsQueuedActions() async throws {
    let loop = Harness(), hands = Recorder(), old = Camera(), new = Camera()
    let slow = Script { _ in
        Plan { emit in
            try emit(.act(.key("a")))
            try emit(.act(.key("b")))
            // 等流结束才执行第一条的实现会在这里超时。
            try await Task.sleep(for: .seconds(20))
        }
    }
    loop.begin("初始目标", with: Session(old, slow, hands))
    try await until { !hands.sent.isEmpty }
    let corrected = Script { context in
        Plan { emit in
            #expect(context.instructions == ["初始目标", "改为新目标"])
            #expect(context.history.contains { $0.contains("按键 a") })
            try emit(.done("新结果"))
        }
    }
    loop.begin("改为新目标", with: Session(new, corrected, hands), resume: true)
    try await until { loop.phase == .finished && old.closed && new.closed }
    #expect(loop.message == "新结果")
    #expect(loop.goal == "初始目标")
    #expect(loop.latestInstruction == "改为新目标")
    #expect(hands.sent == [.key("a")])
}

@MainActor @Test func screenChangeInvalidatesRemainderAndForcesNewImage() async throws {
    let camera = Camera(), hands = Recorder(), loop = Harness()
    hands.onEvent = { camera.replace() }
    let brain = Script { context in
        Plan { emit in
            if context.view.scene.number == 1 {
                try emit(.act(.key("cmd+space")))
                try emit(.act(.click(Point(5,5))))
            } else {
                #expect(context.view.overview.width == 1152)
                #expect(context.history.contains { $0.contains("未执行") })
                try emit(.done("重新规划"))
            }
        }
    }
    loop.begin("打开搜索", with: Session(camera, brain, hands))
    try await until { loop.phase == .finished }
    #expect(loop.rounds == 2)
    #expect(hands.sent == [.key("cmd+space")])
}

@MainActor @Test func staleBeforeFirstAction() async throws {
    let camera = Camera(), hands = Recorder(), loop = Harness()
    let brain = Script { context in
        Plan { emit in
            if context.view.scene.number == 1 {
                camera.replace()
                try emit(.act(.type("旧窗口")))
            } else { try emit(.done("已更新")) }
        }
    }
    loop.begin("输入", with: Session(camera, brain, hands))
    try await until { loop.phase == .finished }
    #expect(hands.sent.isEmpty)
}

@MainActor @Test func zoomAskResumeAndVerifyAfterActing() async throws {
    let loop = Harness(), hands = Recorder()
    let area = Region(Point(50,100),Point(500,800))
    let brain = Script { context in
        Plan { emit in
            if context.instructions.count == 1 {
                if context.region == nil { try emit(.zoom(area)) }
                else {
                    #expect(context.region == area && context.view.detail != nil)
                    try emit(.ask("继续吗"))
                }
            } else if context.history.contains(where: { $0.contains("已投递") }) {
                try emit(.done("已核验"))
            } else {
                try emit(.act(.key("return")))
                try emit(.done("未经核验"))
            }
        }
    }
    loop.begin("测试", with: Session(Camera(), brain, hands))
    try await until { loop.phase == .paused }
    #expect(loop.message == "继续吗")
    #expect(hands.sent.isEmpty)
    loop.begin("继续", with: Session(Camera(), brain, hands), resume: true)
    try await until { loop.phase == .finished }
    #expect(loop.message == "已核验" && loop.rounds == 4)
    #expect(hands.sent == [.key("return")])
}

@MainActor @Test func stoppedProducerCannotResume() async throws {
    let loop = Harness(), camera = Camera(), hands = Recorder()
    let brain = Script { _ in
        Plan { emit in
            try? await Task.sleep(for: .milliseconds(200))
            try emit(.act(.key("return")))
        }
    }
    loop.begin("试验", with: Session(camera, brain, hands))
    try await until { loop.phase == .thinking }
    loop.stop()
    try await until { camera.closed }
    try await Task.sleep(for: .milliseconds(250))
    #expect(loop.phase == .stopped && hands.sent.isEmpty)
}

@MainActor @Test func repeatedNoChangePauses() async throws {
    let loop = Harness(), hands = Recorder()
    let brain = Script { _ in Plan { emit in try emit(.act(.key("a"))) } }
    loop.begin("测试", with: Session(Camera(), brain, hands))
    try await until { loop.phase == .paused }
    #expect(hands.sent.count == 4)
}
