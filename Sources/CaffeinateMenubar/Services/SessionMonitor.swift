import AppKit
import Combine

/// Watches a running session: ends it at its wall-clock deadline, applies the
/// battery cutoff, and announces when it is about to finish.
@MainActor
final class SessionMonitor {
    static let warningSeconds = 5 * 60

    /// Fires once each time a session's remaining time drops to `warningSeconds`.
    let isEndingSoon = PassthroughSubject<Void, Never>()

    private let controller: CaffeinateController
    private let power: PowerService
    private let defaults: UserDefaults
    private let usesTimer: Bool
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    private var sessionStart: Date?
    private var warningArmed = false
    private var hasBeenOnAC = false

    init(
        controller: CaffeinateController,
        power: PowerService,
        defaults: UserDefaults = .standard,
        usesTimer: Bool = true
    ) {
        self.controller = controller
        self.power = power
        self.defaults = defaults
        self.usesTimer = usesTimer

        controller.$state
            .map(\.isRunning)
            .removeDuplicates()
            .sink { [weak self] running in
                MainActor.assumeIsolated { self?.setTimerRunning(running) }
            }
            .store(in: &cancellables)

        // Don't wait for the next timer tick after the Mac has been asleep.
        NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            .store(in: &cancellables)
    }

    func tick(now: Date = Date()) {
        guard case .running(_, let startedAt) = controller.state else {
            sessionStart = nil
            return
        }
        if sessionStart != startedAt {
            sessionStart = startedAt
            warningArmed = false
            hasBeenOnAC = false
        }

        controller.endIfExpired(now: now)
        guard controller.state.isRunning else { return }

        checkBattery()
        guard controller.state.isRunning else { return }

        guard let remaining = controller.state.remainingSeconds(now: now) else { return }
        if remaining > Self.warningSeconds {
            warningArmed = true
        } else if warningArmed {
            warningArmed = false
            isEndingSoon.send()
        }
    }

    private func checkBattery() {
        power.refresh()
        guard let status = power.status else { return }
        let cutoff = BatteryCutoff.current(in: defaults)
        if cutoff.isBatteryTooLow(status) {
            controller.end(reason: .batteryLow(percent: status.percent))
        } else if !status.isOnBattery {
            hasBeenOnAC = true
        } else if cutoff == .unplugged && hasBeenOnAC {
            controller.end(reason: .unplugged)
        }
    }

    private func setTimerRunning(_ running: Bool) {
        timer?.invalidate()
        timer = nil
        guard running, usesTimer else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
