import Foundation
import QuartzCore
#if os(macOS)
import AppKit
#endif

/// One display link drives every visible animation, so a screen full of emoji costs a single
/// callback per frame, and nothing runs when nothing animated is on screen.
@MainActor
public final class AnimationClock: NSObject {
    public static let shared = AnimationClock()

    private var active: [ObjectIdentifier: SharedAnimation] = [:]
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?

    func register(_ view: AnimationLayerView, for animation: SharedAnimation) {
        animation.viewers.add(view)
        active[ObjectIdentifier(animation)] = animation
        animation.prefetch(after: animation.currentIndex)
        startIfNeeded()
    }

    func unregister(_ view: AnimationLayerView, from animation: SharedAnimation) {
        animation.viewers.remove(view)
        if animation.viewers.count == 0 {
            active[ObjectIdentifier(animation)] = nil
        }
        if active.isEmpty { stop() }
    }

    private func startIfNeeded() {
        guard link == nil else { return }
        #if os(iOS)
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        #else
        guard let link = NSScreen.main?.displayLink(target: self, selector: #selector(tick(_:))) else { return }
        #endif
        // Sticker sources are 30 or 60 fps; let the system pick within that range.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = nil
    }

    private func stop() {
        link?.invalidate()
        link = nil
        lastTimestamp = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let delta = lastTimestamp.map { min(now - $0, 0.1) } ?? 0
        lastTimestamp = now
        for animation in active.values {
            switch animation.advance(by: delta) {
            case .unchanged:
                break
            case .frame(let image):
                for view in animation.viewers.allObjects { view.display(image) }
            case .finished:
                for view in animation.viewers.allObjects { view.playbackFinished() }
            }
        }
    }
}
