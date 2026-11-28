import Foundation
#if os(iOS)
import UIKit
#elseif os(macOS)
import IOKit.ps
#endif

/// Watches battery level, charging state and Low Power Mode.
@MainActor
final class PowerMonitor {
    var onChange: ((PowerState) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?

    init() {
        let center = NotificationCenter.default
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
        observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: refresh))
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        observers.append(center.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main, using: refresh))
        observers.append(center.addObserver(forName: UIDevice.batteryStateDidChangeNotification, object: nil, queue: .main, using: refresh))
        #elseif os(macOS)
        // IOKit's run-loop source is C-callback based; polling once a minute is plenty for a threshold.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
        #endif
    }

    private func publish() { onChange?(current) }

    var current: PowerState {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        #if os(iOS)
        let device = UIDevice.current
        let level = device.batteryLevel
        return PowerState(
            isOnBattery: device.batteryState == .unplugged,
            batteryLevel: level < 0 ? nil : Double(level),
            isLowPowerModeOn: lowPower
        )
        #elseif os(macOS)
        guard
            let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return PowerState(isOnBattery: false, batteryLevel: nil, isLowPowerModeOn: lowPower) }

        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
            else { continue }
            let capacity = description[kIOPSCurrentCapacityKey] as? Double ?? 0
            let maximum = description[kIOPSMaxCapacityKey] as? Double ?? 100
            let onBattery = description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            return PowerState(isOnBattery: onBattery, batteryLevel: maximum > 0 ? capacity / maximum : nil, isLowPowerModeOn: lowPower)
        }
        return PowerState(isOnBattery: false, batteryLevel: nil, isLowPowerModeOn: lowPower)
        #else
        return PowerState(isOnBattery: false, batteryLevel: nil, isLowPowerModeOn: lowPower)
        #endif
    }
}
