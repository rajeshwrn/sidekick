import SwiftUI
import AppKit

struct MainView: View {
    @EnvironmentObject var state: AppState
    @State private var selectedTab = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $selectedTab) {
                TimelineView()
                    .tabItem { Label("Timeline", systemImage: "calendar") }
                    .tag(0)
                SyncView()
                    .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
                    .tag(1)
                NotesView()
                    .tabItem { Label("Notes", systemImage: "note.text") }
                    .tag(2)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(3)
            }

            Divider()

            // Slim credit bar: author, GitHub, license, version.
            HStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                Text("Sidekick v0.3.0-alpha")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.quaternary)
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(.tertiary)
                Text("Made with AI")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button {
                    NSWorkspace.shared.open(URL(string: "https://github.com/rajeshwrn/sidekick")!)
                } label: {
                    Text("GitHub").font(.caption2)
                }
                .buttonStyle(.link)
                Text("·").foregroundStyle(.quaternary)
                Text("MIT licensed · 100% local")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .sheet(isPresented: $state.setupSheetPresented) {
            SetupView()
                .environmentObject(state)
        }
        .onAppear {
            if let day = state.pendingFocusDay {
                selectedTab = 0
                state.selectedDay = day
                state.pendingFocusDay = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sidekickOpenMain)) { _ in
            if let day = state.pendingFocusDay {
                selectedTab = 0
                state.selectedDay = day
                state.pendingFocusDay = nil
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Timeline
// ---------------------------------------------------------------------------

struct TimelineView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $state.selectedDay) {
                    Text("Today").tag(0)
                    Text("Tomorrow").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)

                Spacer()

                Button {
                    Task { await state.runWalkthrough(state.selectedDay == 0 ? .morning : .evening, notify: false) }
                } label: {
                    Label("Regenerate briefing", systemImage: "sparkles")
                }
                .help("Re-run the local model over this day's meetings")

                Button {
                    state.refreshMeetings()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .padding(10)

            Divider()

            if let briefing = state.selectedBriefing {
                BriefingCard(briefing: briefing, day: state.selectedDay, state: state)
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
            }

            List {
                ForEach(state.selectedRows) { row in
                    MeetingRowView(row: row)
                }
            }
            .listStyle(.inset)
            .overlay {
                if state.selectedRows.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock").font(.largeTitle).foregroundStyle(.secondary)
                        Text(state.calendarGranted ? "No meetings this day" : "Set up calendars to see meetings")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct BriefingCard: View {
    let briefing: BriefingResult
    let day: Int
    @ObservedObject var state: AppState

    private var attributed: AttributedString {
        if let md = try? AttributedString(markdown: briefing.text,
                                           options: .init(interpretedSyntax: .inlineOnly)) {
            return md
        }
        return AttributedString(briefing.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(briefing.usedLLM ? "AI briefing" : "Briefing",
                      systemImage: briefing.usedLLM ? "sparkles" : "text.alignleft")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(briefing.usedLLM ? Color.purple : Color.secondary)
                Spacer()
                Text(briefing.generatedAt, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(briefing.text, forType: .string)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            ScrollView {
                Text(attributed)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct MeetingRowView: View {
    let row: MeetingRow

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
        HStack(alignment: .top, spacing: 10) {
            VStack {
                if row.isAllDay {
                    Text("All-day").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                } else {
                    Text(row.start, style: .time).font(.callout.weight(.medium))
                        .monospacedDigit()
                    Text(row.end, style: .time).font(.caption2).foregroundStyle(.tertiary).monospacedDigit()
                }
            }
            .frame(width: 64, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title).font(.body.weight(.medium)).lineLimit(2)
                HStack(spacing: 6) {
                    Label(row.status.label, systemImage: row.status.symbol)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                    if let organizer = row.organizer, !organizer.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(organizer).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let location = row.location, !location.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(location).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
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

            ForEach(row.badges, id: \.self) { badge in
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(badge == "G" ? Color.blue.opacity(0.2) : Color.indigo.opacity(0.2),
                                in: Capsule())
                    .foregroundStyle(badge == "G" ? Color.blue : Color.indigo)
            }
        }
        .padding(.vertical, 4)
    }
}