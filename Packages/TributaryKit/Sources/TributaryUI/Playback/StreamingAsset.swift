import AVFoundation
import TributaryModel
import UniformTypeIdentifiers

/// Builds AVAssets for TDLib files. Fully downloaded files play straight from disk; anything else
/// is streamed through a custom URL scheme whose byte ranges are fetched from TDLib on demand,
/// so playback starts after the first few hundred kilobytes, like in Telegram.
enum StreamingAsset {
    static let scheme = "tdstream"

    /// Keep the returned loader alive for as long as the asset is in use.
    static func make(file: FileRef, mimeType: String, loader: MediaLoader) -> (AVURLAsset, TDLibResourceLoader?) {
        if let path = file.localPath, FileManager.default.fileExists(atPath: path) {
            return (AVURLAsset(url: URL(filePath: path)), nil)
        }
        let url = URL(string: "\(scheme)://file/\(file.id).mp4")!
        let asset = AVURLAsset(url: url)
        let delegate = TDLibResourceLoader(file: file, mimeType: mimeType, loader: loader)
        asset.resourceLoader.setDelegate(delegate, queue: TDLibResourceLoader.queue)
        return (asset, delegate)
    }
}

final class TDLibResourceLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    static let queue = DispatchQueue(label: "app.tributary.streaming", qos: .userInitiated)
    // Small chunks so the first frame can render as soon as possible.
    private static let chunkSize: Int64 = 128 * 1024

    private let file: FileRef
    private let contentType: String
    private let loader: MediaLoader
    private let lock = NSLock()
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(file: FileRef, mimeType: String, loader: MediaLoader) {
        self.file = file
        self.contentType = UTType(mimeType: mimeType)?.identifier ?? UTType.mpeg4Movie.identifier
        self.loader = loader
    }

    deinit {
        lock.withLock { tasks.values.forEach { $0.cancel() } }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let key = ObjectIdentifier(request)
        let task = Task { [weak self] in
            await self?.serve(request)
            _ = self?.lock.withLock { self?.tasks.removeValue(forKey: key) }
        }
        lock.withLock { tasks[key] = task }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        let task = lock.withLock { tasks.removeValue(forKey: ObjectIdentifier(request)) }
        task?.cancel()
    }

    private func serve(_ request: AVAssetResourceLoadingRequest) async {
        if let info = request.contentInformationRequest {
            info.contentType = contentType
            info.contentLength = file.size
            info.isByteRangeAccessSupported = true
        }
        guard let dataRequest = request.dataRequest else {
            request.finishLoading()
            return
        }

        var offset = dataRequest.currentOffset > 0 ? dataRequest.currentOffset : dataRequest.requestedOffset
        let end = dataRequest.requestsAllDataToEndOfResource
            ? file.size
            : min(file.size, dataRequest.requestedOffset + Int64(dataRequest.requestedLength))

        while offset < end {
            if Task.isCancelled || request.isCancelled { return }
            let length = min(Self.chunkSize, end - offset)
            guard let data = await loader.readRange(file, offset, length), !data.isEmpty else {
                request.finishLoading(with: URLError(.cannotLoadFromNetwork))
                return
            }
            dataRequest.respond(with: data)
            offset += Int64(data.count)
        }
        request.finishLoading()
    }
}
