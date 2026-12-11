import SwiftUI

struct SyncView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Status
                GroupBox("Status") {
                    VStack(alignment: .leading, spacing: 8) {
                        statusRow("Calendar access",
                                  state.calendarGranted ? "Granted (full access)" : "Not granted",
                                  ok: state.calendarGranted)
                        statusRow("Google calendars",
                                  state.calendars.filter { $0.side == .google }.map(\.title).joined(separator: ", ").nilIfEmpty() ?? "None detected",
                                  ok: state.hasGoogleSide)
                        statusRow("Outlook calendars",
                                  state.calendars.filter { $0.side == .outlook }.map(\.title).joined(separator: ", ").nilIfEmpty() ?? "None detected",
                                  ok: state.hasOutlookSide)
                        if let lastSync = state.lastSync {
                            statusRow("Last sync", lastSync.formatted(date: .omitted, time: .standard), ok: true)
                        }
                        if let outcome = state.lastOutcome {
                            statusRow("Last result", outcome.summary, ok: outcome.errors.isEmpty)
                            ForEach(outcome.errors, id: \.self) { error in
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        if !state.calendarGranted {
                            Button("Grant calendar access…") {
                                Task {
                                    await state.ensureCalendarAccess(promptIfPossible: true)
                                    state.refreshCalendarList()
                                    await state.syncNow(manual: true)
                                }
                            }
                        }
                        Button("Sync now") {
                            Task { await state.syncNow(manual: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                // Calendar mapping
                GroupBox("Calendar mapping") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Which side each calendar belongs to. Blockers are created in the first writable calendar of each side.")
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(state.calendars) { cal in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cal.title).font(.callout)
                                    Text(cal.source).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                sidePicker(cal)
                            }
                        }
                        if state.calendars.isEmpty {
                            Text("No calendars found. Add your Google and Microsoft accounts in System Settings → Internet Accounts.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }

                // Log
                GroupBox("Sync log") {
                    let entries = state.db.syncLog(limit: 40)
                    if entries.isEmpty {
                        Text("No sync activity yet.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(entry.ts, style: .time)
                                        .font(.caption2).monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text(logIcon(entry.kind)).font(.caption2)
                                    Text(entry.detail).font(.caption).lineLimit(2)
                                    Spacer()
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private func sidePicker(_ cal: CalendarRef) -> some View {
        Picker("", selection: Binding(
            get: { currentSide(cal) },
            set: { setSide(cal, to: $0) }
        )) {
            Text("Google").tag(CalendarRef.Side.google)
            Text("Outlook").tag(CalendarRef.Side.outlook)
            Text("Ignore").tag(CalendarRef.Side.ignored)
        }
        .labelsHidden()
        .frame(width: 110)
    }

    private func currentSide(_ cal: CalendarRef) -> CalendarRef.Side {
        if state.settings.googleCalendarIDs.contains(cal.id) { return .google }
        if state.settings.outlookCalendarIDs.contains(cal.id) { return .outlook }
        return cal.side ?? .ignored
    }

    private func setSide(_ cal: CalendarRef, to side: CalendarRef.Side) {
        var google = state.settings.googleCalendarIDs
        var outlook = state.settings.outlookCalendarIDs
        google.removeAll { $0 == cal.id }
        outlook.removeAll { $0 == cal.id }
        switch side {
        case .google: google.append(cal.id)
        case .outlook: outlook.append(cal.id)
        case .ignored: break
        }
        state.settings.googleCalendarIDs = google
        state.settings.outlookCalendarIDs = outlook
        state.persist()
    }

    private func statusRow(_ label: String, _ value: String, ok: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(label + ":").font(.callout).foregroundStyle(.secondary)
            Text(value).font(.callout)
        }
    }

    private func logIcon(_ kind: String) -> String {
        switch kind {
        case "create": return "➕"
        case "remove": return "➖"
        case "error":  return "⚠️"
        case "warn":   return "❗️"
        default:       return "🔄"
        }
    }
}

private extension String {
    func nilIfEmpty() -> String? { isEmpty ? nil : self }
}