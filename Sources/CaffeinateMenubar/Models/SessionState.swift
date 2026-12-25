import Foundation

enum SessionState: Equatable {
    case idle
    case running(config: SessionConfig, startedAt: Date)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var runningConfig: SessionConfig? {
        if case .running(let config, _) = self { return config }
        return nil
    }

    /// Wall-clock seconds left, or nil when idle or without a time limit.
    func remainingSeconds(now: Date) -> Int? {
        guard case .running(let config, let startedAt) = self,
              let duration = config.durationSeconds else { return nil }
        return max(0, duration - Int(now.timeIntervalSince(startedAt)))
    }
}

enum SessionEndReason: Equatable {
    /// The time ran out, or the watched app quit.
    case finished
    case batteryLow(percent: Int)
    case unplugged
}

struct SessionEnd: Equatable {
    var config: SessionConfig
    var reason: SessionEndReason
}
