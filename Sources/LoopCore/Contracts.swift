import Foundation

package struct LoopError: LocalizedError, Sendable {
    let message: String
    package init(_ message: String) { self.message = message }
    package var errorDescription: String? { message }
}

// 整个系统只用主屏左上角为原点的千分坐标。裁剪和 Retina 缩放不改变动作空间。
package struct Point: Equatable, Sendable {
    package let x, y: Int
    package init(_ x: Int, _ y: Int) { self.x = x; self.y = y }

    package func map(to rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(x) * (rect.width - 1) / 1000,
                y: rect.minY + CGFloat(y) * (rect.height - 1) / 1000)
    }
}

package struct Region: Equatable, Sendable {
    package let start, end: Point
    package init(_ start: Point, _ end: Point) { self.start = start; self.end = end }
    var label: String { "(\(start.x),\(start.y))–(\(end.x),\(end.y))" }
}

package enum Action: Equatable, Sendable {
    case move(Point), click(Point), double(Point), right(Point), drag(Point, Point)
    case scroll(Point, Int, Int), key(String), type(String)

    package var label: String {
        func xy(_ p: Point) -> String { "(\(p.x), \(p.y))" }
        return switch self {
        case .move(let p): "移动 " + xy(p)
        case .click(let p): "单击 " + xy(p)
        case .double(let p): "双击 " + xy(p)
        case .right(let p): "右击 " + xy(p)
        case .drag(let p, let q): "拖动 " + xy(p) + " → " + xy(q)
        case .scroll(let p, let dx, let dy): "滚动 " + xy(p) + " Δ\(dx),\(dy)"
        case .key(let key): "按键 " + key
        case .type(let text): "输入 \(text.count) 个字符"
        }
    }

    var feedback: String {
        if case .type(let s) = self { return label + " " + String(s.prefix(100)).debugDescription }
        return label
    }
}

// 观察、等待和对话只影响调度，绝不转成额外的系统执行能力。
package enum Step: Equatable, Sendable {
    case act(Action), zoom(Region), wait(Int), ask(String), done(String)
}

package struct Scene: Sendable {
    package let number: UInt64
    package let samples: [UInt8]
    package init(_ number: UInt64, _ samples: [UInt8]) {
        self.number = number; self.samples = samples
    }

    // 与推理的原始画面比，避免缓慢渐变逐帧累积后仍被当成静止画面。
    package func change(from other: Scene) -> Double {
        guard samples.count == other.samples.count, !samples.isEmpty else { return 1 }
        var changed = 0
        for i in samples.indices where abs(Int(samples[i]) - Int(other.samples[i])) > 22 { changed += 1 }
        return Double(changed) / Double(samples.count)
    }
}

package struct Picture: Sendable {
    package let jpeg: Data
    package let width, height: Int
    package init(_ data: Data, _ width: Int, _ height: Int) {
        jpeg = data; self.width = width; self.height = height
    }
}

package struct Viewport: Sendable {
    package let scene: Scene
    package let overview: Picture
    package let detail: Picture?
    package init(_ scene: Scene, _ overview: Picture, _ detail: Picture? = nil) {
        self.scene = scene; self.overview = overview; self.detail = detail
    }
}

package struct Context: Sendable {
    package let instructions: [String]
    package let history: [String]
    package let view: Viewport
    package let region: Region?
}

package protocol Eyes: Sendable {
    func start() async throws
    func stop() async
    func latest() throws -> Scene
    func snapshot(edge: Int, region: Region?) async throws -> Viewport
}

package protocol Brain: Sendable {
    func plan(_ context: Context) -> Plan
}

package struct Plan: Sendable {
    let steps: AsyncThrowingStream<Step, Error>
    private let producer: Task<Void, Never>
    func cancel() { producer.cancel() }

    // 消费者正执行拖动时，网络仍能收下一条指令。不能为腾空间静默丢掉中间步骤。
    package init(_ produce: @escaping @Sendable (@Sendable (Step) throws -> Void) async throws -> Void) {
        let (stream, output) = AsyncThrowingStream<Step, Error>.makeStream(bufferingPolicy: .bufferingOldest(8))
        steps = stream
        producer = Task.detached {
            do {
                try await produce { step in
                    try Task.checkCancellation()
                    guard case .enqueued = output.yield(step) else { throw LoopError("动作队列已满") }
                }
                output.finish()
            } catch { output.finish(throwing: error) }
        }
    }
}

@MainActor package protocol Hands: AnyObject {
    func perform(_ action: Action) async throws
    func release()
}
