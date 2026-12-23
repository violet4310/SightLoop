import ScreenCaptureKit
import CoreImage
import Foundation

// SCStream 在专用串行队列回调。锁只保护最新帧引用与错误，JPEG 编码绝不占用采集队列。
package final class ScreenEyes: NSObject, Eyes, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: (Scene, CVPixelBuffer)?
    private var failure: LoopError?
    private var sequence: UInt64 = 0
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "SightLoop.capture", qos: .userInteractive)
    private let displayID = CGMainDisplayID()
    package let bounds = CGDisplayBounds(CGMainDisplayID())
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    private let windowID: CGWindowID?

    package init(windowID: CGWindowID? = nil) {
        self.windowID = windowID
        super.init()
    }

    package func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw LoopError("无法获取主屏幕")
        }
        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        if let windowID {
            // 单窗口实测时从源头排除其余桌面，阴影不能参与坐标换算。
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw LoopError("选定的测试窗口已消失")
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
            config.ignoreShadowsSingleWindow = true
            config.shouldBeOpaque = true
        } else {
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        }
        config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 4
        config.showsCursor = true
        config.capturesAudio = false
        let capture = SCStream(filter: filter, configuration: config, delegate: self)
        stream = capture
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await capture.startCapture()
        for _ in 0..<100 {
            try Task.checkCancellation()
            if let error = lock.withLock({ failure }) { throw error }
            if lock.withLock({ buffer != nil }) { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw LoopError("等待画面超时，请检查屏幕录制权限并重启")
    }

    package func stop() async {
        if let stream {
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(self, type: .screen)
        }
        stream = nil
        lock.withLock { buffer = nil }
    }

    package func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.withLock { failure = LoopError("屏幕采集中断 · " + error.localizedDescription) }
    }

    package func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int else { return }
        if status == SCFrameStatus.idle.rawValue { return }
        guard status == SCFrameStatus.complete.rawValue else {
            if lock.withLock({ buffer != nil }) {
                lock.withLock { failure = LoopError("画面不可用，请检查屏幕状态") }
            }
            return
        }
        guard let image = sample.imageBuffer, let samples = Self.sample(image) else { return }
        sequence &+= 1
        lock.withLock { buffer = (Scene(sequence, samples), image) }
    }

    private static func sample(_ image: CVPixelBuffer) -> [UInt8]? {
        guard CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
        let stride = CVPixelBufferGetBytesPerRow(image)
        // 取稀疏亮度样本，避免每帧复制整张 Retina 位图。
        var values = [UInt8]()
        values.reserveCapacity(128 * 72)
        for row in 0..<72 {
            let y = (2 * row + 1) * h / 144
            for col in 0..<128 {
                let i = y * stride + 4 * ((2 * col + 1) * w / 256)
                let sum = Int(pixels[i]) + 2 * Int(pixels[i+1]) + Int(pixels[i+2])
                values.append(UInt8(sum / 4))
            }
        }
        return values
    }

    private func current() throws -> (Scene, CVPixelBuffer) {
        guard displayID == CGMainDisplayID(), bounds == CGDisplayBounds(displayID) else {
            throw LoopError("显示器布局已改变，请重新发起任务")
        }
        return try lock.withLock {
            if let failure { throw failure }
            guard let buffer else { throw LoopError("当前没有可用画面") }
            return buffer
        }
    }

    package func latest() throws -> Scene { try current().0 }

    package func snapshot(edge: Int, region: Region?) async throws -> Viewport {
        try Task.checkCancellation()
        let (scene, image) = try current()
        return try Self.render(scene, CIImage(cvPixelBuffer: image), edge: edge, region: region)
    }

    static func render(_ scene: Scene, _ image: CIImage, edge: Int, region: Region?) throws -> Viewport {
        func jpeg(_ source: CIImage, _ limit: Int) throws -> Picture {
            let size = source.extent
            let scale = min(1, CGFloat(limit) / max(size.width, size.height))
            let scaled = source.transformed(by: .init(translationX: -size.minX, y: -size.minY))
                .transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
            guard let data = renderer.jpegRepresentation(of: scaled,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.86])
            else { throw LoopError("画面编码失败") }
            return Picture(data, Int(scaled.extent.integral.width), Int(scaled.extent.integral.height))
        }
        let full = try jpeg(image, edge)
        let detail = try region.map { region in
            // Core Image 用左下角为原点，模型用左上角。
            let a = region.start.map(to: image.extent), b = region.end.map(to: image.extent)
            let rect = CGRect(x: a.x, y: image.extent.maxY - b.y - 1,
                              width: b.x - a.x + 1, height: b.y - a.y + 1)
            return try jpeg(image.cropped(to: rect.integral.intersection(image.extent)), 1600)
        }
        return Viewport(scene, full, detail)
    }
}
