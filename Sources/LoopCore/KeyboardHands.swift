import CoreGraphics
import ApplicationServices
import Foundation

@MainActor package final class KeyboardHands: Hands {
    private let bounds: CGRect
    private let validate: () throws -> Void
    private let send: (CGEvent) -> Void
    private var dragRelease: CGEvent?
    private let source = CGEventSource(stateID: .privateState)

    package convenience init(eyes: ScreenEyes, target: CGRect? = nil,
                             validateTarget: @escaping () throws -> Void = {}) {
        self.init(bounds: target ?? eyes.bounds, validate: {
            try validateTarget()
            guard AXIsProcessTrusted() else { throw LoopError("辅助功能权限不可用") }
            _ = try eyes.latest()
        }, send: { $0.post(tap: .cghidEventTap) })
    }

    // 测试注入事件接收器，验证真实 CGEvent 序列而不接触用户桌面。
    init(bounds: CGRect, validate: @escaping () throws -> Void, send: @escaping (CGEvent) -> Void) {
        self.bounds = bounds; self.validate = validate; self.send = send
    }

    package func release() {
        if let event = dragRelease { send(event); dragRelease = nil }
    }

    private func check() throws {
        try Task.checkCancellation()
        try validate()
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton = .left) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: p, mouseButton: button) else { throw LoopError("无法创建鼠标事件") }
        event.flags = []
        return event
    }

    package func perform(_ action: Action) async throws {
        try check()
        switch action {
        case .move(let point): send(try mouse(.mouseMoved, point.map(to: bounds)))
        case .click(let point), .double(let point), .right(let point):
            let p = point.map(to: bounds)
            let right = action == .right(point)
            let button: CGMouseButton = right ? .right : .left
            send(try mouse(.mouseMoved, p))
            for i in 1...(action == .double(point) ? 2 : 1) {
                if i == 2 { try await Task.sleep(for: .milliseconds(60)) }
                try check()
                let down = try mouse(right ? .rightMouseDown : .leftMouseDown, p, button: button)
                let up = try mouse(right ? .rightMouseUp : .leftMouseUp, p, button: button)
                for event in [down,up] {
                    event.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                    send(event)
                }
            }
        case .drag(let start, let end):
            let a = start.map(to: bounds), b = end.map(to: bounds)
            send(try mouse(.mouseMoved, a))
            let down = try mouse(.leftMouseDown, a)
            dragRelease = try mouse(.leftMouseUp, a)
            send(down)
            defer { release() }
            for i in 1...24 {
                try await Task.sleep(for: .milliseconds(12))
                try check()
                let f = CGFloat(i) / 24
                let p = CGPoint(x: a.x + (b.x-a.x)*f, y: a.y + (b.y-a.y)*f)
                dragRelease?.location = p
                send(try mouse(.leftMouseDragged, p))
            }
        case .scroll(let point, let dx, let dy):
            let p = point.map(to: bounds)
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { throw LoopError("无法创建滚动事件") }
            send(try mouse(.mouseMoved, p))
            event.location = p; event.flags = []
            send(event)
        case .key(let chord):
            let (code, flags) = try Self.chord(chord)
            try stroke(code, flags, [])
        case .type(let text):
            // 按 Unicode 标量切块以保留代理对，避免覆盖剪贴板并允许中途取消。
            var units: [UInt16] = []
            for scalar in text.unicodeScalars {
                if units.count + scalar.utf16.count > 16 {
                    try stroke(0, [], units)
                    units.removeAll(keepingCapacity: true)
                    try await Task.sleep(for: .milliseconds(18))
                    try check()
                }
                units.append(contentsOf: scalar.utf16)
            }
            if !units.isEmpty { try stroke(0, [], units) }
        }
    }

    private func stroke(_ code: CGKeyCode, _ flags: CGEventFlags, _ units: [UInt16]) throws {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        else { throw LoopError("无法创建按键事件") }
        // 成对事件之间没有挂起点，取消不会留下按住的键。
        for event in [down, up] {
            event.flags = flags
            if !units.isEmpty { event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units) }
            send(event)
        }
    }

    static func chord(_ chord: String) throws -> (CGKeyCode, CGEventFlags) {
        let keys: [String:CGKeyCode] = [
            "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,
            "q":12,"w":13,"e":14,"r":15,"y":16,"t":17,"1":18,"2":19,"3":20,"4":21,
            "6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,"]":30,"o":31,
            "u":32,"[":33,"i":34,"p":35,"return":36,"enter":36,"l":37,"j":38,"'":39,
            "k":40,";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47,"tab":48,
            "space":49,"`":50,"delete":51,"backspace":51,"esc":53,"escape":53,
            "home":115,"pageup":116,"forwarddelete":117,"end":119,"pagedown":121,
            "left":123,"right":124,"down":125,"up":126
        ]
        let mods: [String:CGEventFlags] = ["cmd":.maskCommand,"ctrl":.maskControl,"alt":.maskAlternate,
                                         "option":.maskAlternate,"shift":.maskShift]
        let parts = chord.components(separatedBy: "+")
        guard let name = parts.last, let code = keys[name] else { throw LoopError("不支持的按键") }
        var flags = CGEventFlags()
        for name in parts.dropLast() {
            guard let mod = mods[name], !flags.contains(mod) else { throw LoopError("无效的组合键") }
            flags.insert(mod)
        }
        return (code, flags)
    }
}
