import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import os

/// System hooks the simulator needs. A protocol so tests can drive the
/// simulator without moving the real cursor.
@MainActor
protocol ActivitySimulatorEnvironment: AnyObject {
    /// Seconds since any HID input, including our own synthetic moves.
    var anyInputIdleSeconds: TimeInterval { get }
    /// Seconds since an input type we never synthesize (keys, clicks, scrolls).
    var userOnlyInputIdleSeconds: TimeInterval { get }
    var isScreenLocked: Bool { get }
    var isAccessibilityTrusted: Bool { get }
    func requestAccessibilityAccess()
    func openAccessibilitySettings()
    var cursorLocation: CGPoint? { get }
    func displayBounds(containing point: CGPoint) -> CGRect
    func postMouseMove(to point: CGPoint, from previous: CGPoint)
}

/// "Keep status active": while a caffeinate session is running and the user
/// has been away for `idleThreshold`
/// seconds, periodically moves the mouse along a randomized curved path so
/// presence-tracking apps (Teams, Slack, Zoom, …) keep showing them as active.
/// Any real keyboard / mouse input pauses it immediately, and it waits for
/// another full idle period before resuming.
@MainActor
final class ActivitySimulator: ObservableObject {
    enum Status: Equatable {
        case off
        /// Enabled, but only runs while a caffeinate session is active.
        case waitingForSession
        case needsPermission
        case waiting(secondsUntilActive: Int)
        case active
        case screenLocked
    }

    static let idleThreshold: TimeInterval = 30
    static let burstIntervalRange: ClosedRange<TimeInterval> = 10...35
    /// How far (pt) the cursor may drift from where we last put it before we
    /// assume the user grabbed the mouse mid-burst.
    static let takeoverDistance: CGFloat = 6
    static let defaultsKey = "activitySimulator.enabled"

    /// The user's preference (persisted).
    @Published private(set) var isEnabled: Bool
    /// Whether a caffeinate session is running. The simulator only moves the
    /// mouse while this is true, so it inherits the session's duration and
    /// "while app runs" limits.
    @Published private(set) var isSessionActive = false
    @Published private(set) var status: Status = .off

    private let env: ActivitySimulatorEnvironment
    private let defaults: UserDefaults
    private let stepDelayNanos: ClosedRange<UInt64>
    private let usesTimer: Bool
    private var isRunning = false
    private var tracker: UserIdleTracker
    private var timer: Timer?
    private var burstTask: Task<Void, Never>?
    private var nextBurstAt: Date?
    private let logger = Logger(subsystem: "com.samuellastrina.caffeinatemenubar", category: "activity-simulator")

    init(
        environment: ActivitySimulatorEnvironment? = nil,
        defaults: UserDefaults = .standard,
        stepDelayNanos: ClosedRange<UInt64> = 7_000_000...16_000_000,
        startTimer: Bool = true
    ) {
        let env = environment ?? SystemActivityEnvironment()
        self.env = env
        self.defaults = defaults
        self.stepDelayNanos = stepDelayNanos
        self.usesTimer = startTimer
        self.isEnabled = defaults.bool(forKey: Self.defaultsKey)
        self.tracker = UserIdleTracker(now: Date(), anyInputIdle: env.anyInputIdleSeconds)
        refreshRunning()
    }

    var isBursting: Bool { burstTask != nil }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.defaultsKey)
        if enabled && !env.isAccessibilityTrusted {
            env.requestAccessibilityAccess()
        }
        refreshRunning()
    }

    func setSessionActive(_ active: Bool) {
        guard active != isSessionActive else { return }
        isSessionActive = active
        refreshRunning()
    }

    func openAccessibilitySettings() {
        env.openAccessibilitySettings()
    }

    /// Evaluates idle state and starts a burst when due. Called once a second
    /// by the internal timer; exposed for tests.
    func tick(now: Date = Date()) {
        guard isRunning else {
            status = isEnabled ? .waitingForSession : .off
            return
        }
        guard env.isAccessibilityTrusted else {
            status = .needsPermission
            return
        }
        guard burstTask == nil else { return }

        tracker.observe(
            anyInputIdle: env.anyInputIdleSeconds,
            userOnlyInputIdle: env.userOnlyInputIdleSeconds,
            now: now
        )
        let idle = tracker.userIdleSeconds(now: now)
        if idle < Self.idleThreshold {
            nextBurstAt = nil
            status = .waiting(secondsUntilActive: Int((Self.idleThreshold - idle).rounded(.up)))
            return
        }
        if env.isScreenLocked {
            status = .screenLocked
            return
        }
        status = .active
        if let next = nextBurstAt, now < next { return }
        startBurst()
    }

    private func refreshRunning() {
        let shouldRun = isEnabled && isSessionActive
        if shouldRun && !isRunning {
            activate()
        } else if !shouldRun && isRunning {
            deactivate()
        } else {
            tick()
        }
    }

    private func activate() {
        isRunning = true
        tracker = UserIdleTracker(now: Date(), anyInputIdle: env.anyInputIdleSeconds)
        nextBurstAt = nil
        if usesTimer {
            timer?.invalidate()
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        tick()
        logger.info("activity simulator running")
    }

    private func deactivate() {
        isRunning = false
        timer?.invalidate()
        timer = nil
        burstTask?.cancel()
        burstTask = nil
        nextBurstAt = nil
        tick()
        logger.info("activity simulator stopped")
    }

    private func startBurst() {
        guard let origin = env.cursorLocation else { return }
        var rng = SystemRandomNumberGenerator()
        let path = JigglePath.make(from: origin, within: env.displayBounds(containing: origin), using: &rng)
        let burstStart = Date()

        burstTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var last = origin
            for point in path {
                if Task.isCancelled { break }
                if self.userTookOver(expectedCursor: last, burstStart: burstStart) {
                    self.logger.info("user input detected mid-burst; yielding control")
                    self.tracker.recordUserTakeover(at: Date())
                    break
                }
                self.env.postMouseMove(to: point, from: last)
                self.tracker.recordSyntheticEvent(at: Date())
                last = point
                let delay = UInt64.random(in: self.stepDelayNanos)
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: delay)
                } else {
                    await Task.yield()
                }
            }
            guard !Task.isCancelled else { return }
            self.burstTask = nil
            self.nextBurstAt = Date().addingTimeInterval(.random(in: Self.burstIntervalRange))
        }
    }

    private func userTookOver(expectedCursor: CGPoint, burstStart: Date) -> Bool {
        if env.userOnlyInputIdleSeconds <= Date().timeIntervalSince(burstStart) {
            return true
        }
        guard let current = env.cursorLocation else { return false }
        return hypot(current.x - expectedCursor.x, current.y - expectedCursor.y) > Self.takeoverDistance
    }
}

/// Real implementation backed by CoreGraphics / Accessibility.
@MainActor
final class SystemActivityEnvironment: ActivitySimulatorEnvironment {
    private static let userOnlyEventTypes: [CGEventType] = [
        .keyDown, .flagsChanged,
        .leftMouseDown, .rightMouseDown, .otherMouseDown,
        .scrollWheel,
    ]

    private let eventSource = CGEventSource(stateID: .hidSystemState)

    var anyInputIdleSeconds: TimeInterval {
        // kCGAnyInputEventType — not bridged as a CGEventType case.
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    var userOnlyInputIdleSeconds: TimeInterval {
        Self.userOnlyEventTypes
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .greatestFiniteMagnitude
    }

    var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    func requestAccessibilityAccess() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    var cursorLocation: CGPoint? {
        CGEvent(source: nil)?.location
    }

    func displayBounds(containing point: CGPoint) -> CGRect {
        var displayID: CGDirectDisplayID = 0
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(point, 1, &displayID, &count) == .success, count > 0 {
            return CGDisplayBounds(displayID)
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    func postMouseMove(to point: CGPoint, from previous: CGPoint) {
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else { return }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64((point.x - previous.x).rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64((point.y - previous.y).rounded()))
        // Posting at the HID tap resets the system idle timer, which is what
        // Teams / Slack / etc. read to decide whether you're "Away".
        event.post(tap: .cghidEventTap)
    }
}
