import SwiftUI

struct ActivitySimulatorSection: View {
    @ObservedObject var simulator: ActivitySimulator

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { simulator.isEnabled },
                set: { simulator.setEnabled($0) }
            )) {
                Text("Keep status active")
            }
            .toggleStyle(.checkbox)

            Text("During a session, moves the mouse randomly after \(Int(ActivitySimulator.idleThreshold))s with no keyboard or mouse input. Any input hands control straight back.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            statusLine
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch simulator.status {
        case .off:
            EmptyView()
        case .waitingForSession:
            Label("Starts with your next session", systemImage: "cup.and.saucer")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .needsPermission:
            VStack(alignment: .leading, spacing: 4) {
                Label("Needs Accessibility access to move the mouse", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Button("Open Accessibility Settings…") {
                    simulator.openAccessibilitySettings()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        case .waiting(let seconds):
            Label("You're in control — starts after \(seconds)s idle", systemImage: "hand.raised")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .active:
            Label("Keeping you active", systemImage: "cursorarrow.motionlines")
                .font(.caption)
                .foregroundStyle(Color.accentColor)
        case .screenLocked:
            Label("Paused while the screen is locked", systemImage: "lock")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
