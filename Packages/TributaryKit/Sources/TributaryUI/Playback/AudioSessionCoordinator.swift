import AVFoundation
import Foundation

/// Configures and (de)activates the shared audio session off the main thread: activation can
/// block for a noticeable time, and iOS warns about doing it on the main thread.
///
/// Muted previews use `.ambient` so they never interrupt the user's music; playback with sound
/// switches to `.playback` and hands audio back to other apps when it stops.
enum AudioSessionCoordinator {
    private static let queue = DispatchQueue(label: "app.tributary.audio-session", qos: .userInitiated)

    static func prepareForSilentPreviews() {
        #if os(iOS)
        queue.async {
            let session = AVAudioSession.sharedInstance()
            guard session.category != .playback else { return }
            try? session.setCategory(.ambient, mode: .moviePlayback, options: [.mixWithOthers])
        }
        #endif
    }

    static func activateForSound(spokenAudio: Bool = false) {
        #if os(iOS)
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: spokenAudio ? .spokenAudio : .moviePlayback)
            try? session.setActive(true)
        }
        #endif
    }

    static func deactivate() {
        #if os(iOS)
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            try? session.setCategory(.ambient, mode: .moviePlayback, options: [.mixWithOthers])
        }
        #endif
    }
}
