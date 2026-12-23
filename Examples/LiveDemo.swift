import os
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// 实机模型演示只替换观察与操作设备。只给模型发送画布像素，随机编号不进入任务文字。
@MainActor final class Desk: Eyes, Hands {
    private let number = String(Int.random(in: 1000...9999))
    private var notes = ["", ""]
    private(set) var focused: Int?
    private var selected = false
    private var pointer: CGPoint?
    private let cards = [CGRect(x:32,y:116,width:435,height:260), CGRect(x:493,y:116,width:435,height:260)]
    private let colors = [NSColor(red:0.88,green:0.38,blue:0.06,alpha:1),NSColor(red:0.02,green:0.49,blue:0.49,alpha:1)]
    private let ink = NSColor(red:0.07,green:0.14,blue:0.2,alpha:1)
    private var board: CGImage!
    private let state = OSAllocatedUnfairLock(initialState: Scene(0,[0]))
    private var frames: [(CGImage, String, Double)] = []
    let startTime = ContinuousClock.now

    func start() async throws {}
    func stop() async {}
    nonisolated func latest() -> Scene { state.withLock { $0 } }
    func release() {}
    var verified: Bool { notes == ["", "周六 10:00 · " + number] }

    private func render(height: Int, _ draw: () -> Void) -> CGImage {
        let ctx = CGContext(data:nil,width:960,height:height,bitsPerComponent:8,bytesPerRow:0,
                            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x:0,y:CGFloat(height)); ctx.scaleBy(x:1,y:-1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx,flipped:true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    private func label(_ s:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:NSColor,_ bold:Bool = false) {
        (s as NSString).draw(at:CGPoint(x:x,y:y), withAttributes:[
            .font:NSFont.systemFont(ofSize:size,weight:bold ? .semibold : .regular),.foregroundColor:color])
    }

    private func refresh() {
        board = render(height:410) {
            NSColor(white:0.96,alpha:1).setFill()
            NSRect(x:0,y:0,width:960,height:410).fill()
            label("双便签",32,33,32,ink,true)
            label("本次编号",672,43,21,ink)
            label(number,792,29,40,ink,true)
            for i in 0...1 {
                let rect = cards[i], active = focused == i
                let path = NSBezierPath(roundedRect:rect,xRadius:20,yRadius:20)
                colors[i].blended(withFraction:0.88,of:.white)!.setFill()
                path.fill()
                colors[i].setStroke()
                path.lineWidth = active ? 5 : 1
                path.stroke()
                label(i == 0 ? "橙色便签" : "青色便签",rect.minX+25,141,22,colors[i],true)
                let field = NSRect(x:rect.minX+22,y:196,width:391,height:138)
                NSColor.white.setFill()
                NSBezierPath(roundedRect:field,xRadius:10,yRadius:10).fill()
                if active && selected && !notes[i].isEmpty {
                    NSColor.selectedTextBackgroundColor.setFill()
                    field.insetBy(dx:14,dy:46).fill()
                }
                if !notes[i].isEmpty { label(String(notes[i].prefix(20)),field.minX+20,244,28,ink,true) }
                else if active { label("│",field.minX+16,242,30,colors[i],true) }
                else { label("点击输入…",field.minX+20,247,23,.gray) }
            }
            if let p = pointer {
                let ring = NSBezierPath(ovalIn:NSRect(x:p.x-10,y:p.y-10,width:20,height:20))
                ink.withAlphaComponent(0.25).setFill(); ring.fill()
                ink.setStroke(); ring.lineWidth = 2; ring.stroke()
            }
        }
        var bytes = [UInt8](repeating:0,count:128*72)
        bytes.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(data:ptr.baseAddress,width:128,height:72,bitsPerComponent:8,bytesPerRow:128,
                                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
            ctx.draw(board,in:CGRect(x:0,y:0,width:128,height:72))
        }
        let scene = Scene(latest().number+1, bytes)
        state.withLock { $0 = scene }
    }

    func snapshot(edge:Int, region:Region?) async throws -> Viewport {
        if board == nil { refresh() }
        return try ScreenEyes.render(latest(),CIImage(cgImage:board),edge:edge,region:region)
    }

    func perform(_ action: Action) async throws {
        try Task.checkCancellation()
        let screen = CGRect(x:0,y:0,width:960,height:410)
        switch action {
        case .move(let p): pointer = p.map(to:screen)
        case .click(let p), .double(let p):
            let point = p.map(to:screen)
            pointer = point
            focused = cards.firstIndex { $0.contains(point) }
            selected = false
        case .key("cmd+a"): selected = true
        case .key("delete"), .key("backspace"):
            if let i = focused { notes[i] = selected ? "" : String(notes[i].dropLast()) }
            selected = false
        case .type(let text):
            if let i = focused { notes[i] = (selected ? "" : notes[i]) + text }
            selected = false
        default: throw LoopError("此隔离画布不支持该动作")
        }
        refresh()
        capture("模型动作", action.label)
    }

    func capture(_ stage:String,_ detail:String) {
        if board == nil { refresh() }
        let t = (ContinuousClock.now - startTime) / .seconds(1)
        let frame = render(height:558) {
            ink.setFill()
            NSRect(x:0,y:0,width:960,height:558).fill()
            label("SightLoop",32,15,24,.white,true)
            label("DeepSeek Flash    /    隔离画布",190,20,17,.lightGray)
            label(String(format:"+ %.2f s",t),808,17,20,.white,true)
            NSImage(cgImage:board,size:NSSize(width:960,height:410)).draw(
                in:NSRect(x:0,y:62,width:960,height:410),from:.zero,operation:.copy,fraction:1,
                respectFlipped:true,hints:nil)
            label(stage,32,499,22,NSColor(red:0.41,green:0.91,blue:0.84,alpha:1),true)
            label(String(detail.prefix(36)),168,497,24,.white,true)
        }
        let line = stage + "  " + detail
        frames.append((frame,line,t))
        print(String(format:"%.3f s  ",t) + line)
    }

    func save() throws {
        let url = URL(fileURLWithPath:"dist/DeepSeek-demo.gif")
        guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count,nil)
        else { throw LoopError("无法生成回放") }
        CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        // 每步至少停留一秒多，避免插话及同批动作在回放时一闪而过。角标保留真实时间。
        for (index, frame) in frames.enumerated() {
            let delay = index == frames.count-1 ? 3.5 : max(1.65,min(4,frames[index+1].2-frame.2))
            CGImageDestinationAddImage(gif,frame.0,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:delay]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else { throw LoopError("无法写入回放") }
    }
}

@main struct Demo {
    @MainActor static func main() async throws {
        var password = [CChar](repeating:0,count:256)
        guard readpassphrase("DeepSeek API key: ", &password,password.count,RPP_REQUIRE_TTY) != nil else { return }
        let key = String(decoding:password.prefix { $0 != 0 }.map { UInt8(bitPattern:$0) },as:UTF8.self)
        guard !key.isEmpty else { return }
        let desk = Desk(), loop = Harness()
        let session = Session(desk,DeepSeek(token:key),desk)
        let goal = "在橙色便签里输入「周五 15:00 · 编号」，把编号替换成画面上的四位数字，不加引号。先单击输入区，下一轮看到焦点再输入，最后看图核对。"
        let change = "改主意了。橙色便签留空，只在青色便签里输入「周六 10:00 · 编号」，把编号替换成画面上的四位数字。不要输入引号。点击输入区后再输入，核对两张便签。"
        desk.capture("原始任务","在橙色便签写入「周五 15:00 · 画面编号」")
        loop.begin(goal,with:session)
        var revised = false
        while loop.phase.running {
            try await Task.sleep(for:.milliseconds(5))
            // 测试脚本只负责在首次选中时插话，目标定位及要输入的实际内容全部由模型输出。
            if !revised && desk.focused == 0 && loop.actions > 0 && loop.phase.running {
                revised = true
                loop.pause()
                desk.capture("模拟插话","改到青色便签，时间改为周六 10:00，橙色留空")
                loop.begin(change,with:session,resume:true)
            }
            if loop.rounds > 9 || (ContinuousClock.now - desk.startTime) > .seconds(75) { loop.stop() }
        }
        print(loop.phase.rawValue,loop.message)
        guard revised, desk.verified, loop.phase == .finished else {
            print("未通过独立核验，未生成成功回放。")
            exit(1)
        }
        desk.capture("核验通过","编号、时间与目标正确，橙色留空   ·   \(loop.rounds) 轮推理")
        try desk.save()
    }
}
