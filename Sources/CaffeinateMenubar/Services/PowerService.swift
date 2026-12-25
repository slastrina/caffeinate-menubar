import Foundation
import IOKit.ps

/// Publishes the internal battery's state. `status` is nil on Macs without one.
@MainActor
final class PowerService: ObservableObject {
    @Published private(set) var status: PowerStatus?

    private let read: () -> PowerStatus?
    private var runLoopSource: CFRunLoopSource?

    init(read: @escaping () -> PowerStatus? = PowerService.readSystemPower) {
        self.read = read
        status = read()
    }

    func startObserving() {
        guard runLoopSource == nil else { return }
        // The service lives as long as the app, so an unretained pointer is safe.
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<PowerService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.refresh() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
    }

    func refresh() {
        let latest = read()
        if latest != status { status = latest }
    }

    nonisolated static func readSystemPower() -> PowerStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?
                    .takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let capacity = details[kIOPSMaxCapacityKey] as? Int, capacity > 0 else { continue }
            return PowerStatus(
                percent: Int((Double(current) / Double(capacity) * 100).rounded()),
                isOnBattery: details[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            )
        }
        return nil
    }
}
