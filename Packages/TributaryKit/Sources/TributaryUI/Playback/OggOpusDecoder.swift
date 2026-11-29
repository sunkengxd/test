import AVFoundation
import Foundation

/// Telegram voice messages are Opus in an Ogg container. AVFoundation can decode Opus but can't
/// read Ogg, so this demuxes the Ogg pages, feeds the Opus packets to AVAudioConverter and writes
/// the PCM result to a CAF file that AVAudioPlayer can play.
enum OggOpusDecoder {
    enum Failure: Error {
        case notOggOpus
        case decoderUnavailable
    }

    /// Decodes `source` (once; results are cached next to the TDLib file in the temp directory).
    static func decodedFile(for source: URL, cacheKey: String) async throws -> URL {
        // The key is persistent (a remote file id), so the decoded copy stays valid across launches.
        // FNV-1a: stable across launches (unlike `hashValue`), safe as a file name.
        let hash = cacheKey.utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        let destination = FileManager.default.temporaryDirectory.appending(path: "voice-\(String(hash, radix: 16)).caf")
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) { return destination }
        try await Task.detached(priority: .userInitiated) {
            try decode(source: source, destination: destination)
        }.value
        return destination
    }

    private static func decode(source: URL, destination: URL) throws {
        let data = try Data(contentsOf: source)
        let packets = try OggReader.packets(in: data)
        guard packets.count > 2, packets[0].starts(with: Array("OpusHead".utf8)) else { throw Failure.notOggOpus }

        let head = packets[0]
        let channels = AVAudioChannelCount(head[9])
        let preSkip = Int(head[10]) | Int(head[11]) << 8
        let audioPackets = Array(packets.dropFirst(2)) // skip OpusHead and OpusTags

        var description = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: channels, mBitsPerChannel: 0, mReserved: 0
        )
        guard
            let inputFormat = AVAudioFormat(streamDescription: &description),
            let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: channels, interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw Failure.decoderUnavailable }

        try? FileManager.default.removeItem(at: destination)
        let output = try AVAudioFile(forWriting: destination, settings: outputFormat.settings,
                                     commonFormat: .pcmFormatFloat32, interleaved: false)

        let maxPacketSize = audioPackets.map(\.count).max() ?? 1
        var nextPacket = 0
        var framesToSkip = preSkip

        while true {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 960 * 6) else { break }
            var conversionError: NSError?
            let status = converter.convert(to: pcm, error: &conversionError) { _, inputStatus in
                guard nextPacket < audioPackets.count else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let packet = audioPackets[nextPacket]
                nextPacket += 1
                let buffer = AVAudioCompressedBuffer(format: inputFormat, packetCapacity: 1, maximumPacketSize: maxPacketSize)
                packet.withUnsafeBytes { bytes in
                    buffer.data.copyMemory(from: bytes.baseAddress!, byteCount: packet.count)
                }
                buffer.packetDescriptions?.pointee = AudioStreamPacketDescription(
                    mStartOffset: 0, mVariableFramesInPacket: UInt32(OpusPacket.frameCount(packet)),
                    mDataByteSize: UInt32(packet.count))
                buffer.packetCount = 1
                buffer.byteLength = UInt32(packet.count)
                inputStatus.pointee = .haveData
                return buffer
            }
            if let conversionError { throw conversionError }

            if pcm.frameLength > 0 {
                // Drop the encoder's priming samples ("pre-skip") from the start.
                if framesToSkip > 0 {
                    let skip = min(framesToSkip, Int(pcm.frameLength))
                    framesToSkip -= skip
                    if skip < Int(pcm.frameLength), let trimmed = pcm.dropping(frames: skip) {
                        try output.write(from: trimmed)
                    }
                } else {
                    try output.write(from: pcm)
                }
            }
            if status == .endOfStream || status == .error { break }
        }
    }
}

private extension AVAudioPCMBuffer {
    func dropping(frames: Int) -> AVAudioPCMBuffer? {
        let remaining = AVAudioFrameCount(Int(frameLength) - frames)
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: remaining),
              let source = floatChannelData, let target = copy.floatChannelData else { return nil }
        for channel in 0..<Int(format.channelCount) {
            target[channel].update(from: source[channel].advanced(by: frames), count: Int(remaining))
        }
        copy.frameLength = remaining
        return copy
    }
}

/// Minimal Ogg page parser: reassembles packets from lacing values.
enum OggReader {
    static func packets(in data: Data) throws -> [[UInt8]] {
        let bytes = [UInt8](data)
        var packets: [[UInt8]] = []
        var current: [UInt8] = []
        var position = 0

        while position + 27 <= bytes.count {
            guard bytes[position..<position + 4].elementsEqual("OggS".utf8) else { throw OggOpusDecoder.Failure.notOggOpus }
            let segmentCount = Int(bytes[position + 26])
            let tableStart = position + 27
            guard tableStart + segmentCount <= bytes.count else { break }
            let lacing = bytes[tableStart..<tableStart + segmentCount]
            var cursor = tableStart + segmentCount

            for length in lacing {
                let end = min(cursor + Int(length), bytes.count)
                current.append(contentsOf: bytes[cursor..<end])
                cursor = end
                if length < 255 {
                    packets.append(current)
                    current = []
                }
            }
            position = cursor
        }
        return packets
    }
}

/// Reads the Opus TOC byte to find how many 48 kHz samples a packet holds (RFC 6716 §3.1).
enum OpusPacket {
    static func frameCount(_ packet: [UInt8]) -> Int {
        guard let toc = packet.first else { return 0 }
        let config = Int(toc >> 3)
        let samplesPerFrame: Int
        switch config {
        case 0...11: samplesPerFrame = [480, 960, 1920, 2880][config % 4]   // SILK 10/20/40/60 ms
        case 12...15: samplesPerFrame = [480, 960][config % 2]             // Hybrid 10/20 ms
        default: samplesPerFrame = [120, 240, 480, 960][config % 4]        // CELT 2.5/5/10/20 ms
        }
        let frames: Int
        switch toc & 0x3 {
        case 0: frames = 1
        case 1, 2: frames = 2
        default: frames = packet.count > 1 ? Int(packet[1] & 0x3F) : 1
        }
        return samplesPerFrame * frames
    }
}
