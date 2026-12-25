import Foundation

struct PowerStatus: Equatable {
    var percent: Int
    var isOnBattery: Bool
}

/// When to end a session to save the battery.
enum BatteryCutoff: String, CaseIterable, Identifiable {
    case never
    case tenPercent
    case twentyPercent
    case thirtyPercent
    case fiftyPercent
    case unplugged

    static let defaultsKey = "battery.cutoff"
    static let defaultValue: BatteryCutoff = .twentyPercent

    var id: Self { self }

    var threshold: Int? {
        switch self {
        case .never, .unplugged: return nil
        case .tenPercent:        return 10
        case .twentyPercent:     return 20
        case .thirtyPercent:     return 30
        case .fiftyPercent:      return 50
        }
    }

    var label: String {
        switch self {
        case .never:     return "Never"
        case .unplugged: return "When unplugged"
        default:         return "At \(threshold ?? 0)% or less"
        }
    }

    /// True when the charge alone means a session shouldn't run. Charging
    /// Macs are never cut off.
    func isBatteryTooLow(_ power: PowerStatus) -> Bool {
        guard let threshold, power.isOnBattery else { return false }
        return power.percent <= threshold
    }

    static func current(in defaults: UserDefaults) -> BatteryCutoff {
        defaults.string(forKey: defaultsKey).flatMap(BatteryCutoff.init) ?? defaultValue
    }
}
