import Foundation
import Combine
import os

protocol CaffeinateProcess: AnyObject {
    var arguments: [String] { get }
    var terminationHandler: ((CaffeinateProcess) -> Void)? { get set }
    func run() throws
    func terminate()
}

typealias CaffeinateProcessFactory = @Sendable (_ arguments: [String]) -> CaffeinateProcess

enum CaffeinateError: Error, Equatable {
    case invalidConfig
}

@MainActor
final class CaffeinateController: ObservableObject {
    @Published private(set) var state: SessionState = .idle

    /// Emits any session that ended without the user stopping it (time ran
    /// out, watched app quit, or battery cutoff). Manual stops via `stop()` do
    /// not publish here, so subscribers can fire "session finished"
    /// notifications without false positives for user-initiated cancels.
    let didEndSessionNaturally = PassthroughSubject<SessionEnd, Never>()

    private let processFactory: CaffeinateProcessFactory
    private var process: CaffeinateProcess?
    private let logger = Logger(subsystem: "com.samuellastrina.caffeinatemenubar", category: "controller")

    init(processFactory: @escaping CaffeinateProcessFactory = defaultCaffeinateProcessFactory) {
        self.processFactory = processFactory
    }

    func start(_ config: SessionConfig) throws {
        guard config.isValid else {
            throw CaffeinateError.invalidConfig
        }

        if state.isRunning {
            stop()
        }

        process = try launch(config)
        state = .running(config: config, startedAt: Date())
        logger.info("started caffeinate with arguments \(config.arguments.joined(separator: " "), privacy: .public)")
    }

    func stop() {
        guard state.isRunning, let process else { return }
        logger.info("stopping caffeinate")
        process.terminate()
        self.process = nil
        state = .idle
    }

    /// Adds time to a timed session. caffeinate can't change its timeout while
    /// running, so a replacement starts before the old process is stopped,
    /// leaving no moment when the Mac could sleep.
    func extend(by seconds: Int, now: Date = Date()) throws {
        guard seconds > 0,
              case .running(var config, let startedAt) = state,
              let duration = config.durationSeconds,
              let remaining = state.remainingSeconds(now: now) else { return }

        var processConfig = config
        processConfig.durationSeconds = remaining + seconds
        let oldProcess = process
        process = try launch(processConfig)
        oldProcess?.terminate()

        config.durationSeconds = duration + seconds
        state = .running(config: config, startedAt: startedAt)
        logger.info("extended session by \(seconds)s")
    }

    /// caffeinate's own `-t` timer pauses while the Mac sleeps, so it can
    /// outlive the countdown by however long the Mac was asleep. The wall
    /// clock decides when a session is over; `-t` is only a backstop.
    func endIfExpired(now: Date = Date()) {
        if state.remainingSeconds(now: now) == 0 {
            end(reason: .finished)
        }
    }

    /// Ends the session on the app's behalf and tells subscribers why.
    func end(reason: SessionEndReason) {
        guard let config = state.runningConfig else { return }
        stop()
        didEndSessionNaturally.send(SessionEnd(config: config, reason: reason))
    }

    private func launch(_ config: SessionConfig) throws -> CaffeinateProcess {
        let newProcess = processFactory(config.arguments)
        newProcess.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                self?.handleTermination(of: terminated)
            }
        }
        try newProcess.run()
        return newProcess
    }

    private func handleTermination(of terminated: CaffeinateProcess) {
        guard process === terminated else { return }
        logger.info("caffeinate exited; returning to idle")
        let endedConfig = state.runningConfig
        process = nil
        state = .idle
        if let endedConfig {
            didEndSessionNaturally.send(SessionEnd(config: endedConfig, reason: .finished))
        }
    }
}

// The underlying Process is only created and driven from the @MainActor
// CaffeinateController, so concurrent access is gated by that isolation —
// hence @unchecked Sendable for the Process.terminationHandler @Sendable
// closure capture.
private final class RealCaffeinateProcess: CaffeinateProcess, @unchecked Sendable {
    let arguments: [String]
    var terminationHandler: ((CaffeinateProcess) -> Void)?

    private let process: Process

    init(arguments: [String]) {
        self.arguments = arguments
        self.process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        process.arguments = arguments
        process.standardOutput = nil
        process.standardError = nil
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.terminationHandler?(self)
        }
    }

    func run() throws {
        try process.run()
    }

    func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }
}

let defaultCaffeinateProcessFactory: CaffeinateProcessFactory = { arguments in
    RealCaffeinateProcess(arguments: arguments)
}
