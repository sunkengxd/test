import Compression
import Lottie
import SwiftUI
import TributaryModel

/// Stickers and custom emoji. Lottie (.tgs) stickers animate when the playback policy allows,
/// otherwise (and for WebM stickers, which AVFoundation can't decode) the still image is shown.
public struct StickerView: View {
    private let sticker: StickerMedia
    private let loops: Bool

    @Environment(\.mediaLoader) private var loader
    @Environment(\.playbackPolicy) private var policy
    @State private var animation: LottieAnimation?

    public init(sticker: StickerMedia, loops: Bool = true) {
        self.sticker = sticker
        self.loops = loops
    }

    private var lottieFile: FileRef? {
        if case .lottie(let file) = sticker.animation { file } else { nil }
    }

    public var body: some View {
        ZStack {
            if let animation {
                LottieView(animation: animation)
                    .playbackMode(policy.canAnimateStickers
                                  ? .playing(.fromProgress(0, toProgress: 1, loopMode: loops ? .loop : .playOnce))
                                  : .paused(at: .progress(0)))
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else if let still = sticker.still {
                RemoteImage(file: still, preview: nil, priority: .preview, maxPixelSize: 512, contentMode: .fit)
            } else {
                Text(sticker.emoji).font(.system(size: 64))
            }
        }
        .accessibilityLabel("\(sticker.emoji) sticker")
        .task(id: lottieFile?.id) {
            guard let lottieFile, let url = await loader.url(for: lottieFile, priority: .preview) else { return }
            let decoded = await Task.detached(priority: .utility) { () -> LottieAnimation? in
                guard let gzipped = try? Data(contentsOf: url), let json = Gzip.inflate(gzipped) else { return nil }
                return try? LottieAnimation.from(data: json)
            }.value
            withAnimation(.easeOut(duration: 0.2)) { animation = decoded }
        }
    }
}

/// Telegram's .tgs files are gzip-compressed Lottie JSON.
enum Gzip {
    static func inflate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var index = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + (Int(bytes[index]) | Int(bytes[index + 1]) << 8)
        }
        if flags & 0x08 != 0 { while index < bytes.count, bytes[index] != 0 { index += 1 }; index += 1 } // FNAME
        if flags & 0x10 != 0 { while index < bytes.count, bytes[index] != 0 { index += 1 }; index += 1 } // FCOMMENT
        if flags & 0x02 != 0 { index += 2 } // FHCRC
        guard index < bytes.count - 8 else { return nil }

        // The trailer stores the uncompressed size (mod 2^32).
        let tail = bytes.count - 4
        let expected = Int(bytes[tail]) | Int(bytes[tail + 1]) << 8 | Int(bytes[tail + 2]) << 16 | Int(bytes[tail + 3]) << 24
        let capacity = max(expected, 1)
        var output = [UInt8](repeating: 0, count: capacity)
        let deflated = Array(bytes[index..<(bytes.count - 8)])
        let written = output.withUnsafeMutableBufferPointer { destination in
            deflated.withUnsafeBufferPointer { source in
                compression_decode_buffer(destination.baseAddress!, capacity, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(output.prefix(written)) : nil
    }
}
