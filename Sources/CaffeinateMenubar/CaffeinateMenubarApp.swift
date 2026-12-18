import SwiftUI
import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var sessionEndCancellable: AnyCancellable?
    private var sessionRunningCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        SharedServices.shared.notifications.requestAuthorizationIfNeeded()
        sessionEndCancellable = SharedServices.shared.controller
            .didEndSessionNaturally
            .sink { config in
                MainActor.assumeIsolated {
                    let args = config.flags.arguments.joined(separator: " ")
                    SharedServices.shared.notifications.notifySessionEnded(args: args)
                }
            }
        // "Keep status active" only runs inside a caffeinate session, so it
        // stops with the session's timer / watched app automatically.
        sessionRunningCancellable = SharedServices.shared.controller.$state
            .map(\.isRunning)
            .removeDuplicates()
            .sink { running in
                MainActor.assumeIsolated {
                    SharedServices.shared.activitySimulator.setSessionActive(running)
                }
            }
    }

    nonisolated func applicationWillTerminate(_ notification: Notification) {
        // Best-effort stop of any running caffeinate. The controller is
        // @MainActor-isolated, so reach it through the shared instance held by
        // the SwiftUI scene; if it has already torn down, the OS will reap the
        // child process when our PID exits.
        MainActor.assumeIsolated {
            SharedServices.shared.activitySimulator.setSessionActive(false)
            SharedServices.shared.controller.stop()
        }
    }
}

@MainActor
final class SharedServices {
    static let shared = SharedServices()
    let controller = CaffeinateController()
    let runningApps = RunningAppsService()
    let launchAtLogin = LaunchAtLoginService()
    let updateChecker = UpdateCheckerService()
    let notifications = NotificationService()
    let activitySimulator = ActivitySimulator()
    private init() {}
}

@main
struct CaffeinateMenubarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var controller = SharedServices.shared.controller
    @StateObject private var runningApps = SharedServices.shared.runningApps
    @StateObject private var launchAtLogin = SharedServices.shared.launchAtLogin
    @StateObject private var updateChecker = SharedServices.shared.updateChecker
    @StateObject private var activitySimulator = SharedServices.shared.activitySimulator

    init() {
        SharedServices.shared.updateChecker.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarRootView()
                .environmentObject(controller)
                .environmentObject(runningApps)
                .environmentObject(launchAtLogin)
                .environmentObject(updateChecker)
                .environmentObject(activitySimulator)
        } label: {
            MenuBarLabelView(state: controller.state)
        }
        .menuBarExtraStyle(.window)
    }
}
