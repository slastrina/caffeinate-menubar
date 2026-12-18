import CoreGraphics
import Foundation
import Testing
@testable import CaffeinateMenubar

/// Deterministic RNG so path tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("JigglePath")
struct JigglePathTests {
    let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)

    @Test("Returns to the starting point", arguments: 0..<50)
    func returnsHome(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        let origin = CGPoint(x: 900, y: 500)
        let path = JigglePath.make(from: origin, within: screen, using: &rng)
        #expect(path.last == origin)
    }

    @Test("Stays on screen, even starting in a corner", arguments: 0..<50)
    func staysInBounds(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        let path = JigglePath.make(from: CGPoint(x: 0, y: 0), within: screen, using: &rng)
        for p in path {
            #expect(screen.contains(p))
        }
    }

    @Test("Travels a meaningful distance in small steps", arguments: 0..<50)
    func meaningfulMotion(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        let origin = CGPoint(x: 960, y: 540)
        let path = JigglePath.make(from: origin, within: screen, using: &rng)
        let farthest = path.map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? 0
        #expect(farthest >= 50)
        #expect(path.count >= 18)
        var previous = origin
        for p in path {
            #expect(hypot(p.x - previous.x, p.y - previous.y) < 80)
            previous = p
        }
    }

    @Test("Different seeds produce different paths")
    func randomized() {
        var a = SplitMix64(seed: 1)
        var b = SplitMix64(seed: 2)
        let origin = CGPoint(x: 500, y: 500)
        #expect(JigglePath.make(from: origin, within: screen, using: &a)
            != JigglePath.make(from: origin, within: screen, using: &b))
    }
}

@Suite("UserIdleTracker")
struct UserIdleTrackerTests {
    let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test("Initial idle comes from the system")
    func initialIdle() {
        let tracker = UserIdleTracker(now: t0, anyInputIdle: 12)
        #expect(tracker.userIdleSeconds(now: t0) == 12)
    }

    @Test("Our own synthetic moves don't count as user activity")
    func syntheticIgnored() {
        var tracker = UserIdleTracker(now: t0, anyInputIdle: 40)
        tracker.recordSyntheticEvent(at: t0)
        let later = t0.addingTimeInterval(5)
        // System saw input at t0 + 0.2 (our move, timestamped slightly late).
        tracker.observe(anyInputIdle: 4.8, userOnlyInputIdle: 1000, now: later)
        #expect(tracker.userIdleSeconds(now: later) == 45)
    }

    @Test("Real mouse motion after a burst resets idle")
    func realMotionCounts() {
        var tracker = UserIdleTracker(now: t0, anyInputIdle: 40)
        tracker.recordSyntheticEvent(at: t0)
        let later = t0.addingTimeInterval(5)
        tracker.observe(anyInputIdle: 2, userOnlyInputIdle: 1000, now: later)
        #expect(tracker.userIdleSeconds(now: later) == 2)
    }

    @Test("Key presses always count, even during a burst")
    func keyboardAlwaysCounts() {
        var tracker = UserIdleTracker(now: t0, anyInputIdle: 40)
        let later = t0.addingTimeInterval(1)
        tracker.recordSyntheticEvent(at: later)
        tracker.observe(anyInputIdle: 0, userOnlyInputIdle: 0.1, now: later)
        #expect(abs(tracker.userIdleSeconds(now: later) - 0.1) < 0.0001)
    }
}

@MainActor
final class FakeActivityEnvironment: ActivitySimulatorEnvironment {
    var anyInputIdleSeconds: TimeInterval = 0
    var userOnlyInputIdleSeconds: TimeInterval = 1000
    var isScreenLocked = false
    var isAccessibilityTrusted = true
    var accessibilityRequests = 0
    var cursorLocation: CGPoint? = CGPoint(x: 800, y: 400)
    var moves: [CGPoint] = []
    /// Called after each move; lets a test simulate the user grabbing the mouse.
    var onMove: ((FakeActivityEnvironment) -> Void)?

    func requestAccessibilityAccess() { accessibilityRequests += 1 }
    func openAccessibilitySettings() {}
    func displayBounds(containing point: CGPoint) -> CGRect {
        CGRect(x: 0, y: 0, width: 1600, height: 900)
    }
    func postMouseMove(to point: CGPoint, from previous: CGPoint) {
        moves.append(point)
        cursorLocation = point
        onMove?(self)
    }
}

@Suite("ActivitySimulator")
@MainActor
struct ActivitySimulatorTests {
    private func makeSimulator(
        _ env: FakeActivityEnvironment,
        sessionActive: Bool = true
    ) -> (ActivitySimulator, UserDefaults) {
        let defaults = UserDefaults(suiteName: "ActivitySimulatorTests-\(UUID().uuidString)")!
        let sim = ActivitySimulator(environment: env, defaults: defaults, stepDelayNanos: 0...0, startTimer: false)
        sim.setSessionActive(sessionActive)
        return (sim, defaults)
    }

    private func waitForBurst(_ sim: ActivitySimulator) async {
        for _ in 0..<10_000 where sim.isBursting {
            await Task.yield()
        }
    }

    @Test("Disabled by default and does nothing")
    func offByDefault() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 300
        let (sim, _) = makeSimulator(env)
        sim.tick()
        #expect(!sim.isEnabled)
        #expect(sim.status == .off)
        #expect(env.moves.isEmpty)
    }

    @Test("Enabling persists and prompts for Accessibility if untrusted")
    func enablePersistsAndPrompts() {
        let env = FakeActivityEnvironment()
        env.isAccessibilityTrusted = false
        let (sim, defaults) = makeSimulator(env)
        sim.setEnabled(true)
        #expect(defaults.bool(forKey: ActivitySimulator.defaultsKey))
        #expect(env.accessibilityRequests == 1)
        #expect(sim.status == .needsPermission)
    }

    @Test("Waits until the user has been idle for 30 seconds")
    func waitsForIdle() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 10
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        #expect(sim.status == .waiting(secondsUntilActive: 20))
        #expect(!sim.isBursting)
        #expect(env.moves.isEmpty)
    }

    @Test("Moves the mouse once idle and returns the cursor home")
    func burstsWhenIdle() async {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        #expect(sim.status == .active)
        await waitForBurst(sim)
        #expect(env.moves.count >= 18)
        #expect(env.moves.last == CGPoint(x: 800, y: 400))
    }

    @Test("Paused while the screen is locked")
    func pausedWhenLocked() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 600
        env.isScreenLocked = true
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        #expect(sim.status == .screenLocked)
        #expect(env.moves.isEmpty)
    }

    @Test("Yields immediately when the user grabs the mouse mid-burst")
    func yieldsToUser() async {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        env.onMove = { env in
            if env.moves.count == 3 {
                env.cursorLocation = CGPoint(x: 10, y: 10)
            }
        }
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        await waitForBurst(sim)
        #expect(env.moves.count == 3)
        // The takeover resets the idle clock, so we're back to waiting.
        env.anyInputIdleSeconds = 0
        sim.tick()
        if case .waiting = sim.status {} else {
            Issue.record("expected waiting, got \(sim.status)")
        }
    }

    @Test("A key press mid-burst stops it")
    func keyPressStopsBurst() async {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        env.onMove = { env in
            if env.moves.count == 2 { env.userOnlyInputIdleSeconds = 0 }
        }
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        await waitForBurst(sim)
        #expect(env.moves.count == 2)
    }

    @Test("Disabling cancels any burst and stops")
    func disableStops() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        let (sim, defaults) = makeSimulator(env)
        sim.setEnabled(true)
        sim.setEnabled(false)
        #expect(!sim.isBursting)
        #expect(sim.status == .off)
        #expect(!defaults.bool(forKey: ActivitySimulator.defaultsKey))
    }

    @Test("Enabled but no caffeinate session: waits for one, never moves")
    func requiresSession() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 600
        let (sim, _) = makeSimulator(env, sessionActive: false)
        sim.setEnabled(true)
        sim.tick()
        #expect(sim.status == .waitingForSession)
        #expect(!sim.isBursting)
        #expect(env.moves.isEmpty)
    }

    @Test("Starting a session later kicks it off")
    func startsWithSession() async {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        let (sim, _) = makeSimulator(env, sessionActive: false)
        sim.setEnabled(true)
        sim.setSessionActive(true)
        #expect(sim.status == .active)
        await waitForBurst(sim)
        #expect(!env.moves.isEmpty)
    }

    @Test("Session ending (timer / watched app quit) stops it")
    func stopsWithSession() {
        let env = FakeActivityEnvironment()
        env.anyInputIdleSeconds = 45
        let (sim, _) = makeSimulator(env)
        sim.setEnabled(true)
        #expect(sim.isBursting)
        sim.setSessionActive(false)
        #expect(!sim.isBursting)
        #expect(sim.status == .waitingForSession)
        sim.tick()
        #expect(sim.status == .waitingForSession)
    }
}
