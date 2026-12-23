import AppKit
import Carbon.HIToolbox
import LoopCore

// 只在运行期间占用快捷键。系统热键不依赖控制台是否在前台。
@MainActor final class Interrupts {
    static let shared = Interrupts()
    private var handler: EventHandlerRef?
    private var bindings: [EventHotKeyRef] = []
    private var monitor: Any?
    private var callback: ((Bool) -> Void)?

    func arm(live: Bool, callback: @escaping (Bool) -> Void) throws {
        disarm()
        self.callback = callback
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let error = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x534C4F50 else { return OSStatus(eventNotHandledErr) }
            let stop = key.id == 2
            MainActor.assumeIsolated { Interrupts.shared.callback?(stop) }
            return noErr
        }, 1, &spec, nil, &handler)
        guard error == noErr else { disarm(); throw LoopError("无法安装打断快捷键") }
        for (index, code) in [kVK_Space, kVK_Escape].enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x534C4F50, id: UInt32(index + 1))
            guard RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), id,
                                      GetApplicationEventTarget(), 0, &ref) == noErr, let ref else {
                disarm()
                throw LoopError("打断快捷键已被占用，请检查 ⌃⌥空格 和 ⌃⌥Esc")
            }
            bindings.append(ref)
        }
        guard live else { return }
        // 用户主动操作就让出控制权。只看事件来源，不记录键值或输入内容。
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { event in
            guard let cg = event.cgEvent, cg.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
            MainActor.assumeIsolated { Interrupts.shared.callback?(false) }
        }
    }

    func disarm() {
        callback = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        for binding in bindings { UnregisterEventHotKey(binding) }
        bindings.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
