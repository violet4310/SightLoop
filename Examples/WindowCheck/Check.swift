import AppKit
import LoopCore

// 只以窗口元数据限制投递范围，不读取 UI 控件。置前、移动、遮挡等变化都会使原定位失效。
struct Target {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let occlusions: [CGRect]

    static func locate(_ pid: pid_t) throws -> Target {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],0)
                as? [[String:Any]] else { throw LoopError("无法获取窗口位置") }
        var above = [CGRect]()
        for w in windows {
            // Hands 先移到落点再复查。WindowServer 的光标层会随之到达，光标本身不拦截点击。
            guard let layer = w[kCGWindowLayer as String] as? Int, layer >= 0,
                  layer != Int(CGWindowLevelForKey(.cursorWindow)) ,
                  let info = w[kCGWindowBounds as String] as? [String:Any],
                  let rect = CGRect(dictionaryRepresentation:info as CFDictionary),
                  let number = w[kCGWindowNumber as String] as? CGWindowID,
                  let owner = w[kCGWindowOwnerPID as String] as? pid_t,
                  rect.width > 1, rect.height > 1 else { continue }
            if owner == pid && layer == 0 && rect.width > 100 && rect.height > 100 {
                var display = CGDirectDisplayID(), count: UInt32 = 0
                guard CGGetDisplaysWithRect(rect,1,&display,&count) == .success, count == 1,
                      CGDisplayBounds(display).contains(rect) else { throw LoopError("目标跨屏或超出显示器 \(rect)") }
                return Target(id:number,pid:pid,frame:rect,occlusions:above.filter { $0.intersects(rect) })
            }
            if (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 { above.append(rect) }
        }
        throw LoopError("找不到可见窗口")
    }

    func validate(_ point: CGPoint?) throws {
        let live = try Self.locate(pid)
        guard live.id == id && live.frame == frame else { throw LoopError("窗口移动或切换，重新观察") }
        if let point, let obstacle = live.occlusions.first(where: { $0.contains(point) }) {
            throw LoopError("点击位置已被其他窗口遮挡 \(obstacle)")
        }
    }
}

// 对未激活的窗口只允许点击可见区域，键盘输入必须验证焦点，避免落入其他应用。
@MainActor final class FocusGuard: Hands {
    private let target: Target
    private let eyes: ScreenEyes
    private var click: CGPoint?
    private lazy var device = KeyboardHands(eyes:eyes,target:target.frame) { [unowned self] in
        try target.validate(click)
        if click == nil && NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid {
            throw LoopError("前台不是目标应用，停止按键")
        }
    }
    init(_ target: Target, _ eyes: ScreenEyes) { self.target = target; self.eyes = eyes }
    func perform(_ action: Action) async throws {
        click = nil
        if case .click(let p) = action { click = p.map(to:target.frame) }
        try await device.perform(action)
    }
    func release() { device.release() }
}

struct TerminalBrain: Brain {
    let imageURL: URL
    func plan(_ context: Context) -> Plan {
        Plan { emit in
            let image = context.view.overview
            try image.jpeg.write(to:self.imageURL,options:.atomic)
            print("FRAME \(context.view.scene.number)  \(image.width) × \(image.height)  |  JSON 数组或空行刷新")
            guard let line = readLine() else { throw LoopError("输入已关闭") }
            if line.isEmpty { try emit(.wait(100)); return }
            guard let batch = try JSONSerialization.jsonObject(with:Data(line.utf8)) as? [[String:Any]],
                  (1...6).contains(batch.count) else { throw LoopError("需要 1 到 6 条动作") }
            for object in batch {
                let data = try JSONSerialization.data(withJSONObject:object)
                let step = try Step.parse(String(decoding:data,as:UTF8.self),in:image)
                // 实测端仅接受无修饰数字按键与窗口内点击。禁止向其他应用投递文本和全局快捷键。
                switch step {
                case .act(.click), .done, .wait: break
                case .act(.key(let k)) where k.count == 1 && "0123456789".contains(k): break
                default: throw LoopError("不在实测动作范围内")
                }
                try emit(step)
            }
        }
    }
}

@main struct WindowCheck {
    @MainActor static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 3 else { throw LoopError("参数为目标 bundle ID、临时 JPEG 路径") }
            guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else { throw LoopError("本进程缺少录屏或辅助功能权限") }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier:args[1])
            guard apps.count == 1, let app = apps.first else { throw LoopError("请保留一个目标进程") }
            print("前台状态",app.isActive)
            let target = try Target.locate(app.processIdentifier)
            print("目标范围",target.frame)
            let eyes = ScreenEyes(windowID:target.id)
            let hands = FocusGuard(target,eyes)
            let loop = Harness()
            let brain = TerminalBrain(imageURL:URL(fileURLWithPath:args[2]))
            loop.begin("单窗口视觉实测",with:Session(eyes,brain,hands))
            var count = 0
            while loop.phase.running {
                try await Task.sleep(for:.milliseconds(40))
                if loop.log.count > count {
                    for item in loop.log.dropFirst(count) { print(item.text) }
                    count = loop.log.count
                }
            }
            print(loop.phase.rawValue,loop.message,loop.rounds,"轮",loop.actions,"次动作")
            if loop.phase != .finished { exit(1) }
        } catch { print(error.localizedDescription); exit(1) }
    }
}
