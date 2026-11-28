import AVFoundation
import CoreTransferable
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import TributaryModel
import UniformTypeIdentifiers

/// Turns picked photos, videos and files into temporary copies TDLib can upload.
enum AttachmentImport {
    static func fromPhotos(_ items: [PhotosPickerItem]) async throws -> [OutgoingAttachment] {
        var result: [OutgoingAttachment] = []
        for item in items {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }),
               let movie = try await item.loadTransferable(type: PickedMovie.self) {
                result.append(try await video(at: movie.url))
            } else if let data = try await item.loadTransferable(type: Data.self) {
                result.append(try photo(from: data))
            }
        }
        return result
    }

    static func fromFiles(_ urls: [URL]) throws -> [OutgoingAttachment] {
        try urls.map { url in
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let copy = try temporaryCopy(of: url)
            return OutgoingAttachment(url: copy, kind: .file(name: url.lastPathComponent), size: PixelSize(width: 0, height: 0))
        }
    }

    /// Re-encodes to JPEG (Telegram doesn't take HEIC), preserving orientation.
    private static func photo(from data: Data) throws -> OutgoingAttachment {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw DisplayableError("Couldn't read that image.") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw DisplayableError("Couldn't read that image.")
        }
        let url = temporaryURL(extension: "jpg")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DisplayableError("Couldn't prepare that image.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw DisplayableError("Couldn't prepare that image.") }
        return OutgoingAttachment(url: url, kind: .photo, size: PixelSize(width: image.width, height: image.height))
    }

    private static func video(at url: URL) async throws -> OutgoingAttachment {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        var size = PixelSize(width: 0, height: 0)
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            let rect = CGRect(origin: .zero, size: natural).applying(transform)
            size = PixelSize(width: Int(abs(rect.width)), height: Int(abs(rect.height)))
        }
        return OutgoingAttachment(url: url, kind: .video(duration: Int(duration.seconds.rounded())), size: size)
    }

    static func temporaryURL(extension ext: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "outgoing-\(UUID().uuidString).\(ext)")
    }

    static func temporaryCopy(of url: URL) throws -> URL {
        let copy = temporaryURL(extension: url.pathExtension.isEmpty ? "bin" : url.pathExtension)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }
}

/// Videos from the photo library arrive as files that must be copied before the picker cleans up.
private struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            PickedMovie(url: try AttachmentImport.temporaryCopy(of: received.file))
        }
    }
}
