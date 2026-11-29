#if TRIBUTARY_VPX
import Accelerate
import CVPXShim
import Foundation

/// Decodes Telegram video stickers: VP9 in WebM, with the alpha channel as a second VP9 stream.
public final class WebMFrameDecoder: FrameDecoder {
    private let frames: [WebMDemuxer.Frame]
    private let sourceWidth: Int
    private let sourceHeight: Int
    public let frameDuration: Double
    public var frameCount: Int { frames.count }

    private var color: OpaquePointer?
    private var alpha: OpaquePointer?
    private var nextIndex = 0
    /// Source-size BGRA scratch space, scaled into the canvas.
    private var scratch: [UInt8] = []

    public init?(data: Data) {
        guard let demuxer = WebMDemuxer(data: data), demuxer.codecID == "V_VP9" else { return nil }
        frames = demuxer.frames
        sourceWidth = demuxer.width
        sourceHeight = demuxer.height
        frameDuration = demuxer.frameDuration
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        reset()
        guard color != nil else { return nil }
    }

    deinit {
        tributary_vp9_destroy(color)
        tributary_vp9_destroy(alpha)
    }

    private func reset() {
        tributary_vp9_destroy(color)
        tributary_vp9_destroy(alpha)
        color = tributary_vp9_create()
        alpha = tributary_vp9_create()
        nextIndex = 0
    }

    public func render(frame index: Int, into canvas: FrameCanvas) -> Bool {
        let index = index % frames.count
        // VP9 frames depend on earlier ones: rewind to the keyframe at 0 when going backwards.
        if index < nextIndex { reset() }
        while nextIndex < index {
            _ = decode(frames[nextIndex])
            nextIndex += 1
        }
        guard decode(frames[index]) else { return false }
        nextIndex = index + 1
        return draw(into: canvas)
    }

    private func decode(_ frame: WebMDemuxer.Frame) -> Bool {
        guard let color else { return false }
        let ok = frame.data.withUnsafeBytes { tributary_vp9_decode(color, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) == 0 }
        if let alphaData = frame.alpha, let alpha {
            _ = alphaData.withUnsafeBytes { tributary_vp9_decode(alpha, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        }
        return ok
    }

    private static let conversion: vImage_YpCbCrToARGB = {
        var info = vImage_YpCbCrToARGB()
        var range = vImage_YpCbCrPixelRange(Yp_bias: 16, CbCr_bias: 128, YpRangeMax: 235, CbCrRangeMax: 240,
                                            YpMax: 235, YpMin: 16, CbCrMax: 240, CbCrMin: 16)
        vImageConvert_YpCbCrToARGB_GenerateConversion(
            kvImage_YpCbCrToARGBMatrix_ITU_R_601_4, &range, &info, kvImage420Yp8_Cb8_Cr8, kvImageARGB8888,
            vImage_Flags(kvImageNoFlags))
        return info
    }()

    private func draw(into canvas: FrameCanvas) -> Bool {
        guard let color else { return false }
        var frame = TributaryVP9Frame()
        guard tributary_vp9_frame(color, &frame) == 1,
              let yPlane = frame.planes.0, let uPlane = frame.planes.1, let vPlane = frame.planes.2
        else { return false }

        let width = Int(frame.width), height = Int(frame.height)
        let rowBytes = width * 4
        if scratch.count != rowBytes * height { scratch = [UInt8](repeating: 0, count: rowBytes * height) }
        let chromaWidth = (width + 1) >> Int(frame.chromaShiftX)
        let chromaHeight = (height + 1) >> Int(frame.chromaShiftY)

        return scratch.withUnsafeMutableBytes { scratchBytes -> Bool in
            var y = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: yPlane), height: vImagePixelCount(height),
                                  width: vImagePixelCount(width), rowBytes: Int(frame.strides.0))
            var cb = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: uPlane), height: vImagePixelCount(chromaHeight),
                                   width: vImagePixelCount(chromaWidth), rowBytes: Int(frame.strides.1))
            var cr = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: vPlane), height: vImagePixelCount(chromaHeight),
                                   width: vImagePixelCount(chromaWidth), rowBytes: Int(frame.strides.2))
            var bgra = vImage_Buffer(data: scratchBytes.baseAddress, height: vImagePixelCount(height),
                                     width: vImagePixelCount(width), rowBytes: rowBytes)
            var info = Self.conversion
            // ARGB → BGRA byte order, which is what the canvas (premultiplied-first, little-endian) expects.
            let permute: [UInt8] = [3, 2, 1, 0]
            guard vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(&y, &cb, &cr, &bgra, &info, permute, 255,
                                                          vImage_Flags(kvImageNoFlags)) == kvImageNoError
            else { return false }

            applyAlpha(to: scratchBytes, width: width, height: height, rowBytes: rowBytes)
            vImagePremultiplyData_RGBA8888(&bgra, &bgra, vImage_Flags(kvImageNoFlags))

            var destination = vImage_Buffer(data: canvas.data, height: vImagePixelCount(canvas.height),
                                            width: vImagePixelCount(canvas.width), rowBytes: canvas.bytesPerRow)
            if canvas.width == width && canvas.height == height {
                return vImageCopyBuffer(&bgra, &destination, 4, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
            return vImageScale_ARGB8888(&bgra, &destination, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError
        }
    }

    /// The alpha stream's luma plane is the alpha channel.
    private func applyAlpha(to buffer: UnsafeMutableRawBufferPointer, width: Int, height: Int, rowBytes: Int) {
        guard let alpha else { return }
        var alphaFrame = TributaryVP9Frame()
        guard tributary_vp9_frame(alpha, &alphaFrame) == 1, let plane = alphaFrame.planes.0,
              Int(alphaFrame.width) == width, Int(alphaFrame.height) == height else { return }
        let stride = Int(alphaFrame.strides.0)
        let pixels = buffer.bindMemory(to: UInt8.self)
        for row in 0..<height {
            let source = plane.advanced(by: row * stride)
            let rowStart = row * rowBytes
            for column in 0..<width {
                pixels[rowStart + column * 4 + 3] = source[column]
            }
        }
    }
}
#endif
