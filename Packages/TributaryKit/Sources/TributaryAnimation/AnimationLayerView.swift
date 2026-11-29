import CoreGraphics
import QuartzCore
#if os(iOS)
import UIKit
public typealias PlatformView = UIView
#else
import AppKit
public typealias PlatformView = NSView
#endif

/// Shows a `SharedAnimation` by swapping its layer's contents; no SwiftUI re-render per frame.
/// Joins the shared clock only while it's in a window and allowed to play.
open class AnimationLayerView: PlatformView {
    public final var animation: SharedAnimation? {
        didSet {
            guard animation !== oldValue else { return }
            if let oldValue, isRegistered { AnimationClock.shared.unregister(self, from: oldValue) }
            isRegistered = false
            showCurrentFrame()
            updateRegistration()
        }
    }

    /// Called once when a one-shot animation reaches its last frame.
    public var onFinished: (() -> Void)?

    /// When false the view shows the first frame only (power saving, autoplay off).
    public final var isPlaying = true {
        didSet { if isPlaying != oldValue { showCurrentFrame(); updateRegistration() } }
    }

    private var isRegistered = false

    /// `layer` is optional on NSView and not on UIView; this reads the same on both.
    private var backingLayer: CALayer? { layer }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        backgroundColor = .clear
        #endif
        backingLayer?.contentsGravity = .resizeAspect
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    #if os(iOS)
    open override func didMoveToWindow() {
        super.didMoveToWindow()
        updateRegistration()
    }
    #else
    open override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateRegistration()
    }
    open override var isFlipped: Bool { true }
    #endif

    func playbackFinished() {
        if let animation, isRegistered {
            AnimationClock.shared.unregister(self, from: animation)
            isRegistered = false
        }
        let callback = onFinished
        onFinished = nil
        callback?()
    }

    func display(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backingLayer?.contents = image
        CATransaction.commit()
    }

    private func showCurrentFrame() {
        guard let animation else {
            backingLayer?.contents = nil
            return
        }
        if let image = isPlaying ? animation.currentImage : animation.firstFrame { display(image) }
    }

    private func updateRegistration() {
        guard let animation else { return }
        if !animation.loops, animation.frameCount <= 1, isPlaying, window != nil, onFinished != nil {
            // A one-frame one-shot never runs on the clock, which is what reports completion:
            // it's finished as soon as it's shown. (Deferred: this runs inside view updates.)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.animation === animation else { return }
                self.playbackFinished()
            }
            return
        }
        let shouldRun = isPlaying && window != nil && animation.frameCount > 1
        if shouldRun, !isRegistered {
            AnimationClock.shared.register(self, for: animation)
            isRegistered = true
        } else if !shouldRun, isRegistered {
            AnimationClock.shared.unregister(self, from: animation)
            isRegistered = false
        }
    }
}
