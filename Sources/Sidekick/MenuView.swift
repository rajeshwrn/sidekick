import SwiftUI
import AppKit

// ---------------------------------------------------------------------------
// Menu-bar popover: compact month calendar + selected-day plan with direct
// actions (join / copy) + captured notes with checklists + timezone switch.
// ---------------------------------------------------------------------------

struct MenuView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openWindow) private var openWindow
    @State private var newNoteText = ""
    @State private var showCompletedNotes = false

    /// Notes shown in the popover: completed ones (all checklist items
    /// done) are hidden until revealed.
    private var visibleNotes: [SidekickDB.NoteRow] {
        showCompletedNotes ? state.notes : state.activeNotes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if state.setupRequired {
                Button {
                    state.setupSheetPresented = true
                    openWindow(id: "main")
                } label: {
                    Label("Finish calendar setup", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }

            Picker("", selection: $state.menuTab) {
                Text("Plan").tag(0)
                Text(visibleNotes.isEmpty ? "Notes" : "Notes (\(visibleNotes.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if state.menuTab == 0 {
                planSection
            } else {
                notesSection
            }

            Divider()

            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        // One deterministic size for every tab: the MenuBarExtra window does
        // not reliably re-size when content height changes, so we give it a
        // fixed frame and let the plan/notes lists fill the leftover space.
        .frame(width: 380, height: 520, alignment: .top)
        // Opaque popover background: the MenuBarExtra window is transparent
        // by default, which let other apps show through the panel.
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            state.menuOpen = true
            state.loadMenuDayRows()
        }
        .onDisappear {
            state.menuOpen = false
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            Text("Sidekick").font(.headline)
            Spacer()
            timezoneButton
            statusDot
        }
    }

    private var timezoneButton: some View {
        Menu {
            ForEach(state.tzOptionsList) { tz in
                Button {
                    state.setDisplayTimeZone(tz.id)
                } label: {
                    Label {
                        Text(tz.title)
                    } icon: {
                        if tz.id == state.displayTZ.id { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "globe").font(.caption2)
                Text(state.displayTZ.abbrev).font(.caption.weight(.medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Show times in this timezone")
    }

    private var statusDot: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(state.calendarGranted ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
            Text(state.calendarGranted ? "Calendars OK" : "Setup needed")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Plan (selected day)

    /// For today, everything that hasn't finished yet (by time); for other
    /// days, the full agenda. The list scrolls inside the popover on busy
    /// days.
    private var visibleRows: [MeetingRow] {
        if state.menuFmt.isSameDay(state.menuDay, Date()) {
            let now = Date()
            return state.menuDayRows.filter { $0.end >= now }
        }
        return state.menuDayRows
    }

    private var dayTitle: String {
        let fmt = state.menuFmt
        let now = Date()
        if fmt.isSameDay(state.menuDay, now) { return "Today" }
        if let tomorrow = fmt.day(byAdding: 1, to: fmt.startOfDay(for: now)),
           fmt.isSameDay(state.menuDay, tomorrow) { return "Tomorrow" }
        return fmt.dayLabel(state.menuDay)
    }

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Button { state.shiftMenuDay(-1) } label: {
                    Image(systemName: "chevron.left").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("Previous day")

                Text(dayTitle).font(.subheadline.weight(.semibold))

                Button { state.shiftMenuDay(1) } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .help("Next day")

                if !state.menuFmt.isSameDay(state.menuDay, Date()) {
                    Button("Today") { state.jumpMenuToToday() }
                        .font(.caption2)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                Spacer()
                Text("\(state.menuDayRows.count) \(state.menuDayRows.count == 1 ? "meeting" : "meetings")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if state.menuDayRows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock").font(.title2).foregroundStyle(.secondary)
                    Text(state.calendarGranted ? "Nothing scheduled" : "Set up calendars to see meetings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 18)
            } else {
                // Fills the popover's leftover height; the four preview rows
                // normally fit without scrolling.
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleRows.enumerated()), id: \.element.id) { idx, row in
                            PlanRow(row: row)
                            if idx < visibleRows.count - 1 {
                                Divider().padding(.leading, 11)
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: - Notes

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if state.notifDBOK == false {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                    Text("Capture paused — grant Full Disk Access.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Open Privacy…") { state.openSystemSettings() }
                        .font(.caption2)
                        .buttonStyle(.borderless)
                }
            }

            if visibleNotes.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "note.text").font(.title2).foregroundStyle(.secondary)
                    Text(state.notes.isEmpty
                         ? "No notes yet — captured Teams/chat messages appear here."
                         : "All notes are completed — nice work!")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 18)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(visibleNotes) { note in
                            NoteCard(note: note)
                                .contextMenu {
                                    Button("Delete", role: .destructive) {
                                        state.deleteNote(Int64(note.id))
                                    }
                                }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }

            if !state.completedNotes.isEmpty {
                Button {
                    withAnimation(.snappy) { showCompletedNotes.toggle() }
                } label: {
                    Text(showCompletedNotes
                         ? "Hide \(state.completedNotes.count) completed"
                         : "Show \(state.completedNotes.count) completed")
                        .font(.caption2)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                TextField("Add a note…", text: $newNoteText)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .onSubmit(addNote)
                Button {
                    addNote()
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title3)
                }
                .buttonStyle(.borderless)
                .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Summarise with the local model and add to notes")
            }
        }
    }

    private func addNote() {
        let text = newNoteText
        newNoteText = ""
        Task { await state.addManualNote(text) }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle()
                    .fill(state.llmOK == true ? Color.green : (state.llmOK == false ? Color.red : Color.gray))
                    .frame(width: 7, height: 7)
                Text(state.llmOK == true ? "Model online" : (state.llmOK == false ? "Model offline" : "Checking…"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer()

                Menu {
                Button("Sync calendars now") {
                    Task { await state.syncNow(manual: true) }
                }
                Button("Morning briefing (today)") {
                    Task { await state.runWalkthrough(.morning, notify: false) }
                    openWindow(id: "main")
                }
                Button("Evening briefing (tomorrow)") {
                    Task { await state.runWalkthrough(.evening, notify: false) }
                    openWindow(id: "main")
                }
                Divider()
                Button("Open Sidekick") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                } label: {
                    Image(systemName: "ellipsis.circle").font(.body)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sync, briefings, open main window")

                Button("Quit") { NSApp.terminate(nil) }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("q")
            }

            // Credit row: author, GitHub, license, version.
            HStack(spacing: 6) {
                Text("Made by Rajeshwaran R")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button {
                    NSWorkspace.shared.open(URL(string: "https://github.com/rajeshwrn")!)
                } label: {
                    Image(systemName: "link").font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("github.com/rajeshwrn")
                Text("·").font(.caption2).foregroundStyle(.quaternary)
                Text("MIT licensed")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)

                Spacer()

                Text("v0.3.0-alpha").font(.caption2).foregroundStyle(.quaternary)
            }
        }
    }
}

// ---------------------------------------------------------------------------
// One meeting in the day plan: coloured status bar, time range in the display
// timezone, title, response status, calendar badges, join + copy actions.
// ---------------------------------------------------------------------------

struct PlanRow: View {
    let row: MeetingRow
    @EnvironmentObject var state: AppState

    private var fmt: DayFmt { state.menuFmt }

    private var statusColor: Color {
        switch row.status {
        case .accepted:   return .green
        case .declined:   return .red
        case .tentative:  return .orange
        case .organizer:  return .purple
        case .noResponse: return .secondary
        case .unknown:    return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(statusColor)
                .frame(width: 3)
                .padding(.vertical, 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.isAllDay ? "All-day" : "\(fmt.time(row.start)) – \(fmt.time(row.end))")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(row.title).font(.callout.weight(.medium)).lineLimit(2)
                HStack(spacing: 6) {
                    Label(row.status.label, systemImage: row.status.symbol)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                    ForEach(row.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(badge == "G" ? Color.blue.opacity(0.2) : Color.indigo.opacity(0.2),
                                        in: Capsule())
                            .foregroundStyle(badge == "G" ? Color.blue : Color.indigo)
                    }
                }
            }

            Spacer()

            if let link = row.link {
                Button {
                    NSWorkspace.shared.open(link)
                } label: {
                    Label("Join", systemImage: "video.fill").font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Menu {
                Button("Copy title") { copy(row.title) }
                if let link = row.link {
                    Button("Copy link") { copy(link.absoluteString) }
                }
                Button("Copy time range") {
                    copy(row.isAllDay
                         ? "\(fmt.dayLabel(row.start)) (all-day)"
                         : "\(fmt.time(row.start)) – \(fmt.time(row.end)) \(state.displayTZ.abbrev)")
                }
            } label: {
                Image(systemName: "ellipsis").font(.caption)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.vertical, 5)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
