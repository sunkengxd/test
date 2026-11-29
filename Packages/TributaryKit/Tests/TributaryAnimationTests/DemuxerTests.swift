import Foundation
import Testing
@testable import TributaryAnimation

/// Builds EBML elements for test files.
private func element(_ id: [UInt8], _ payload: [UInt8]) -> [UInt8] {
    precondition(payload.count < 0x3FFF)
    let size: [UInt8] = payload.count < 0x7F
        ? [0x80 | UInt8(payload.count)]
        : [0x40 | UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
    return id + size + payload
}

private func element(_ id: [UInt8], children: [[UInt8]]) -> [UInt8] {
    element(id, children.flatMap { $0 })
}

private func block(track: UInt8, timecode: Int16, payload: [UInt8]) -> [UInt8] {
    let tc = UInt16(bitPattern: timecode)
    return [0x80 | track, UInt8(tc >> 8), UInt8(tc & 0xFF), 0x80] + payload
}

@Suite struct WebMDemuxerTests {
    @Test func readsTrackInfoFramesAndAlpha() throws {
        let header = element([0x1A, 0x45, 0xDF, 0xA3], children: [element([0x42, 0x82], Array("webm".utf8))])
        let info = element([0x15, 0x49, 0xA9, 0x66], children: [element([0x2A, 0xD7, 0xB1], [0x0F, 0x42, 0x40])]) // 1 ms
        let track = element([0xAE], children: [
            element([0xD7], [1]),
            element([0x83], [1]),
            element([0x86], Array("V_VP9".utf8)),
            element([0x23, 0xE3, 0x83], [0x01, 0xFC, 0xA0, 0x55]), // 33 333 333 ns
            element([0xE0], children: [element([0xB0], [0x02, 0x00]), element([0xBA], [0x01, 0x00])]),
        ])
        let tracks = element([0x16, 0x54, 0xAE, 0x6B], children: [track])
        let cluster = element([0x1F, 0x43, 0xB6, 0x75], children: [
            element([0xE7], [0]),
            element([0xA3], block(track: 1, timecode: 0, payload: [1, 2, 3])),
            element([0xA0], children: [
                element([0xA1], block(track: 1, timecode: 33, payload: [4, 5])),
                element([0x75, 0xA1], children: [
                    element([0xA6], children: [element([0xEE], [1]), element([0xA5], [9, 9])]),
                ]),
            ]),
        ])
        // Segment with "unknown" size, as streaming muxers write it.
        let segment: [UInt8] = [0x18, 0x53, 0x80, 0x67, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
            + info + tracks + cluster

        let demuxer = try #require(WebMDemuxer(data: Data(header + segment)))

        #expect(demuxer.codecID == "V_VP9")
        #expect(demuxer.width == 512 && demuxer.height == 256)
        #expect(demuxer.frames.count == 2)
        #expect(demuxer.frames[0].data == Data([1, 2, 3]))
        #expect(demuxer.frames[0].alpha == nil)
        #expect(demuxer.frames[1].data == Data([4, 5]))
        #expect(demuxer.frames[1].alpha == Data([9, 9]))
        #expect(abs(demuxer.frames[1].timestamp - 0.033) < 0.0001)
        #expect(abs(demuxer.frameDuration - 1.0 / 30) < 0.001)
    }

    @Test func rejectsNonEBMLData() {
        #expect(WebMDemuxer(data: Data([0x00, 0x01, 0x02])) == nil)
    }
}

@Suite struct GzipTests {
    @Test func inflatesGzipStreams() throws {
        let gzipped = Data([0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xFF, 0xAB, 0x56, 0x2A, 0x53, 0xB2, 0x52, 0x32, 0xD5, 0x33, 0xD5, 0x33, 0x52, 0xD2, 0x51, 0x4A, 0x2B, 0x52, 0xB2, 0x32, 0x33, 0xA8, 0x05, 0x00, 0x9A, 0x03, 0x68, 0x6C, 0x15, 0x00, 0x00, 0x00])
        let inflated = try #require(Gzip.inflate(gzipped))
        #expect(String(decoding: inflated, as: UTF8.self) == #"{"v":"5.5.2","fr":60}"#)
    }

    @Test func rejectsPlainData() {
        #expect(Gzip.inflate(Data("not gzip at all, really".utf8)) == nil)
    }
}
