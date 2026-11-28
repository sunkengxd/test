import SwiftUI
import TributaryModel

/// Shows Telegram's blurred inline preview immediately, then cross-fades to the downloaded image.
public struct RemoteImage: View {
    private let file: FileRef?
    private let preview: Data?
    private let priority: MediaLoader.Priority
    private let maxPixelSize: CGFloat
    private let contentMode: ContentMode

    @Environment(\.mediaLoader) private var loader
    @State private var image: DecodedImage?

    public init(
        file: FileRef?, preview: Data?, priority: MediaLoader.Priority = .preview,
        maxPixelSize: CGFloat = 1400, contentMode: ContentMode = .fill
    ) {
        self.file = file
        self.preview = preview
        self.priority = priority
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
    }

    public var body: some View {
        Color.clear
            .overlay {
                ZStack {
                    if let preview, image == nil, let decoded = ImagePipeline.decodePreview(preview) {
                        decoded.image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                            .blur(radius: 14, opaque: true)
                            .transition(.opacity)
                    } else if image == nil {
                        Rectangle().fill(.quaternary).shimmering()
                    }
                    if let image {
                        image.image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                            .transition(.opacity.animation(.easeOut(duration: 0.25)))
                    }
                }
            }
            .clipped()
            .task(id: file?.id) {
                guard let file else { return }
                guard let url = await loader.url(for: file, priority: priority) else { return }
                let decoded = await ImagePipeline.decode(url: url, maxPixelSize: maxPixelSize)
                withAnimation(.easeOut(duration: 0.25)) { image = decoded }
            }
    }
}
