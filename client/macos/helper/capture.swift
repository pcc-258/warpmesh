import AppKit
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import QuartzCore

final class CaptureOutput: NSObject, SCStreamOutput {
    let context = CIContext(options: [.useSoftwareRenderer: false])
    let writeLock = NSLock()
    var quality: Double
    var scale: Double = 1.0
    var targetFPS: Double = 30
    var lastEmit: CFTimeInterval = 0
    var frames = 0
    let rawMode: Bool

    init(quality: Double, rawMode: Bool = false) { self.quality = quality; self.rawMode = rawMode }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let pixelBuffer = sampleBuffer.imageBuffer else { return }
        if rawMode {
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
            var packed = Data(count: w * h * 4)
            packed.withUnsafeMutableBytes { (dstRaw: UnsafeMutableRawBufferPointer) in
                guard let dst = dstRaw.baseAddress else { return }
                for y in 0..<h {
                    memcpy(dst.advanced(by: y * w * 4), base.advanced(by: y * rowBytes), w * 4)
                }
            }
            writeLock.lock(); defer { writeLock.unlock() }
            var length = UInt32(w * h * 4).bigEndian
            let out = FileHandle.standardOutput
            out.write(Data(bytes: &length, count: 4))
            out.write(packed)
            frames += 1
            return
        }
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        let now = CACurrentMediaTime()
        writeLock.lock()
        let q = quality
        let s = scale
        let cap = targetFPS
        if cap > 0 && lastEmit > 0 && now - lastEmit < (1.0 / cap) - 0.004 {
            writeLock.unlock()
            return
        }
        lastEmit = now
        writeLock.unlock()
        let output = s < 0.995 ? ci.transformed(by: CGAffineTransform(scaleX: s, y: s)) : ci
        guard let cg = context.createCGImage(output, from: output.extent) else { return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: q]
        CGImageDestinationAddImage(dest, cg, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return }
        writeLock.lock()
        defer { writeLock.unlock() }
        var length = UInt32(data.length).bigEndian
        let out = FileHandle.standardOutput
        out.write(Data(bytes: &length, count: 4))
        out.write(data as Data)
        frames += 1
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var fps = 30
var width = 1440
var quality = 0.72
var initialScale = 1.0
var outputFormat = "jpeg"
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    if a == "--fps", let v = args.first, let n = Int(v) { fps = max(1, min(60, n)); args.removeFirst() }
    else if a == "--width", let v = args.first, let n = Int(v) { width = max(320, min(3840, n)); args.removeFirst() }
    else if a == "--quality", let v = args.first, let d = Double(v) { quality = max(0.2, min(0.95, d)); args.removeFirst() }
    else if a == "--scale", let v = args.first, let d = Double(v) { initialScale = max(0.2, min(1.0, d)); args.removeFirst() }
    else if a == "--format", let v = args.first { outputFormat = v.lowercased(); args.removeFirst() }
}

let cap = CaptureOutput(quality: quality, rawMode: outputFormat == "raw")
cap.scale = initialScale
cap.targetFPS = Double(fps)

// stdin control: "quality 0.6", "fps 15" (fps is applied by dropping? capture stream only supports static; quality applies live)
let controlQueue = DispatchQueue(label: "capture.control", qos: .utility)
controlQueue.async {
    while let line = readLine() {
        let parts = line.split(separator: " ")
        if parts.count == 2, parts[0] == "quality", let value = Double(parts[1]) {
            cap.writeLock.lock(); cap.quality = max(0.2, min(0.95, value)); cap.writeLock.unlock()
        } else if parts.count == 2, parts[0] == "scale", let value = Double(parts[1]) {
            cap.writeLock.lock(); cap.scale = max(0.2, min(1.0, value)); cap.writeLock.unlock()
        } else if parts.count == 2, parts[0] == "fps", let value = Double(parts[1]) {
            cap.writeLock.lock(); cap.targetFPS = max(1, min(60, value)); cap.writeLock.unlock()
        }
    }
}

Task {
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { fail("no display available") }
        var height = Int(CGFloat(width) * CGFloat(display.height) / CGFloat(display.width))
        if outputFormat == "raw" {
            width = (width / 16) * 16
            height = (height / 16) * 16
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.capturesAudio = false
        let stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(cap, type: .screen, sampleHandlerQueue: DispatchQueue(label: "capture.frames", qos: .userInteractive))
        try await stream.startCapture()
        FileHandle.standardError.write(Data("[warpmesh-capture] started fps=\(fps) width=\(width) height=\(height) quality=\(quality)\n".utf8))
        activeStream = stream
    } catch {
        fail("[warpmesh-capture] start failed: \(error.localizedDescription)")
    }
}
var activeStream: SCStream?
dispatchMain()
