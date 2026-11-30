import SwiftUI
import TributaryModel

/// Where each media tile is on screen, so the viewer can fly an image out of its tile and back
/// into it, and which tile the viewer is showing (that tile is hidden while the viewer is up, so
/// the image looks like it physically moves).
@MainActor
@Observable
public final class MediaTransitionRegistry {
    public static let shared = MediaTransitionRegistry()

    /// The tile currently "lifted" into the viewer.
    public internal(set) var hiddenID: Int64?

    /// Window coordinates, updated as tiles move. Not observed: it changes on every scroll step.
    @ObservationIgnored private var frames: [Int64: CGRect] = [:]

    func report(_ frame: CGRect, for id: Int64) {
        frames[id] = frame
    }

    func forget(_ id: Int64) {
        frames[id] = nil
    }

    /// The tile's frame, if it's (at least partly) on screen.
    func frame(for id: Int64) -> CGRect? {
        frames[id]
    }
}

extension View {
    /// Marks a tile as a source the media viewer flies out of and back into.
    func mediaTransitionSource(id: Int64) -> some View {
        modifier(MediaTransitionSource(id: id))
    }
}

private struct MediaTransitionSource: ViewModifier {
    let id: Int64

    func body(content: Content) -> some View {
        let registry = MediaTransitionRegistry.shared
        content
            .opacity(registry.hiddenID == id ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                registry.report(frame, for: id)
            }
            .onDisappear { registry.forget(id) }
    }
}

/// Hands a playing inline video's controller to the viewer, so full screen continues the same
/// player (same position, no reload) and the feed picks it back up when the viewer closes.
@MainActor
final class VideoHandoff {
    static let shared = VideoHandoff()
    private var controllers: [Int64: InlineVideoController] = [:]

    func offer(_ controller: InlineVideoController, for mediaID: Int64) {
        controllers[mediaID] = controller
    }

    func take(_ mediaID: Int64) -> InlineVideoController? {
        controllers.removeValue(forKey: mediaID)
    }
}
