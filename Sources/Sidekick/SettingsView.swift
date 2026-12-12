import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var showTZSheet = false
    @State private var editingModel = false

    var body: some View {
        Form {
            Section("Local model") {
                HStack(spacing: 6) {
                    TextField("Base URL", text: bindingFor(\.llmBaseURL))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await state.refreshModels() } }
                    Button {
                        Task { await state.refreshModels() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Reload the model list from the server")
                }
                HStack(spacing: 8) {
                    Picker("Model", selection: bindingFor(\.llmModel)) {
                        ForEach(state.modelChoices, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 280)
                    .help("Pick a model served by the server (/v1/models)")

                    Button {
                        editingModel.toggle()
                    } label: {
                        Image(systemName: editingModel ? "checkmark.circle.fill" : "pencil")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(editingModel ? Color.green : Color.secondary)
                    .help(editingModel ? "Done editing the model name" : "Type the model name manually")

                    Button("Test connection") {
                        Task { await state.testLLM() }
                    }
                    if let ok = state.llmOK {
                        Label(ok ? "Online" : "Offline", systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(ok ? .green : .red)
                            .font(.callout)
                    }
                }
                if editingModel {
                    TextField("Model id", text: bindingFor(\.llmModel))
                        .textFieldStyle(.roundedBorder)
                }
                if !state.llmDetail.isEmpty {
                    Text(state.llmDetail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                Text("An OpenAI-compatible local server (e.g. llama-server, LM Studio) at 127.0.0.1:8000. Pick a model from the list or type one with ✎. Everything stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Walkthrough schedule") {
                HStack {
                    Text("Morning briefing (today's meetings)")
                    Spacer()
                    DatePicker("", selection: timeBinding(\.morningTime),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .frame(width: 120)
                }
                HStack {
                    Text("Evening briefing (tomorrow's meetings)")
                    Spacer()
                    DatePicker("", selection: timeBinding(\.eveningTime),
                               displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .frame(width: 120)
                }
                Text("All meetings are listed regardless of whether you accepted them.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Display timezones") {
                HStack(spacing: 8) {
                    Text("Timezone chips in the popover header")
                    Spacer()
                    ForEach(state.settings.tzOptions, id: \.self) { id in
                        HStack(spacing: 4) {
                            Image(systemName: id.isEmpty ? "desktopcomputer" : "globe")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(id.isEmpty ? "System" : TZOption(id: id).abbrev)
                                .font(.callout)
                            if state.settings.tzOptions.count > 1 {
                                Button {
                                    state.removeTZOption(id)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(.caption2)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Remove \(TZOption.label(for: id)) from the popover switcher")
                            }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                        .help(TZOption.label(for: id))
                    }
                    Button {
                        showTZSheet = true
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Add a timezone to the popover switcher")
                }
                Text("Zones offered by the globe button in the menu popover. Default: system time only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .sheet(isPresented: $showTZSheet) {
                TZAddSheet(isPresented: $showTZSheet)
            }

            Section("Calendar sync") {
                Stepper(value: bindingFor(\.syncIntervalSec), in: 30...900, step: 30) {
                    Text("Sync interval: \(state.settings.syncIntervalSec)s")
                }
                TextField("Blocker title template", text: bindingFor(\.blockerTemplate))
                Text("{title} is replaced with the original meeting title.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Remove blockers when the original meeting disappears or is declined", isOn: bindingFor(\.autoRemoveBlockers))
                Toggle("Also mirror meetings I haven't responded to", isOn: bindingFor(\.includeUnanswered))
                TextField("My email(s), comma-separated", text: bindingFor(\.myEmail), prompt: Text("you@company.com"))
                Text("Helps recognize meetings you organized when calendar accounts don't flag them automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Chat capture (Teams / Google Chat via browser)") {
                Stepper(value: bindingFor(\.notifyPollSec), in: 10...300, step: 10) {
                    Text("Poll interval: \(state.settings.notifyPollSec)s")
                }
                HStack {
                    Image(systemName: state.notifDBOK == true ? "checkmark.circle.fill" : "lock.fill")
                        .foregroundStyle(state.notifDBOK == true ? .green : .orange)
                    Text(state.notifDBOK == true
                         ? "Notification capture active"
                         : "Grant Full Disk Access so Sidekick can read notifications locally")
                        .font(.callout)
                    Button("Open Privacy…") { state.openSystemSettings() }
                }
                Menu {
                    ForEach(state.installedApps) { app in
                        Button {
                            state.toggleWatchedApp(app.bundleID)
                        } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                if state.settings.watchedAppIDs.contains(app.bundleID) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Label("Watched apps (\(state.settings.watchedAppIDs.count))",
                              systemImage: "app.badge.checkmark")
                        Spacer()
                        Text(watchedSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .menuIndicator(.hidden)
                .help("Pick which apps' notifications Sidekick captures")
                Text("Sidekick reads notifications locally and only keeps messages from the apps you watch. Defaults: Teams, Edge, Chrome, Brave — preselected when installed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Local data cleanup") {
                Toggle("Auto-clean old captured data", isOn: Binding(
                    get: { state.settings.autoClean },
                    set: { on in
                        state.settings.autoClean = on
                        state.persist()
                        if on { state.runCleanupIfNeeded(force: true) }
                    }
                ))
                Picker("Keep data for", selection: bindingFor(\.retentionDays)) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                }
                Text("When enabled, captured notifications, notes, checklists and sync logs older than the retention are deleted from the local database. Calendar events are never deleted.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("System") {
                Toggle("Launch Sidekick at login", isOn: Binding(
                    get: { state.settings.launchAtLogin },
                    set: { state.setLaunchAtLogin($0) }
                ))
                HStack {
                    Text("Calendar access")
                    Spacer()
                    Label(state.calendarGranted ? "Granted" : "Not granted",
                          systemImage: state.calendarGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(state.calendarGranted ? .green : .orange)
                    Button("Re-check") {
                        Task {
                            await state.ensureCalendarAccess(promptIfPossible: true)
                            state.refreshCalendarList()
                        }
                    }
                }
                Text("Logs: ~/Library/Logs/Sidekick/sidekick.log").font(.caption).foregroundStyle(.tertiary)
            }

            Section("About") {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sidekick").font(.headline)
                        Text("v0.3.0-alpha · your calendars, perfectly in sync — entirely on your Mac")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(URL(string: "https://github.com/rajeshwrn/sidekick")!)
                    } label: {
                        Label("GitHub", systemImage: "link")
                    }
                }
                HStack {
                    Label("Made with AI", systemImage: "sparkles")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(URL(string: "https://github.com/rajeshwrn/sidekick")!)
                    } label: {
                        Text("github.com/rajeshwrn/sidekick").font(.caption)
                    }
                    .buttonStyle(.link)
                }
                HStack {
                    Text("Licensed under the MIT License")
                        .font(.callout)
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(URL(string: "https://github.com/rajeshwrn/sidekick/blob/main/LICENSE")!)
                    } label: {
                        Text("View license").font(.caption)
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if state.installedApps.isEmpty { state.scanInstalledApps() }
            if state.llmModels.isEmpty { Task { await state.refreshModels() } }
        }
    }

    // MARK: - Watched apps

    /// Short caption for the Watched-apps picker: friendly names of what is
    /// currently watched, e.g. "Teams, Chrome +2 more".
    private var watchedSummary: String {
        let names = state.settings.watchedAppIDs.map { id in
            state.installedApps.first(where: { $0.bundleID == id })?.name ?? id
        }
        guard !names.isEmpty else { return "none" }
        if names.count <= 2 { return names.joined(separator: ", ") }
        return names.prefix(2).joined(separator: ", ") + " +\(names.count - 2) more"
    }

    // MARK: - Bindings

    private func bindingFor<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { state.settings[keyPath: keyPath] = $0; state.persist() }
        )
    }

    /// Bridges a stored "HH:mm" string to a Date for the time pickers; every
    /// change is written straight back to settings (edit = save).
    private func timeBinding(_ keyPath: WritableKeyPath<AppSettings, String>) -> Binding<Date> {
        Binding(
            get: {
                guard let t = TimeSlot.parse(state.settings[keyPath: keyPath]) else { return Date() }
                return Calendar.current.date(bySettingHour: t.hour, minute: t.minute,
                                             second: 0, of: Date()) ?? Date()
            },
            set: { newValue in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                state.settings[keyPath: keyPath] =
                    String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
                state.persist()
            }
        )
    }

    // MARK: - Timezone picker

    private struct TZAddSheet: View {
        @EnvironmentObject var state: AppState
        @Binding var isPresented: Bool
        @State private var query = ""

        private var matches: [String] {
            TimeZone.knownTimeZoneIdentifiers
                .filter { !state.settings.tzOptions.contains($0) }
                .filter { query.isEmpty || $0.lowercased().contains(query.lowercased()) }
                .sorted()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add timezone").font(.headline)
                TextField("Search zones (e.g. Kolkata)…", text: $query)
                    .textFieldStyle(.roundedBorder)
                List {
                    ForEach(matches.prefix(300), id: \.self) { id in
                        Button {
                            state.addTZOption(id)
                            isPresented = false
                        } label: {
                            HStack {
                                Text(TZOption.label(for: id))
                                Spacer()
                                Text(TZOption(id: id).abbrev)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Spacer()
                    Button("Done") { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(16)
            .frame(width: 420, height: 480)
        }
    }
}