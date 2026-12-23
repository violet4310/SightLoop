import Testing
import Foundation
import CoreImage
import ImageIO
@testable import LoopCore

@Test func fragmentedSSE() throws {
    var parser = DeltaParser(grid: PixelGrid(width: 960, height: 410))
    var results = [Step]()
    func delta(_ s: String) throws {
        let json = try JSONSerialization.data(withJSONObject:["choices":[["delta":["content":s]]]])
        try parser.feed("data: " + String(decoding:json, as:UTF8.self)) { results.append($0) }
    }
    try parser.feed(": keep-alive") { results.append($0) }
    try delta(#"{"op":"type","text":"中"#)
    #expect(results.isEmpty)
    try delta("文\"}\n{\"op\":\"key\",\"key\":\"cmd+a\"}\n{\"op\":\"wait\",\"ms\":300}")
    #expect(results == [.act(.type("中文")), .act(.key("cmd+a"))])
    try parser.feed("data: [DONE]") { results.append($0) }
    #expect(results.last == .wait(300) && parser.finished)
}

@Test(arguments: [
    #"{"op":"open_app","text":"demo"}"#, #"{"op":"click","x":-1,"y":50}"#,
    #"{"op":"drag","x":1,"y":1,"x2":2,"y2":1001}"#, #"{"op":"move","x":true,"y":1}"#,
    #"{"op":"click","x":5,"y":10,"count":2}"#, #"{"op":"type","text":"A\nB"}"#,
    #"{"op":"zoom","x":600,"y":1,"x2":45,"y2":2}"#, #"{"op":"wait","ms":999999}"#
])
func invalidSteps(_ line: String) {
    #expect(throws: LoopError.self) { try Step.parse(line, grid: PixelGrid(width: 1001, height: 1001)) }
}

@Test func realImageResizeCropAndWireFormat() throws {
    let rect = CGRect(x:0, y:0, width:2000, height:1000)
    let bottom = CIImage(color:.blue).cropped(to:rect)
    let top = CIImage(color:.red).cropped(to:CGRect(x:0, y:500, width:2000, height:500))
    let region = Region(Point(100,100), Point(400,300))
    let image = try ScreenEyes.render(Scene(1,[1]), top.composited(over:bottom), edge:1000, region:region)
    let detail = try #require(image.detail)
    let jpeg = try #require(CIImage(data:detail.jpeg))
    #expect(image.overview.width == 1000 && image.overview.height == 500)
    #expect((600...603).contains(detail.width))
    var rgba = [UInt8](repeating:0,count:4)
    CIContext().render(jpeg, toBitmap:&rgba, rowBytes:4, bounds:CGRect(x:50,y:50,width:1,height:1),
                       format:.RGBA8, colorSpace:CGColorSpaceCreateDeviceRGB())
    #expect(rgba[0] > 200 && rgba[2] < 50)
    let context = Context(instructions:["测试"], history:[], view:image, region:region)
    let request = try DeepSeek(token:"unit-test").request(context)
    let body = try #require(request.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with:body) as? [String:Any])
    let messages = try #require(json["messages"] as? [[String:Any]])
    #expect((messages.last?["content"] as? [[String:Any]])?.count == 3)
    #expect(json["stream"] as? Bool == true)
    #expect(!String(decoding:body,as:UTF8.self).contains("unit-test"))
}

@MainActor @Test func injectedMouseAndKeyboardEvents() async throws {
    var events = [CGEvent]()
    let hands = KeyboardHands(bounds:CGRect(x:0,y:0,width:1200,height:900), validate:{}, send:{ events.append($0) })
    let p = Point(1000,1000)
    try await hands.perform(.move(p))
    #expect(events.last?.location == CGPoint(x:1199,y:899))
    try await hands.perform(.click(p))
    try await hands.perform(.double(p))
    #expect(events.last?.getIntegerValueField(.mouseEventClickState) == 2)
    try await hands.perform(.right(p))
    #expect(events.last?.type == .rightMouseUp)
    try await hands.perform(.scroll(p, 0, -200))
    #expect(events.last?.type == .scrollWheel)
    try await hands.perform(.key("cmd+shift+a"))
    #expect(events.last?.flags.contains([.maskCommand, .maskShift]) == true)
    #expect(throws: LoopError.self) { try KeyboardHands.chord("ctrl+invalid") }
    let text = String(repeating:"你好🌟",count:15)
    events.removeAll()
    try await hands.perform(.type(text))
    var output = ""
    for event in events where event.type == .keyDown {
        var buffer = [UInt16](repeating:0,count:32), size = 0
        event.keyboardGetUnicodeString(maxStringLength:32, actualStringLength:&size, unicodeString:&buffer)
        output += String(decoding:buffer.prefix(size),as:UTF16.self)
    }
    #expect(output == text)
}

@MainActor @Test func cancelledDragReleasesExactlyOnce() async throws {
    var events = [CGEvent]()
    let hands = KeyboardHands(bounds:CGRect(x:0,y:0,width:1200,height:900), validate:{}, send:{ events.append($0) })
    let drag = Task { try await hands.perform(.drag(Point(0,0),Point(1000,1000))) }
    while events.isEmpty { await Task.yield() }
    drag.cancel()
    hands.release()
    _ = await drag.result
    #expect(events.filter { $0.type == .leftMouseUp }.count == 1)
    #expect(events.last?.type == .leftMouseUp)
}

@Test func flashScreenshotUsesSourcePixels() throws {
    let grid = PixelGrid(width:960, height:410)
    let click = try Step.parse(#"{"op":"click","x":247,"y":263}"#,grid:grid)
    guard case .act(.click(let p)) = click else { Issue.record("没有收到点击"); return }
    #expect(grid.label(p) == "(247,263)")
    #expect(p.y == 643)
    #expect(throws: LoopError.self) { try Step.parse(#"{"op":"click","x":247,"y":410}"#,grid:grid) }
    let wide = PixelGrid(width:1440,height:900)
    let zoom = try Step.parse(#"{"op":"zoom","x":0,"y":0,"x2":1439,"y2":899}"#,grid:wide)
    #expect(zoom == .zoom(Region(Point(0,0),Point(1000,1000))))
}
