import SwiftUI
import AppKit

/// One-time setup: calendar access + connecting Google & Microsoft accounts
/// to this Mac (System Settings → Internet Accounts). The Outlook for Mac app
/// keeps its own accounts; adding them here does not change the Outlook app.
struct SetupView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Calendar setup").font(.title2.weight(.semibold))
            Text("Sidekick mirrors meetings between your Gmail and Outlook calendars so your availability matches on both. It reads calendars through macOS, so both accounts need to be connected here once.")
                .font(.callout)
                .foregroundStyle(.secondary)

            step(number: 1,
                 title: "Grant calendar access",
                 detail: state.calendarGranted
                     ? "Granted — full access."
                     : "Sidekick will ask for “Full Calendar Access”. Without it, nothing can be read or synced.")
            if !state.calendarGranted {
                Button("Request access") {
                    Task {
                        await state.ensureCalendarAccess(promptIfPossible: true)
                        state.refreshCalendarList()
                    }
                }
                .padding(.leading, 28)
            }

            step(number: 2,
                 title: "Connect your Google account",
                 detail: "System Settings → Internet Accounts → Google → turn on Calendars. Your Gmail calendar then appears in macOS Calendar (and to Sidekick).")

            step(number: 3,
                 title: "Connect your Microsoft 365 account",
                 detail: "System Settings → Internet Accounts → Microsoft Exchange → sign in with your work account. Your Outlook calendar appears here too.")

            HStack {
                Button("Open System Settings") { state.openGeneralSettings() }
                Button("Open Calendar.app") {
                    Task {
                        try? await NSWorkspace.shared.openApplication(
                            at: URL(fileURLWithPath: "/System/Applications/Calendar.app"),
                            configuration: NSWorkspace.OpenConfiguration())
                    }
                }
            }
            .padding(.leading, 28)

            Divider()

            HStack(spacing: 8) {
                Image(systemName: state.hasGoogleSide && state.hasOutlookSide ? "checkmark.circle.fill" : "magnifyingglass")
                    .foregroundStyle(state.hasGoogleSide && state.hasOutlookSide ? .green : .secondary)
                Text(detectionSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 28)

            HStack {
                Button("Re-check") {
                    Task {
                        await state.ensureCalendarAccess(promptIfPossible: false)
                        state.refreshCalendarList()
                        await state.syncNow(manual: false)
                    }
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 560)
    }

    private var detectionSummary: String {
        var parts: [String] = []
        parts.append(state.hasGoogleSide ? "Google calendar found ✓" : "Google calendar not found yet")
        parts.append(state.hasOutlookSide ? "Outlook calendar found ✓" : "Outlook calendar not found yet")
        return parts.joined(separator: " · ")
    }

    private func step(number: Int, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}