import Foundation
import Observation

package enum Phase: String {
    case idle = "就绪", starting = "启动中", thinking = "推理中", acting = "执行中"
    case observing = "观察中", paused = "已暂停", finished = "已完成", failed = "已中止", stopped = "已停止"
    package var running: Bool { [.starting, .thinking, .acting, .observing].contains(self) }
}

package struct Entry: Identifiable {
    package let id = UUID()
    package let time = Date()
    package let icon, text: String
}

// 每次运行（包括插话后恢复）都使用独立的采集会话，旧任务的异步 stop 不能关掉新相机。
package struct Session {
    package let eyes: any Eyes
    package let brain: any Brain
    package let hands: any Hands
    package init(_ eyes: any Eyes, _ brain: any Brain, _ hands: any Hands) {
        self.eyes = eyes; self.brain = brain; self.hands = hands
    }
}

@MainActor @Observable package final class Harness {
    package private(set) var phase: Phase = .idle { didSet { onPhase?(phase) } }
    @ObservationIgnored package var onPhase: ((Phase) -> Void)?
    package private(set) var log: [Entry] = []
    package private(set) var rounds = 0
    package private(set) var actions = 0
    package private(set) var frame: Viewport?
    package private(set) var goal = ""
    // 保留最初目标，同时让窄状态条能显示最新插话。空白继续不应抹掉上次要求。
    package private(set) var latestInstruction = ""
    package private(set) var firstStepMS: Int?
    package private(set) var message = ""
    @ObservationIgnored private var instructions: [String] = []
    @ObservationIgnored private var history: [String] = []
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var worker: Task<Void,Never>?
    @ObservationIgnored private var pending: Plan?
    @ObservationIgnored private var activeHands: (any Hands)?
    @ObservationIgnored private var region: Region?
    @ObservationIgnored private var edge = 1440

    package init() {}

    private func record(_ icon: String, _ text: String, feedback: String? = nil) {
        log.append(Entry(icon: icon, text: text))
        if log.count > 100 { log.removeFirst() }
        if let feedback {
            history.append(feedback)
            if history.count > 18 { history.removeFirst() }
        }
    }

    package func begin(_ instruction: String, with session: Session, resume: Bool = false) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if resume {
            guard phase == .paused || phase.running else { return }
            if phase.running { pause() }
        } else {
            guard !text.isEmpty else { return }
            invalidate()
            rounds = 0; actions = 0; frame = nil; firstStepMS = nil
            region = nil; edge = 1440; log = []; history = []; instructions = []; goal = text
        }
        if !text.isEmpty {
            latestInstruction = text
            instructions.append(text)
            record("person.fill", text)
        } else { record("play.fill", "继续任务") }
        message = ""
        phase = .starting
        version += 1
        activeHands = session.hands
        let generation = version
        worker = Task { [weak self] in
            guard let self else { return }
            do {
                try self.check(generation)
                try await session.eyes.start()
                try self.check(generation)
                try await self.run(session, generation)
            } catch {
                if generation == self.version {
                    self.finish(.failed, error.localizedDescription)
                }
            }
            await session.eyes.stop()
        }
    }

    private func invalidate() {
        version += 1
        worker?.cancel(); worker = nil
        pending?.cancel(); pending = nil
        activeHands?.release(); activeHands = nil
    }

    private func check(_ generation: Int) throws {
        guard generation == version, !Task.isCancelled else { throw CancellationError() }
    }

    package func pause(_ reason: String = "已暂停") {
        guard phase.running else { return }
        finish(.paused, reason)
    }

    package func stop() {
        guard phase.running || phase == .paused else { return }
        finish(.stopped, "任务已停止")
    }

    private func finish(_ state: Phase, _ note: String) {
        if phase == .acting && state != .finished {
            record("exclamationmark.triangle", "刚才的动作可能只执行了一部分", feedback: "执行中断，请从最新图核对结果")
        }
        invalidate()
        phase = state; message = note
        record(state == .finished ? "checkmark.circle" : "info.circle", note, feedback: note)
    }

    private func run(_ session: Session, _ generation: Int) async throws {
        var stagnant = 0
        // 以一次用户授权的连续运行为界限，防止死循环持续消耗调用额度。
        for _ in 0..<40 {
            try check(generation)
            phase = .observing
            let requested = region
            let view = try await session.eyes.snapshot(edge: requested == nil ? edge : 1024, region: requested)
            try check(generation)
            region = nil; frame = view
            phase = .thinking; rounds += 1
            record("viewfinder", "第 \(rounds) 轮 · \(view.overview.width) × \(view.overview.height)" + (requested == nil ? "" : " + 局部高清"))
            let context = Context(instructions: instructions, history: history, view: view, region: requested)
            let before = actions
            try await consume(session, context, generation)
            try check(generation)
            phase = .observing
            let after = try await settle(session.eyes, generation, acted: actions != before)
            let change = after.change(from: view.scene)
            if actions != before {
                stagnant = change < 0.001 ? stagnant + 1 : 0
                let feedback = change < 0.001 ? "未检测到明显变化，请核对焦点与结果" : String(format:"画面变化 %.1f%%", change * 100)
                record("waveform.path.ecg", feedback, feedback: feedback)
                if stagnant >= 4 { return pause("连续四轮操作后画面没有明显变化，请检查后继续") }
            }
            edge = change > 0.22 ? 1152 : (stagnant > 0 ? 1920 : 1440)
        }
        pause("已连续推理 40 轮，请确认是否继续")
    }

    private func consume(_ session: Session, _ context: Context, _ generation: Int) async throws {
        let start = ContinuousClock.now
        let plan = session.brain.plan(context)
        pending = plan
        defer {
            plan.cancel()
            if generation == version { pending = nil }
        }
        var first = true, acted = false
        for try await step in plan.steps {
            try check(generation)
            if first {
                firstStepMS = Int((ContinuousClock.now - start) / .milliseconds(1))
                first = false
            }
            let latest = try session.eyes.latest()
            if latest.change(from: context.view.scene) > 0.035 || ContinuousClock.now - start > .seconds(20) {
                record("arrow.clockwise", "画面已变或计划过期，重新观察", feedback:"剩余动作未执行，按新图重新决策")
                return
            }
            switch step {
            case .act(let action):
                phase = .acting
                record("cursorarrow", action.label)
                try await session.hands.perform(action)
                try check(generation)
                actions += 1; acted = true; phase = .thinking
                history.append("已投递 " + action.feedback)
                history = Array(history.suffix(18))
                // 给窗口切换留出一帧，后续流仍在后台解析。
                try await Task.sleep(for: .milliseconds(85))
            case .zoom(let rect):
                region = rect
                record("plus.magnifyingglass", "局部高清 " + rect.label)
                return
            case .wait(let ms):
                phase = .observing
                record("clock", "等待 \(ms) ms", feedback: "等待 \(ms) ms")
                try await Task.sleep(for: .milliseconds(ms))
                return
            case .ask(let text):
                if !acted { pause(text) }
                return
            case .done(let text):
                // 不允许仅凭刚刚投递的动作宣布成功，需要下一张截图。
                if !acted { finish(.finished, text) }
                return
            }
        }
        try check(generation)
        if first { throw LoopError("未收到可用动作") }
    }

    private func settle(_ eyes: any Eyes, _ generation: Int, acted: Bool) async throws -> Scene {
        var previous = try eyes.latest()
        var quiet = 0
        // 静止屏幕可能不产生新帧，动画也可能永不静止，两端都要有界。
        for _ in 0..<(acted ? 10 : 2) {
            try await Task.sleep(for: .milliseconds(65))
            try check(generation)
            let scene = try eyes.latest()
            quiet = scene.change(from: previous) < 0.002 ? quiet + 1 : 0
            previous = scene
            if quiet >= 2 { break }
        }
        return previous
    }
}
