import Foundation
import Observation
import SwiftUI

/// Decides what may move on its own: videos, GIFs, animated stickers and emoji.
/// Combines the user's autoplay settings with Telegram-style power saving.
@MainActor
@Observable
public final class PlaybackPolicy {
    // Settings (persisted)
    public var autoplayVideos: Bool { didSet { store(autoplayVideos, .autoplayVideos) } }
    public var autoplayGIFs: Bool { didSet { store(autoplayGIFs, .autoplayGIFs) } }
    public var animateStickers: Bool { didSet { store(animateStickers, .animateStickers) } }
    /// Power saving: pause autoplay while unplugged and below `batteryThreshold`.
    public var powerSavingEnabled: Bool { didSet { store(powerSavingEnabled, .powerSaving) } }
    /// 0.05...1.0; 1.0 means "whenever unplugged".
    public var batteryThreshold: Double { didSet { store(batteryThreshold, .batteryThreshold) } }
    /// Also pause autoplay while the system's Low Power Mode is on.
    public var followSystemLowPowerMode: Bool { didSet { store(followSystemLowPowerMode, .followLowPowerMode) } }
    /// Feed videos share one mute switch: unmute once and the next videos play with sound too.
    public var videosMuted: Bool { didSet { store(videosMuted, .videosMuted) } }

    public private(set) var power: PowerState

    private let defaults: UserDefaults
    private let monitor = PowerMonitor()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: Key, _ fallback: Bool) -> Bool { defaults.object(forKey: key.rawValue) as? Bool ?? fallback }
        autoplayVideos = bool(.autoplayVideos, true)
        autoplayGIFs = bool(.autoplayGIFs, true)
        animateStickers = bool(.animateStickers, true)
        powerSavingEnabled = bool(.powerSaving, false)
        followSystemLowPowerMode = bool(.followLowPowerMode, true)
        videosMuted = bool(.videosMuted, true)
        batteryThreshold = defaults.object(forKey: Key.batteryThreshold.rawValue) as? Double ?? 0.2
        power = monitor.current
        monitor.onChange = { [weak self] state in self?.power = state }
    }

    /// True while power saving currently blocks autoplay.
    public var isSavingPower: Bool {
        guard powerSavingEnabled else { return false }
        if followSystemLowPowerMode, power.isLowPowerModeOn { return true }
        guard power.isOnBattery else { return false }
        guard let level = power.batteryLevel else { return batteryThreshold >= 1 }
        return batteryThreshold >= 1 || level < batteryThreshold
    }

    public var canAutoplayVideos: Bool { autoplayVideos && !isSavingPower }
    public var canAutoplayGIFs: Bool { autoplayGIFs && !isSavingPower }
    public var canAnimateStickers: Bool { animateStickers && !isSavingPower }

    private enum Key: String {
        case autoplayVideos = "playback.autoplayVideos"
        case autoplayGIFs = "playback.autoplayGIFs"
        case animateStickers = "playback.animateStickers"
        case powerSaving = "playback.powerSaving"
        case batteryThreshold = "playback.batteryThreshold"
        case followLowPowerMode = "playback.followLowPowerMode"
        case videosMuted = "playback.videosMuted"
    }

    private func store(_ value: Any, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }
}

public struct PowerState: Equatable, Sendable {
    public var isOnBattery: Bool
    /// 0...1, nil when unknown (e.g. a Mac without a battery).
    public var batteryLevel: Double?
    public var isLowPowerModeOn: Bool
}

public extension EnvironmentValues {
    /// Nil in previews: everything may autoplay.
    @Entry var playbackPolicy: PlaybackPolicy? = nil
}

public extension Optional where Wrapped == PlaybackPolicy {
    @MainActor var canAutoplayVideos: Bool { self?.canAutoplayVideos ?? true }
    @MainActor var canAutoplayGIFs: Bool { self?.canAutoplayGIFs ?? true }
    @MainActor var canAnimateStickers: Bool { self?.canAnimateStickers ?? true }
    @MainActor var videosMuted: Bool { self?.videosMuted ?? true }
    /// Reaction and sticker animations: off in power saving and under the system's Reduce Motion.
    @MainActor func animatesReactions(reduceMotion: Bool) -> Bool { canAnimateStickers && !reduceMotion }
}
