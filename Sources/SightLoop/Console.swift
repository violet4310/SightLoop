import SwiftUI
import LoopCore

private let mint = Color(red:0.38,green:1,blue:0.87)

private struct Frost: NSViewRepresentable {
    func makeNSView(context: NSViewRepresentableContext<Self>) -> NSVisualEffectView {
        let effect = NSVisualEffectView()
        effect.blendingMode = .behindWindow
        effect.material = .hudWindow
        effect.state = .active
        effect.appearance = NSAppearance(named:.darkAqua)
        return effect
    }
    func updateNSView(_ view: NSVisualEffectView, context: NSViewRepresentableContext<Self>) {}
}

// 只让图标成为拖动区域，留出整个输入区用于光标定位和选词。
private struct Handle: NSViewRepresentable {
    final class Grip: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
        override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: NSViewRepresentableContext<Self>) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: NSViewRepresentableContext<Self>) {}
}

private struct LoopMark: View {
    let running: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(mint.opacity(0.2)).blur(radius:7)
            Circle().trim(from:0.02,to:0.82)
                .stroke(AngularGradient(colors:[.cyan,mint,.cyan,mint],center:.center),
                        style:StrokeStyle(lineWidth:3.7,lineCap:.round))
                .rotationEffect(.degrees(-7)).frame(width:21,height:21).offset(x:-1,y:1)
            Image(systemName:"location.north.fill").font(.system(size:14,weight:.bold))
                .rotationEffect(.degrees(39)).foregroundStyle(.white).offset(x:8,y:-7)
        }
        .frame(width:32,height:32)
        .phaseAnimator(running && !reduceMotion ? [false,true] : [false]) { content, pulse in
            content.scaleEffect(pulse ? 0.86 : 1)
        } animation: { _ in .easeInOut(duration:0.84) }
        .overlay { Handle().help("拖动悬浮条") }
        .accessibilityLabel("SightLoop")
    }
}

struct Console: View {
    @Bindable var controller: Controller
    @FocusState private var focused: Bool
    private var loop: Harness { controller.loop }
    private var paused: Bool { loop.phase == .paused }
    private var hasNote: Bool { !loop.message.isEmpty && controller.draft.isEmpty && loop.phase != .stopped }
    private var placeholder: String {
        if paused { return "补充要求，或回车继续" }
        return controller.live ? "需要我做什么？" : "试试写一条便签…"
    }

    var body: some View {
        HStack(spacing:10) {
            LoopMark(running:loop.phase.running)
            if loop.phase.running { working } else { composer }
        }
        .padding(.leading,13).padding(.trailing,10)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background {
            ZStack {
                Frost()
                LinearGradient(colors:[Color(red:0.04,green:0.09,blue:0.13).opacity(0.54),
                                       Color.black.opacity(0.33)],startPoint:.topLeading,endPoint:.bottomTrailing)
                RadialGradient(colors:[mint.opacity(0.15),.clear],center:.leading,startRadius:0,endRadius:85)
            }
        }
        .clipShape(Capsule())
        .overlay {
            Capsule().strokeBorder(.linearGradient(colors:[.white.opacity(0.36),.white.opacity(0.09),.white.opacity(0.19)],
                                                     startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:1)
                .allowsHitTesting(false)
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .tint(mint)
        .environment(\.colorScheme,.dark)
        .popover(isPresented:Binding(get:{ controller.sheet != nil },set:{ if !$0 { controller.sheet = nil } }),
                 arrowEdge:.bottom) {
            Details(controller:controller)
        }
        .onChange(of:controller.focusRevision) { focused = true }
        .onChange(of:controller.sheet) { _, sheet in
            if sheet == nil {
                controller.credentials.resetEditor()
                controller.error = ""
                focused = true
            }
        }
        .onExitCommand {
            if loop.phase.running { loop.pause() } else { controller.hideBar(nil) }
        }
    }

    @ViewBuilder private var composer: some View {
        VStack(alignment:.leading,spacing:2) {
            if hasNote {
                Button { controller.sheet = .history } label: {
                    HStack(spacing:4) {
                        Image(systemName:paused ? "pause.fill" : loop.phase == .failed ? "exclamationmark.triangle" : "checkmark")
                        Text(loop.message).lineLimit(1).truncationMode(.tail)
                    }
                    .font(.system(size:11,weight:.medium))
                    .foregroundStyle(loop.phase == .failed ? Color.orange : mint)
                }.help("查看完整结果")
            }
            // 系统占位符在半透明深色面板上还会额外降亮度，单独绘制以保持浅色桌面下可读。
            ZStack(alignment:.leading) {
                if controller.draft.isEmpty {
                    Text(placeholder).foregroundStyle(.white.opacity(0.80)).lineLimit(1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextField("",text:$controller.draft)
                    .accessibilityLabel(paused ? "补充要求" : "任务指令")
                    .accessibilityHint(placeholder)
                    .textFieldStyle(.plain).focused($focused).onSubmit(controller.submit)
            }
            .font(.system(size:hasNote ? 13 : 15))
            .frame(maxWidth:.infinity,alignment:.leading)
        }
        if paused {
            action("stop.fill","停止任务",color:Color.red.opacity(0.8)) { loop.stop() }
        } else {
            Button { controller.sheet = .settings } label: {
                HStack(spacing:4) {
                    Text(controller.live ? "桌面" : "演示").font(.system(size:12,weight:.medium))
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
                }
                .foregroundStyle(controller.live ? mint : .white.opacity(0.85))
                .padding(.horizontal,10).frame(height:28)
                .background(.white.opacity(0.09),in:Capsule())
            }
            .accessibilityLabel("模式与设置").help("模式、设置与任务记录")
        }
        let resume = paused && controller.draft.isEmpty
        action(resume ? "play.fill" : "arrow.up",resume ? "继续" : paused ? "改口并继续" : controller.live ? "开始操作" : "开始演示",
               color:mint, primary:true, perform:controller.submit)
    }

    @ViewBuilder private var working: some View {
        Button { loop.pause() } label: {
            HStack(spacing:7) {
                Text(loop.phase.rawValue).font(.system(size:14,weight:.semibold)).fixedSize()
                Text(loop.latestInstruction).font(.system(size:12)).foregroundStyle(.white.opacity(0.66)).lineLimit(1)
                Spacer(minLength:0)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.help("暂停并插话  ⌃⌥空格")
        action("pause.fill","暂停并插话",color:.white) { loop.pause() }
        action("stop.fill","停止任务",color:.white,primary:true) { loop.stop() }
    }

    private func action(_ icon:String,_ title:String,color:Color,primary:Bool = false,
                        perform:@escaping () -> Void) -> some View {
        Button(action:perform) {
            Image(systemName:icon)
                .font(.system(size:icon == "arrow.up" ? 18 : 13,weight:.bold))
                .foregroundStyle(primary ? Color(red:0.04,green:0.11,blue:0.12) : color)
                .frame(width:primary ? 34 : 28,height:primary ? 34 : 28)
                .background(primary ? color : .white.opacity(0.10),in:Circle())
                .contentShape(Circle())
        }.accessibilityLabel(title).help(title)
    }
}

private struct Details: View {
    @Bindable var controller: Controller
    private var loop: Harness { controller.loop }
    private var history: Bool { controller.sheet == .history }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(history ? "任务记录" : "SightLoop").font(.headline)
                Spacer()
                Button(history ? "设置" : "任务记录") { controller.sheet = history ? .settings : .history }
                    .buttonStyle(.link)
                Button { controller.sheet = nil } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("关闭")
            }
            if history { journal } else { settings }
        }
        .padding(17).frame(width:338)
    }

    @ViewBuilder private var settings: some View {
        Picker("模式",selection:$controller.live) {
            Text("离线演示").tag(false)
            Text("真实桌面").tag(true)
        }.pickerStyle(.segmented).labelsHidden().disabled(loop.phase == .paused || controller.credentials.busy)
            .onChange(of:controller.live) { controller.error = "" }
        if controller.live {
            KeyEditor(keys:controller.credentials)
            Text("开始后会向 DeepSeek 发送主屏截图、指令与近期反馈，并直接操作键鼠。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            Button("检查权限",action:controller.permissions)

        } else {
            Text("将输入的文字写入模拟便签。无需联网，不会操作真实桌面。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        if !controller.error.isEmpty {
            Text(controller.error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
        }
        Divider()
        HStack {
            Text("暂停  ⌃⌥空格")
            Spacer()
            Text("停止  ⌃⌥Esc")
        }.foregroundStyle(.secondary).font(.callout)
        HStack {
            Button("收起") { controller.hideBar(nil) }
            Button("退出") { NSApp.terminate(nil) }
            Spacer()
            let saving = controller.live && controller.credentials.hasDraft
            Button(saving ? "保存并完成" : "完成") {
                if saving { controller.credentials.save { controller.sheet = nil } }
                else { controller.sheet = nil }
            }
            .buttonStyle(.borderedProminent)
            .disabled(controller.live && controller.credentials.busy)
        }
    }

    @ViewBuilder private var journal: some View {
        if loop.log.isEmpty {
            Text("运行后可以在这里查看画面和操作记录。").foregroundStyle(.secondary)
        } else {
            HStack {
                Text("\(loop.rounds) 轮  ·  \(loop.actions) 次操作")
                Spacer()
                if let ms = loop.firstStepMS { Text("首条 \(ms) ms") }
            }.font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if let picture = loop.frame?.overview, let image = NSImage(data:picture.jpeg) {
                        Image(nsImage:image).resizable().scaledToFit().clipShape(.rect(cornerRadius:10))
                    }
                    ForEach(loop.log.reversed()) { entry in
                        HStack(alignment:.top,spacing:9) {
                            Image(systemName:entry.icon).foregroundStyle(.teal).frame(width:16)
                            Text(entry.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
            }.frame(height:295)
        }
    }
}

private struct KeyEditor: View {
    @Bindable var keys: Credentials

    var body: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("DeepSeek API Key").fontWeight(.medium)
                Spacer()
                if keys.busy {
                    ProgressView().controlSize(.small)
                } else if !keys.loaded {
                    Button("重试") { keys.load() }
                } else if keys.needsEntry {
                    Link("获取密钥 ↗",destination:URL(string:"https://platform.deepseek.com/api_keys")!)
                } else {
                    Label(keys.saved != nil ? "已存入钥匙串" : "来自环境变量",systemImage:"checkmark.circle.fill")
                        .foregroundStyle(.teal)
                }
            }.font(.callout)
            if keys.loaded {
                if keys.needsEntry {
                    SecureField(keys.editing ? "输入新的 API Key" : "粘贴 API Key，保存后自动读取",text:$keys.draft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { if keys.hasDraft { keys.save() } }
                        .disabled(keys.busy)
                    HStack {
                        Button("保存到钥匙串") { keys.save() }.disabled(!keys.hasDraft)
                        if keys.editing { Button("取消") { keys.resetEditor() } }
                    }.disabled(keys.busy)
                } else if keys.removing {
                    Text("从本机移除密钥？不会注销 DeepSeek 平台上的密钥。")
                        .font(.callout).fixedSize(horizontal:false,vertical:true)
                    HStack {
                        Button("取消") { keys.resetEditor() }
                        Button("确认移除",role:.destructive) { keys.remove() }
                    }.disabled(keys.busy)
                } else {
                    HStack {
                        Button("测试连接") { keys.test() }
                        Button(keys.saved == nil ? "配置本机密钥" : "更换") {
                            keys.resetEditor()
                            keys.editing = true
                        }
                        if keys.saved != nil {
                            Button("移除") { keys.resetEditor(); keys.removing = true }
                        }
                    }.disabled(keys.busy)
                }
            }
            if !keys.note.isEmpty {
                Text(keys.note).font(.callout).foregroundStyle(keys.failed ? Color.orange : .teal)
                    .fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}
