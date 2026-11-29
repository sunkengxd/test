import Foundation

/// Minimal Matroska/WebM reader for Telegram's video stickers: a single VP9 track, optionally
/// with an alpha channel stored as a second VP9 stream in each block's `BlockAdditional`.
public struct WebMDemuxer {
    public struct Frame: Sendable {
        public var timestamp: Double   // seconds
        public var data: Data
        public var alpha: Data?
    }

    public private(set) var frames: [Frame] = []
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var codecID = ""
    /// From the track's DefaultDuration, if present (seconds).
    public private(set) var defaultFrameDuration: Double?

    private var timecodeScale: Double = 1_000_000 // ns per tick
    private var videoTrack: UInt64?
    private var clusterTimecode: Int64 = 0

    // Element ids (with their length-marker bits, as they appear in the file).
    private enum ID {
        static let ebml: UInt32 = 0x1A45DFA3
        static let segment: UInt32 = 0x18538067
        static let info: UInt32 = 0x1549A966
        static let timecodeScale: UInt32 = 0x2AD7B1
        static let tracks: UInt32 = 0x1654AE6B
        static let trackEntry: UInt32 = 0xAE
        static let trackNumber: UInt32 = 0xD7
        static let trackType: UInt32 = 0x83
        static let codecID: UInt32 = 0x86
        static let defaultDuration: UInt32 = 0x23E383
        static let video: UInt32 = 0xE0
        static let pixelWidth: UInt32 = 0xB0
        static let pixelHeight: UInt32 = 0xBA
        static let cluster: UInt32 = 0x1F43B675
        static let timecode: UInt32 = 0xE7
        static let simpleBlock: UInt32 = 0xA3
        static let blockGroup: UInt32 = 0xA0
        static let block: UInt32 = 0xA1
        static let blockAdditions: UInt32 = 0x75A1
        static let blockMore: UInt32 = 0xA6
        static let blockAddID: UInt32 = 0xEE
        static let blockAdditional: UInt32 = 0xA5
    }

    public init?(data: Data) {
        let bytes = [UInt8](data)
        var reader = Reader(bytes: bytes)
        guard reader.peekID() == ID.ebml else { return nil }
        parse(&reader, end: bytes.count, trackContext: nil)
        guard !frames.isEmpty else { return nil }
        frames.sort { $0.timestamp < $1.timestamp }
    }

    /// Average spacing between frames, falling back to 30 fps.
    public var frameDuration: Double {
        if let defaultFrameDuration, defaultFrameDuration > 0 { return defaultFrameDuration }
        guard frames.count > 1, let first = frames.first, let last = frames.last, last.timestamp > first.timestamp else { return 1.0 / 30 }
        return (last.timestamp - first.timestamp) / Double(frames.count - 1)
    }

    // MARK: Parsing

    private final class TrackContext {
        var number: UInt64?
        var type: UInt64?
        var codec = ""
        var defaultDuration: UInt64?
        var width = 0
        var height = 0
    }

    private struct PendingBlock {
        var data: Data?
        var timestamp: Double = 0
        var alpha: Data?
        var addID: UInt64 = 1
    }

    private mutating func parse(_ reader: inout Reader, end: Int, trackContext: TrackContext?, pending: UnsafeMutablePointer<PendingBlock>? = nil) {
        while reader.position < end {
            guard let id = reader.readID(), let size = reader.readSize() else { return }
            let start = reader.position
            // Unknown sizes (live-style muxing) run to the end of the parent.
            let elementEnd = size < 0 ? end : min(start + size, end)

            switch id {
            case ID.ebml:
                break
            case ID.segment, ID.tracks, ID.info, ID.video:
                parse(&reader, end: elementEnd, trackContext: trackContext)
            case ID.cluster:
                clusterTimecode = 0
                parse(&reader, end: elementEnd, trackContext: nil)
            case ID.trackEntry:
                let context = TrackContext()
                parse(&reader, end: elementEnd, trackContext: context)
                // Type 1 = video.
                if videoTrack == nil, context.type == 1 || context.codec.hasPrefix("V_") {
                    videoTrack = context.number
                    codecID = context.codec
                    width = context.width
                    height = context.height
                    defaultFrameDuration = context.defaultDuration.map { Double($0) / 1_000_000_000 }
                }
            case ID.timecodeScale:
                timecodeScale = Double(reader.uint(at: start, length: elementEnd - start))
            case ID.trackNumber:
                trackContext?.number = reader.uint(at: start, length: elementEnd - start)
            case ID.trackType:
                trackContext?.type = reader.uint(at: start, length: elementEnd - start)
            case ID.codecID:
                trackContext?.codec = String(decoding: bytes(reader, start, elementEnd), as: UTF8.self)
            case ID.defaultDuration:
                trackContext?.defaultDuration = reader.uint(at: start, length: elementEnd - start)
            case ID.pixelWidth:
                trackContext?.width = Int(reader.uint(at: start, length: elementEnd - start))
            case ID.pixelHeight:
                trackContext?.height = Int(reader.uint(at: start, length: elementEnd - start))
            case ID.timecode:
                clusterTimecode = Int64(reader.uint(at: start, length: elementEnd - start))
            case ID.simpleBlock:
                if let (timestamp, payload) = parseBlock(reader, start, elementEnd) {
                    frames.append(Frame(timestamp: timestamp, data: payload, alpha: nil))
                }
            case ID.blockGroup:
                var group = PendingBlock()
                withUnsafeMutablePointer(to: &group) { pointer in
                    parse(&reader, end: elementEnd, trackContext: nil, pending: pointer)
                }
                if let data = group.data {
                    frames.append(Frame(timestamp: group.timestamp, data: data, alpha: group.alpha))
                }
            case ID.block:
                if let (timestamp, payload) = parseBlock(reader, start, elementEnd) {
                    pending?.pointee.data = payload
                    pending?.pointee.timestamp = timestamp
                }
            case ID.blockAdditions, ID.blockMore:
                if id == ID.blockMore { pending?.pointee.addID = 1 }
                parse(&reader, end: elementEnd, trackContext: nil, pending: pending)
            case ID.blockAddID:
                pending?.pointee.addID = reader.uint(at: start, length: elementEnd - start)
            case ID.blockAdditional:
                // BlockAddID 1 carries the VP9 alpha stream (WebM "AlphaMode").
                if pending?.pointee.addID == 1 { pending?.pointee.alpha = Data(bytes(reader, start, elementEnd)) }
            default:
                break
            }
            reader.position = elementEnd
        }
    }

    private func bytes(_ reader: Reader, _ start: Int, _ end: Int) -> ArraySlice<UInt8> {
        reader.bytes[start..<end]
    }

    /// Block layout: track number (vint), int16 relative timecode, flags, frame data.
    private func parseBlock(_ reader: Reader, _ start: Int, _ end: Int) -> (Double, Data)? {
        var blockReader = reader
        blockReader.position = start
        guard let track = blockReader.readVint(), track == (videoTrack ?? track),
              blockReader.position + 3 <= end else { return nil }
        let p = blockReader.position
        let relative = Int16(bitPattern: UInt16(reader.bytes[p]) << 8 | UInt16(reader.bytes[p + 1]))
        let flags = reader.bytes[p + 2]
        guard (flags >> 1) & 0x3 == 0 else { return nil } // laced blocks don't occur in stickers
        let timestamp = Double(clusterTimecode + Int64(relative)) * timecodeScale / 1_000_000_000
        return (timestamp, Data(reader.bytes[(p + 3)..<end]))
    }

    struct Reader {
        let bytes: [UInt8]
        var position = 0

        func peekID() -> UInt32? {
            var copy = self
            return copy.readID()
        }

        /// Element ids keep their marker bits.
        mutating func readID() -> UInt32? {
            guard position < bytes.count else { return nil }
            let first = bytes[position]
            let length = first.leadingZeroBitCount + 1
            guard length <= 4, position + length <= bytes.count else { return nil }
            var value: UInt32 = 0
            for index in 0..<length { value = value << 8 | UInt32(bytes[position + index]) }
            position += length
            return value
        }

        /// Element sizes drop their marker bit; all-ones means "unknown" (returned as -1).
        mutating func readSize() -> Int? {
            guard let (value, length) = readRawVint() else { return nil }
            let allOnes: UInt64 = (1 << (7 * UInt64(length))) - 1
            return value == allOnes ? -1 : Int(clamping: value)
        }

        mutating func readVint() -> UInt64? {
            readRawVint()?.0
        }

        private mutating func readRawVint() -> (UInt64, Int)? {
            guard position < bytes.count else { return nil }
            let first = bytes[position]
            let length = first.leadingZeroBitCount + 1
            guard length <= 8, position + length <= bytes.count else { return nil }
            var value = UInt64(first) & (0xFF >> UInt64(length))
            for index in 1..<length { value = value << 8 | UInt64(bytes[position + index]) }
            position += length
            return (value, length)
        }

        func uint(at start: Int, length: Int) -> UInt64 {
            guard length > 0, length <= 8, start + length <= bytes.count else { return 0 }
            var value: UInt64 = 0
            for index in 0..<length { value = value << 8 | UInt64(bytes[start + index]) }
            return value
        }
    }
}
