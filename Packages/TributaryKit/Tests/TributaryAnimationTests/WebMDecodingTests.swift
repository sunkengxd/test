import Foundation
import Testing
@testable import TributaryAnimation

/// End-to-end: a real VP9 WebM with alpha (made with ffmpeg: a 512×512 test pattern, opaque on the
/// left half and alpha 64 on the right) goes through the demuxer, libvpx and the alpha merge.
@Suite struct WebMDecodingTests {
    private func fixture() throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "alpha-sticker", withExtension: "webm", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    @Test func demuxesEveryFrameWithItsAlphaStream() throws {
        let demuxer = try #require(WebMDemuxer(data: try fixture()))
        #expect(demuxer.codecID == "V_VP9")
        #expect(demuxer.width == 512 && demuxer.height == 512)
        #expect(demuxer.frames.count == 30)
        #expect(demuxer.frames.allSatisfy { $0.alpha != nil })
        #expect(abs(demuxer.frameDuration - 1.0 / 30) < 0.002)
    }

    @Test func decodesFramesWithTransparency() throws {
        let decoder = try #require(WebMFrameDecoder(data: try fixture()))
        let canvas = try #require(FrameCanvas(width: 512, height: 512))
        #expect(decoder.frameCount == 30)

        for index in [0, 1, 29, 3] { // forwards, to the end, then back (forces a rewind to the keyframe)
            #expect(decoder.render(frame: index, into: canvas))
        }

        // BGRA, alpha in byte 3.
        let pixels = canvas.data.assumingMemoryBound(to: UInt8.self)
        func alpha(x: Int, y: Int) -> UInt8 { pixels[y * canvas.bytesPerRow + x * 4 + 3] }
        #expect(alpha(x: 100, y: 100) == 255)
        #expect(abs(Int(alpha(x: 400, y: 100)) - 64) <= 2)
    }

    @Test func scalesIntoSmallerCanvases() throws {
        let decoder = try #require(WebMFrameDecoder(data: try fixture()))
        let canvas = try #require(FrameCanvas(width: 64, height: 64))
        #expect(decoder.render(frame: 0, into: canvas))
        #expect(canvas.makeImage()?.width == 64)
    }
}
