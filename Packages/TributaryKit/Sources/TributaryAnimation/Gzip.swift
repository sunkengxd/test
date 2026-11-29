import Compression
import Foundation

/// Telegram's .tgs stickers are gzip-compressed Lottie JSON.
public enum Gzip {
    public static func inflate(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var index = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard index + 2 <= bytes.count else { return nil }
            index += 2 + (Int(bytes[index]) | Int(bytes[index + 1]) << 8)
        }
        if flags & 0x08 != 0 { skipZeroTerminated(bytes, &index) } // FNAME
        if flags & 0x10 != 0 { skipZeroTerminated(bytes, &index) } // FCOMMENT
        if flags & 0x02 != 0 { index += 2 }                        // FHCRC
        guard index < bytes.count - 8 else { return nil }

        // The trailer stores the uncompressed size (mod 2^32).
        let tail = bytes.count - 4
        let expected = Int(bytes[tail]) | Int(bytes[tail + 1]) << 8 | Int(bytes[tail + 2]) << 16 | Int(bytes[tail + 3]) << 24
        let capacity = max(expected, 1)
        var output = [UInt8](repeating: 0, count: capacity)
        let deflated = Array(bytes[index..<(bytes.count - 8)])
        // COMPRESSION_ZLIB is raw DEFLATE, which is exactly gzip's payload.
        let written = output.withUnsafeMutableBufferPointer { destination in
            deflated.withUnsafeBufferPointer { source in
                compression_decode_buffer(destination.baseAddress!, capacity, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(output.prefix(written)) : nil
    }

    private static func skipZeroTerminated(_ bytes: [UInt8], _ index: inout Int) {
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        index += 1
    }
}
