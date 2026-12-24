import AppKit
import ScreenCaptureKit
import VideoToolbox
import CoreMedia
import CoreVideo

let cb: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
    guard status == noErr, let sb = sampleBuffer, let ref = refcon else { return }
    Unmanaged<Encoder>.fromOpaque(ref).takeUnretainedValue().handle(sb)
}

final class Encoder: NSObject, SCStreamOutput {
    var session: VTCompressionSession?
    let writeLock = NSLock()
    var frames = -1
    var frameDuration = CMTime(value: 1, timescale: 30)
    var onKeyframe: (() -> Void)?

    init(width: Int, height: Int, fps: Int, bitrate: Int, codec: CMVideoCodecType) throws {
        super.init()
        var s: VTCompressionSession?
        let spec: [CFString: Any] = [:]
        let status = VTCompressionSessionCreate(allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height), codecType: codec, encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: cb, refcon: Unmanaged.passUnretained(self).toOpaque(), compressionSessionOut: &s)
        guard status == noErr, let session = s else { throw NSError(domain: "WarpMeshH264", code: Int(status), userInfo: nil) }
        self.session = session
        self.frameDuration = CMTime(value: 1, timescale: Int32(max(fps, 1)))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: max(fps * 2, 30) as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: codec == kCMVideoCodecType_HEVC ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_Main_AutoLevel)
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    func setBitrate(_ kbps: Int) {
        guard let session = session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: max(200, kbps) as CFNumber)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        if frames == -999 { FileHandle.standardError.write(Data("debug".utf8)) }
        guard type == .screen, sampleBuffer.isValid, let pixel = sampleBuffer.imageBuffer else { return }
        if frames < 0 && frames > -2 {
            let fmt = CVPixelBufferGetPixelFormatType(pixel)
            let pw = CVPixelBufferGetWidth(pixel); let ph = CVPixelBufferGetHeight(pixel)
            FileHandle.standardError.write(Data("[warpmesh-h264] pixel fmt=\(fmt) \(pw)x\(ph)\n".utf8))
            frames = -2
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard let session = session else { return }
        VTCompressionSessionEncodeFrame(session, imageBuffer: pixel, presentationTimeStamp: pts, duration: frameDuration, frameProperties: nil, infoFlagsOut: nil) { st, _, _ in
            if st != noErr { FileHandle.standardError.write(Data("[warpmesh-h264] encode error \(st)\n".utf8)) }
        }
    }

    func handle(_ sb: CMSampleBuffer) {
        guard let fd = CMSampleBufferGetFormatDescription(sb), let block = CMSampleBufferGetDataBuffer(sb) else { return }
        let keyframe: Bool
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[String: Any]], let first = attachments.first {
            keyframe = !(first[kCMSampleAttachmentKey_NotSync as String] as? Bool ?? false)
        } else { keyframe = true }

        var out = Data()
        func appendStartCode() { out.append(contentsOf: [0, 0, 0, 1]) }
        let codec = CMFormatDescriptionGetMediaSubType(fd)
        if keyframe {
            if codec == kCMVideoCodecType_HEVC {
                var count = 0
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
                for i in 0..<count {
                    var ptr: UnsafePointer<UInt8>?; var size = 0
                    if CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(fd, parameterSetIndex: i, parameterSetPointerOut: &ptr, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p = ptr {
                        appendStartCode(); out.append(p, count: size)
                    }
                }
            } else {
                var count = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
                for i in 0..<count {
                    var ptr: UnsafePointer<UInt8>?; var size = 0
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fd, parameterSetIndex: i, parameterSetPointerOut: &ptr, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let p = ptr {
                        appendStartCode(); out.append(p, count: size)
                    }
                }
            }
        }
        var length = 0
        var ptr: UnsafeMutablePointer<CChar>?
        CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr)
        guard let p = ptr else { return }
        let raw = UnsafeRawPointer(p)
        var offset = 0
        while offset + 4 <= length {
            let n = Int(raw.load(fromByteOffset: offset, as: UInt32.self).bigEndian)
            offset += 4
            if offset + n > length { break }
            if n > 0 {
                appendStartCode()
                out.append(raw.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: n)
            }
            offset += n
        }
        guard !out.isEmpty else { return }
        var header = [UInt8](repeating: 0, count: 5)
        let len = UInt32(out.count)
        header[0] = UInt8((len >> 24) & 0xff); header[1] = UInt8((len >> 16) & 0xff); header[2] = UInt8((len >> 8) & 0xff); header[3] = UInt8(len & 0xff)
        header[4] = keyframe ? 1 : 0
        writeLock.lock(); defer { writeLock.unlock() }
        let outHandle = FileHandle.standardOutput
        outHandle.write(Data(header)); outHandle.write(out)
        frames += 1
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(1)
}

var fps = 30
var width = 1440
var bitrate = 6_000_000
var codecName = "h264"
var args = Array(CommandLine.arguments.dropFirst())
while !args.isEmpty {
    let a = args.removeFirst()
    if a == "--fps", let v = args.first, let n = Int(v) { fps = min(max(n, 1), 60); args.removeFirst() }
    else if a == "--width", let v = args.first, let n = Int(v) { width = min(max(n, 320), 3840); args.removeFirst() }
    else if a == "--bitrate", let v = args.first, let n = Int(v) { bitrate = max(200_000, n); args.removeFirst() }
    else if a == "--codec", let v = args.first { codecName = v.lowercased(); args.removeFirst() }
}

Task {
    do {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { fail("no display available") }
        let rawHeight = Int(CGFloat(width) * CGFloat(display.height) / CGFloat(display.width))
        let height = (rawHeight / 16) * 16
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = width; cfg.height = height
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        cfg.queueDepth = 3
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        cfg.showsCursor = true
        cfg.capturesAudio = false
        let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
        let codec: CMVideoCodecType = codecName == "hevc" ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let encoder = try Encoder(width: width, height: height, fps: fps, bitrate: bitrate, codec: codec)
        try stream.addStreamOutput(encoder, type: .screen, sampleHandlerQueue: DispatchQueue(label: "capture.h264", qos: .userInteractive))
        try await stream.startCapture()
        FileHandle.standardError.write(Data("[warpmesh-h264] started codec=\(codecName) fps=\(fps) width=\(width) height=\(height) bitrate=\(bitrate)\n".utf8))
        activeStream = stream; activeEncoder = encoder
    } catch {
        fail("[warpmesh-h264] start failed: \(error.localizedDescription)")
    }
}
var activeStream: SCStream?
var activeEncoder: Encoder?
dispatchMain()
