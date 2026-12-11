import SwiftUI
import UserNotifications
import AppKit

extension Notification.Name {
    static let sidekickOpenMain = Notification.Name("sidekickOpenMain")
}

struct SidekickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(state)
        } label: {
            MenuBarLabel(state: state)
        }
        .menuBarExtraStyle(.window)

        Window("Sidekick", id: "main") {
            MainView()
                .environmentObject(state)
        }
        .defaultSize(width: 940, height: 660)
    }
}

/// The persistent menu-bar icon. Also listens for "open main window" requests
/// (e.g. when the user taps a walkthrough notification).
struct MenuBarLabel: View {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: iconName)
            .onReceive(NotificationCenter.default.publisher(for: .sidekickOpenMain)) { _ in
                openWindow(id: "main")
            }
    }

    private var iconName: String {
        if !state.calendarGranted { return "calendar.badge.exclamationmark" }
        if state.llmOK == false { return "calendar.badge.clock" }
        return "calendar.badge.checkmark"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in
            AppState.shared?.start()
            // Menu-bar-only apps have no dock icon; open the main window on
            // launch so the app is discoverable. Small delay so the scene
            // views (and their openWindow environment) are installed first.
            try? await Task.sleep(nanoseconds: 500_000_000)
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: .sidekickOpenMain, object: nil)
        }
    }

    // Re-clicking the app (Finder/open) brings the main window forward.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .sidekickOpenMain, object: nil)
        return true
    }

    // Show notifications even while the app is in the foreground.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    // Tapping a walkthrough notification focuses the matching day.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let day = (response.notification.request.content.userInfo["day"] as? Int) ?? 0
        Task { @MainActor in
            guard let state = AppState.shared else {
                completionHandler()
                return
            }
            state.selectedDay = day
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: .sidekickOpenMain, object: nil)
        }
        completionHandler()
    }
}