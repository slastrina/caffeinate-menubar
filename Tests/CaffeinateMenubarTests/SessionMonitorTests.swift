import Combine
import Foundation
import Testing
@testable import CaffeinateMenubar

@MainActor
private final class Harness {
    let recorder = ProcessRecorder()
    let controller: CaffeinateController
    let monitor: SessionMonitor
    var power: PowerStatus?
    var ends: [SessionEnd] = []
    var warnings = 0
    private var cancellables: Set<AnyCancellable> = []

    init(cutoff: BatteryCutoff = .never, power: PowerStatus? = nil) {
        self.power = power
        let defaults = UserDefaults(suiteName: "SessionMonitorTests-\(UUID().uuidString)")!
        defaults.set(cutoff.rawValue, forKey: BatteryCutoff.defaultsKey)
        controller = CaffeinateController(processFactory: recorder.makeFactory())
        var read: () -> PowerStatus? = { nil }
        let service = PowerService(read: { read() })
        monitor = SessionMonitor(controller: controller, power: service, defaults: defaults, usesTimer: false)
        read = { [unowned self] in self.power }
        controller.didEndSessionNaturally.sink { [unowned self] in ends.append($0) }.store(in: &cancellables)
        monitor.isEndingSoon.sink { [unowned self] in warnings += 1 }.store(in: &cancellables)
    }

    func start(seconds: Int? = nil) throws {
        try controller.start(SessionConfig(flags: .preventIdleSleep, durationSeconds: seconds))
    }

    func tick(after seconds: TimeInterval = 0) {
        monitor.tick(now: Date().addingTimeInterval(seconds))
    }
}

@Suite("SessionMonitor")
@MainActor
struct SessionMonitorTests {
    @Test("Ends at the deadline even if caffeinate is still running (Mac slept)")
    func endsAfterSleep() throws {
        let h = Harness()
        try h.start(seconds: 3600)
        h.tick(after: 3000)
        #expect(h.controller.state.isRunning)
        h.tick(after: 7200)
        #expect(h.controller.state == .idle)
        #expect(h.recorder.spawned[0].terminateCallCount == 1)
        #expect(h.ends.map(\.reason) == [.finished])
    }

    @Test("Indefinite sessions never expire")
    func indefinite() throws {
        let h = Harness()
        try h.start()
        h.tick(after: 1_000_000)
        #expect(h.controller.state.isRunning)
        #expect(h.warnings == 0)
    }

    @Test("Extending replaces caffeinate and moves the deadline")
    func extend() async throws {
        let h = Harness()
        try h.start(seconds: 3600)
        try h.controller.extend(by: 1800, now: Date().addingTimeInterval(3000.5))
        await Task.yield()
        #expect(h.recorder.spawned.count == 2)
        #expect(h.recorder.spawned[0].terminateCallCount == 1)
        #expect(h.recorder.spawned[1].arguments == ["-i", "-t", "2400"])
        #expect(h.controller.state.runningConfig?.durationSeconds == 5400)
        #expect(h.ends.isEmpty)
        h.tick(after: 5000)
        #expect(h.controller.state.isRunning)
        h.tick(after: 5401)
        #expect(!h.controller.state.isRunning)
    }

    @Test("Extending does nothing when idle or without a time limit")
    func extendNoOp() throws {
        let h = Harness()
        try h.controller.extend(by: 900)
        #expect(h.recorder.spawned.isEmpty)
        try h.start()
        try h.controller.extend(by: 900)
        #expect(h.recorder.spawned.count == 1)
    }

    @Test("Warns once per deadline, and again after an extension")
    func warning() throws {
        let h = Harness()
        try h.start(seconds: 3600)
        h.tick()
        h.tick(after: 3400)
        h.tick(after: 3401)
        #expect(h.warnings == 1)
        try h.controller.extend(by: 1800, now: Date().addingTimeInterval(3402))
        h.tick(after: 3403)
        #expect(h.warnings == 1)
        h.tick(after: 5200)
        #expect(h.warnings == 2)
    }

    @Test("Sessions of 5 minutes or less don't warn")
    func shortSession() throws {
        let h = Harness()
        try h.start(seconds: 300)
        h.tick()
        h.tick(after: 200)
        #expect(h.warnings == 0)
    }

    @Test("Ends when the battery reaches the cutoff")
    func batteryLow() throws {
        let h = Harness(cutoff: .twentyPercent, power: PowerStatus(percent: 21, isOnBattery: true))
        try h.start()
        h.tick()
        #expect(h.controller.state.isRunning)
        h.power?.percent = 20
        h.tick()
        #expect(h.controller.state == .idle)
        #expect(h.ends.map(\.reason) == [.batteryLow(percent: 20)])
    }

    @Test("A low battery is fine while plugged in")
    func lowButCharging() throws {
        let h = Harness(cutoff: .twentyPercent, power: PowerStatus(percent: 5, isOnBattery: false))
        try h.start()
        h.tick()
        #expect(h.controller.state.isRunning)
    }

    @Test("Unplugging ends the session; starting on battery doesn't")
    func unplugged() throws {
        let h = Harness(cutoff: .unplugged, power: PowerStatus(percent: 80, isOnBattery: true))
        try h.start()
        h.tick()
        #expect(h.controller.state.isRunning)
        h.power?.isOnBattery = false
        h.tick()
        h.power?.isOnBattery = true
        h.tick()
        #expect(h.ends.map(\.reason) == [.unplugged])

        try h.start()
        h.tick()
        #expect(h.controller.state.isRunning)
    }

    @Test("'Until' picks today, or tomorrow once the time has passed")
    func untilTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
        func seconds(_ minute: Int) -> Int? {
            DurationOption.resolveSeconds(
                option: .untilTime, customMinutes: 1, untilMinuteOfDay: minute, now: noon, calendar: calendar)
        }
        #expect(seconds(17 * 60 + 30) == 19_800)
        #expect(seconds(9 * 60) == 21 * 3600)
        #expect(seconds(12 * 60) == 24 * 3600)
    }
}
