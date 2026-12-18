import Foundation

/// Works out how long the *human* has been idle, even though our own synthetic
/// mouse moves also reset the system's idle counter.
///
/// Two signals feed it:
/// - `anyInputIdle`: seconds since any input event (includes our own moves).
///   An event is attributed to the user only if it lands clearly after the
///   last synthetic event we posted.
/// - `userOnlyInputIdle`: seconds since an input type we never synthesize
///   (key presses, modifier changes, clicks, scrolls). Always the user.
struct UserIdleTracker: Equatable {
    /// Events within this window after one of our synthetic moves are assumed
    /// to be ours (the system may timestamp them slightly after we post).
    static let syntheticTolerance: TimeInterval = 0.5

    private(set) var lastUserInputAt: Date
    private(set) var lastSyntheticEventAt: Date?

    init(now: Date, anyInputIdle: TimeInterval) {
        lastUserInputAt = now.addingTimeInterval(-anyInputIdle)
    }

    mutating func observe(anyInputIdle: TimeInterval, userOnlyInputIdle: TimeInterval, now: Date) {
        let lastUserOnly = now.addingTimeInterval(-userOnlyInputIdle)
        if lastUserOnly > lastUserInputAt {
            lastUserInputAt = lastUserOnly
        }

        let lastAny = now.addingTimeInterval(-anyInputIdle)
        if let synthetic = lastSyntheticEventAt,
           lastAny <= synthetic.addingTimeInterval(Self.syntheticTolerance) {
            return
        }
        if lastAny > lastUserInputAt {
            lastUserInputAt = lastAny
        }
    }

    mutating func recordSyntheticEvent(at date: Date) {
        lastSyntheticEventAt = date
    }

    mutating func recordUserTakeover(at date: Date) {
        lastUserInputAt = max(lastUserInputAt, date)
    }

    func userIdleSeconds(now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(lastUserInputAt))
    }
}
