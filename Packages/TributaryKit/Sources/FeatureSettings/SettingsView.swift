import SwiftUI
import TributaryDesignSystem
import TributaryUI

/// Playback and power-saving preferences. On iOS it's presented as a sheet; on macOS it's the
/// content of the Settings window.
public struct SettingsView: View {
    @Bindable private var policy: PlaybackPolicy
    private let accountSection: AnyView?

    public init(policy: PlaybackPolicy, accountSection: AnyView? = nil) {
        self.policy = policy
        self.accountSection = accountSection
    }

    public var body: some View {
        Form {
            Section {
                Toggle("Videos", isOn: $policy.autoplayVideos)
                Toggle("GIFs", isOn: $policy.autoplayGIFs)
                Toggle("Animated Stickers & Emoji", isOn: $policy.animateStickers)
            } header: {
                Text("Autoplay")
            } footer: {
                Text("Videos autoplay muted while they're on screen. Tap a video to play it with sound.")
            }

            Section {
                Toggle("Save Power on Battery", isOn: $policy.powerSavingEnabled.animation(.gentle))
                if policy.powerSavingEnabled {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Battery Below")
                            Spacer()
                            Text(thresholdLabel)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .contentTransition(.numericText(value: policy.batteryThreshold))
                                .animation(.snappy, value: policy.batteryThreshold)
                        }
                        Slider(value: $policy.batteryThreshold, in: 0.05...1, step: 0.05) {
                            Text("Battery threshold")
                        } minimumValueLabel: {
                            Image(systemName: "battery.25")
                        } maximumValueLabel: {
                            Image(systemName: "battery.100")
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    Toggle("Also in Low Power Mode", isOn: $policy.followSystemLowPowerMode)
                        .transition(.opacity)
                }
                if policy.powerSavingEnabled {
                    StatusRow(isSaving: policy.isSavingPower, power: policy.power)
                        .transition(.opacity)
                }
            } header: {
                Text("Power Saving")
            } footer: {
                Text("While unplugged and below the threshold, videos, GIFs, stickers and animated emoji stay still until you tap them.")
            }

            if let accountSection { accountSection }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    private var thresholdLabel: String {
        policy.batteryThreshold >= 1
            ? String(localized: "Always")
            : policy.batteryThreshold.formatted(.percent.precision(.fractionLength(0)))
    }
}

private struct StatusRow: View {
    let isSaving: Bool
    let power: PowerState

    var body: some View {
        Label {
            Text(isSaving ? "Saving power now" : "Not saving power right now")
        } icon: {
            Image(systemName: isSaving ? "leaf.fill" : "bolt.fill")
                .foregroundStyle(isSaving ? .green : .secondary)
                .contentTransition(.symbolEffect(.replace))
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .animation(.gentle, value: isSaving)
    }
}
