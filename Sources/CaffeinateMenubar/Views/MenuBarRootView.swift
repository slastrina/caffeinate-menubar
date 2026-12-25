import SwiftUI
import AppKit

struct MenuBarRootView: View {
    @EnvironmentObject var controller: CaffeinateController
    @EnvironmentObject var runningApps: RunningAppsService
    @EnvironmentObject var launchAtLogin: LaunchAtLoginService
    @EnvironmentObject var updateChecker: UpdateCheckerService
    @EnvironmentObject var activitySimulator: ActivitySimulator
    @EnvironmentObject var power: PowerService

    @AppStorage("flags.rawValue") private var flagsRawValue: Int = CaffeinateFlags.preventIdleSleep.rawValue
    @AppStorage("duration.option") private var durationOption: DurationOption = .indefinite
    @AppStorage("duration.customMinutes") private var customMinutes: Int = 60
    @AppStorage("duration.untilMinuteOfDay") private var untilMinuteOfDay: Int = 17 * 60 + 30
    @AppStorage(BatteryCutoff.defaultsKey) private var batteryCutoff: BatteryCutoff = .defaultValue
    @State private var targetApp: RunningApp?

    private var flagsBinding: Binding<CaffeinateFlags> {
        Binding(
            get: { CaffeinateFlags(rawValue: flagsRawValue) },
            set: { flagsRawValue = $0.rawValue }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            Divider()

            if controller.state.isRunning {
                runningSection
            } else {
                FlagPickerView(flags: flagsBinding)
                DurationPickerView(
                    option: $durationOption,
                    customMinutes: $customMinutes,
                    untilMinuteOfDay: $untilMinuteOfDay
                )
                AppPickerView(service: runningApps, selection: $targetApp)
                if power.status != nil {
                    batteryCutoffPicker
                }
            }

            Divider()
            actionRow

            Divider()
            ActivitySimulatorSection(simulator: activitySimulator)

            Divider()
            launchAtLoginRow

            if let update = updateChecker.availableUpdate {
                updateBanner(for: update)
            }

            HStack {
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .buttonStyle(.borderless)
                Spacer()
                Text(Self.versionLabel)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(width: 280)
        .fixedSize(horizontal: false, vertical: true)
        .background(MenuWindowHeightFitter())
    }

    private var batteryCutoffPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("End session on battery")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("", selection: $batteryCutoff) {
                ForEach(BatteryCutoff.allCases) { cutoff in
                    Text(cutoff.label).tag(cutoff)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            if let status = power.status, batteryCutoff.isBatteryTooLow(status) {
                Label("Battery is at \(status.percent)%. Plug in or lower the limit to start.",
                      systemImage: "battery.25")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isBatteryTooLow: Bool {
        power.status.map(batteryCutoff.isBatteryTooLow) ?? false
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: controller.state.isRunning ? "cup.and.saucer.fill" : "cup.and.saucer")
            Text("CaffeinateMenubar")
                .font(.headline)
            Spacer()
            Text(controller.state.isRunning ? "Active" : "Idle")
                .font(.caption)
                .foregroundStyle(controller.state.isRunning ? Color.accentColor : .secondary)
        }
    }

    @ViewBuilder
    private var runningSection: some View {
        if case .running(let config, let startedAt) = controller.state {
            VStack(alignment: .leading, spacing: 6) {
                Text("Running")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(config.flags.arguments.joined(separator: " "))
                    .font(.callout.monospaced())
                if let duration = config.durationSeconds {
                    CountdownView(startedAt: startedAt, totalSeconds: duration)
                    HStack(spacing: 6) {
                        extendButton("+15m", minutes: 15)
                        extendButton("+30m", minutes: 30)
                        extendButton("+1h", minutes: 60)
                    }
                } else if config.targetPID == nil {
                    Text("No time limit")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let appName = config.targetAppName {
                    Label("While \(appName) runs", systemImage: "app.dashed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func extendButton(_ title: String, minutes: Int) -> some View {
        Button(title) {
            do {
                try controller.extend(by: minutes * 60)
            } catch {
                NSSound.beep()
            }
        }
        .controlSize(.small)
        .help("Add \(minutes) minutes to this session")
    }

    private var actionRow: some View {
        HStack {
            if controller.state.isRunning {
                Button("Stop") { controller.stop() }
                    .keyboardShortcut(.return)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
            } else {
                Button("Start") { startSession() }
                    .keyboardShortcut(.return)
                    .buttonStyle(.borderedProminent)
                    .disabled(!proposedConfig.isValid || isBatteryTooLow)
            }
            Spacer()
        }
    }

    private var proposedConfig: SessionConfig {
        SessionConfig(
            flags: CaffeinateFlags(rawValue: flagsRawValue),
            durationSeconds: DurationOption.resolveSeconds(
                option: durationOption,
                customMinutes: customMinutes,
                untilMinuteOfDay: untilMinuteOfDay
            ),
            targetPID: targetApp?.pid,
            targetAppName: targetApp?.name
        )
    }

    private var launchAtLoginRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { launchAtLogin.isEnabled },
                set: { launchAtLogin.setEnabled($0) }
            )) {
                Text("Launch at login")
            }
            .toggleStyle(.checkbox)
            if let error = launchAtLogin.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private static var versionLabel: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        guard let v = version, !v.isEmpty, v != "0.0.0" else { return "dev" }
        return "v\(v)"
    }

    private func updateBanner(for update: AvailableUpdate) -> some View {
        Button {
            NSWorkspace.shared.open(update.releasePageURL)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle")
                Text("Update available — v\(update.version)")
                    .font(.caption)
            }
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.borderless)
    }

    private func startSession() {
        do {
            try controller.start(proposedConfig)
        } catch {
            NSSound.beep()
        }
    }
}

private struct CountdownView: View {
    let startedAt: Date
    let totalSeconds: Int

    @State private var now = Date()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "timer")
            Text(remainingString)
                .font(.callout.monospaced())
        }
        .foregroundStyle(.secondary)
        .onReceive(timer) { now = $0 }
    }

    private var remainingString: String {
        let elapsed = Int(now.timeIntervalSince(startedAt))
        let remaining = max(0, totalSeconds - elapsed)
        let hours = remaining / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d remaining", hours, minutes, seconds)
        }
        return String(format: "%d:%02d remaining", minutes, seconds)
    }
}
