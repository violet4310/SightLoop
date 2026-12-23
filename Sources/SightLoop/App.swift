import AppKit
import SwiftUI
import LoopCore

@main @MainActor
struct SightLoop {
    static func main() {
        if let command = CommandLine.arguments.dropFirst().first, ["--configure", "--check-connection"].contains(command) {
            Task.detached { await KeyCommand.run(command) }
            dispatchMain()
        }
        let app = NSApplication.shared
        let controller = Controller()
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}

// 面板可以接收输入，点到其他应用时仍保持可见，不抢走主窗口身份。
@MainActor final class FloatingBar: NSPanel {
    static let resting = NSSize(width: 432, height: 56)
    static let working = NSSize(width: 292, height: 50)
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.resting),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "SightLoop"
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .floating
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            setFrameOrigin(NSPoint(x: (area.midX - frame.width/2).rounded(), y: area.minY + 36))
        }
    }

    func fit(running: Bool) {
        let size = running ? Self.working : Self.resting
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let x = min(max((frame.midX - size.width/2).rounded(), area.minX + 6), area.maxX - size.width - 6)
        let y = min(max(frame.minY, area.minY + 6), area.maxY - size.height - 6)
        let next = NSRect(origin: .init(x: x, y: y), size: size)
        if frame != next { setFrame(next, display: true) }
    }

    // 采集排除了本应用。模型看不见悬浮条，若目标落在条下，先让开再投递。
    func avoid(_ action: Action, on display: CGRect) {
        let points: [Point]
        switch action {
        case .click(let p), .move(let p), .double(let p), .right(let p), .scroll(let p,_,_): points = [p]
        case .drag(let a, let b): points = [a,b]
        default: return
        }
        let locations = points.map { p in
            let q = p.map(to:display)
            return CGPoint(x:q.x, y:display.height - q.y)
        }
        guard locations.contains(where: frame.insetBy(dx:-10,dy:-10).contains),
              let area = screen?.visibleFrame else { return }
        for y in [area.maxY-frame.height-22, area.minY+22, area.midY] {
            let origin = CGPoint(x:frame.minX,y:y)
            let candidate = CGRect(origin:origin,size:frame.size).insetBy(dx:-10,dy:-10)
            if !locations.contains(where:candidate.contains) { setFrameOrigin(origin); return }
        }
    }
}

@MainActor private final class DesktopHands: Hands {
    let device: KeyboardHands
    let display: CGRect
    let panel: FloatingBar
    init(eyes: ScreenEyes, panel: FloatingBar) {
        device = KeyboardHands(eyes:eyes)
        display = eyes.bounds
        self.panel = panel
    }
    func perform(_ action: Action) async throws {
        panel.avoid(action, on:display)
        try await device.perform(action)
    }
    func release() { device.release() }
}

@Observable @MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    enum Sheet { case settings, history }
    let loop = Harness()
    let credentials = Credentials()
    var live = UserDefaults.standard.bool(forKey:"desktopMode") {
        didSet {
            UserDefaults.standard.set(live,forKey:"desktopMode")
            credentials.resetEditor()
            if live { credentials.load() }
        }
    }
    var draft = ""
    var error = ""
    var focusRevision = 0
    var sheet: Sheet?
    @ObservationIgnored private var window: FloatingBar!
    @ObservationIgnored private var item: NSStatusItem!
    @ObservationIgnored private var rehearsal = Rehearsal()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if live { credentials.load() }
        window = FloatingBar()
        window.delegate = self
        let hosting = NSHostingView(rootView: Console(controller:self))
        // 唯一的窗口边界就是可见胶囊，不能留一个看不见的大窗口挡住桌面。
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin:.zero,size:FloatingBar.resting)
        window.contentView = hosting
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(bringBack)
        let main = NSMenu()
        for (title, entries) in [
            ("SightLoop", [("收起悬浮条", "hideBar:", "w"), ("退出 SightLoop", "terminate:", "q")]),
            ("编辑", [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),
                    ("粘贴","paste:","v"),("全选","selectAll:","a")])
        ] {
            let menu = NSMenu(title: title)
            for (label, action, key) in entries {
                let actionItem = menu.addItem(withTitle:label, action:NSSelectorFromString(action), keyEquivalent:key)
                if action == "hideBar:" { actionItem.target = self }
            }
            let parent = NSMenuItem()
            parent.submenu = menu
            main.addItem(parent)
        }
        NSApp.mainMenu = main
        loop.onPhase = { [weak self] phase in self?.update(phase) }
        update(.idle)
    }

    private func update(_ phase: Phase) {
        item.button?.image = NSImage(systemSymbolName: phase.running ? "pause.circle.fill" : "cursorarrow.rays",
                                     accessibilityDescription: "SightLoop")
        item.button?.toolTip = phase.running ? "暂停并插话" : "显示或收起 SightLoop"
        if phase.running {
            if phase == .starting {
                sheet = nil
                window.fit(running:true)
                if live {
                    // 释放输入焦点，保持状态条可见，真实键盘事件应交给用户原来的应用。
                    window.orderOut(nil)
                    if NSApp.isActive { NSApp.deactivate() }
                }
                window.orderFrontRegardless()
            }
        } else {
            Interrupts.shared.disarm()
            show()
        }
    }

    private func show() {
        window.fit(running:false)
        NSApp.unhideWithoutActivation()
        window.makeKeyAndOrderFront(nil)
        focusRevision += 1
    }

    @objc func hideBar(_ sender: Any?) {
        if loop.phase.running { loop.pause() }
        sheet = nil
        window.orderOut(nil)
    }

    @objc private func bringBack() {
        if loop.phase.running { loop.pause() }
        else if window.isVisible { hideBar(nil) }
        else { show() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if live && loop.phase.running { loop.pause() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if loop.phase.running { loop.pause() } else { show() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        loop.onPhase = nil
        loop.stop()
        Interrupts.shared.disarm()
    }

    func permissions() {
        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        error = CGPreflightScreenCaptureAccess() && AXIsProcessTrusted()
            ? "屏幕录制和辅助功能已就绪。" : "请在系统设置中允许屏幕录制和辅助功能，必要时重开应用。"
    }

    private func explain(_ message: String) {
        error = message
        sheet = .settings
    }

    func submit() {
        guard !loop.phase.running else { return }
        let resume = loop.phase == .paused
        var task = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !resume && task.isEmpty {
            if live { focusRevision += 1; return }
            task = "周五下午三点，整理本周笔记"
        }
        let session: Session
        if live {
            guard credentials.loaded, !credentials.busy else {
                credentials.load()
                sheet = .settings
                return
            }
            let key = credentials.key
            guard !key.isEmpty else { explain("请填写 DeepSeek API Key 后再开始。"); return }
            guard CGPreflightScreenCaptureAccess(), AXIsProcessTrusted() else {
                explain("请先允许屏幕录制和辅助功能。"); return
            }
            let eyes = ScreenEyes()
            session = Session(eyes, DeepSeek(token:key), DesktopHands(eyes:eyes,panel:window))
        } else {
            if !resume { rehearsal = Rehearsal() }
            session = Session(rehearsal, rehearsal, Rehearsal.Writer(rehearsal))
        }
        do {
            try Interrupts.shared.arm(live: live) { [weak self] stop in
                guard let self else { return }
                if stop { self.loop.stop() } else { self.loop.pause() }
            }
        } catch {
            explain(error.localizedDescription)
            return
        }
        error = ""; draft = ""; sheet = nil
        loop.begin(task, with:session, resume:resume)
    }
}
