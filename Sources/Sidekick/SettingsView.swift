import SwiftUI

private extension AppSettings {
    /// Bridge for [String] <-> comma-separated text fields.
    var watchedAppIDsString: String {
        get { watchedAppIDs.joined(separator: ", ") }
        set {
            watchedAppIDs = newValue
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var morningText = ""
    @State private var eveningText = ""
    @State private var timeError: String? = nil
    @State private var showTZSheet = false
    @State private var editingModel = false

    var body: some View {
        Form {
            Section("Local model") {
                TextField("Base URL", text: bindingFor(\.llmBaseURL))
                    .onSubmit { Task { await state.refreshModels() } }
                HStack(spacing: 6) {
                    Menu {
                        ForEach(state.modelChoices, id: \.self) { model in
                            Button {
                                state.settings.llmModel = model
                                state.persist()
                            } label: {
                                Label {
                                    Text(model)
                                } icon: {
                                    if model == state.settings.llmModel {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(state.settings.llmModel)
                                .lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.down")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .frame(maxWidth: 260, alignment: .leading)
                    .help("Pick a model served by the server (/v1/models)")

                    Button {
                        editingModel.toggle()
                    } label: {
                        Image(systemName: editingModel ? "checkmark.circle.fill" : "pencil")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(editingModel ? Color.green : Color.secondary)
                    .help(editingModel ? "Done editing the model name" : "Type the model name manually")

                    Button {
                        Task { await state.refreshModels() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Reload the model list from the server")
                }
                if editingModel {
                    TextField("Model id", text: bindingFor(\.llmModel))
                }
                HStack {
                    Button("Test connection") {
                        Task { await state.testLLM() }
                    }
                    if let ok = state.llmOK {
                        Label(ok ? "Online" : "Offline", systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(ok ? .green : .red)
                            .font(.callout)
                    }
                }
                if !state.llmDetail.isEmpty {
                    Text(state.llmDetail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                Text("An OpenAI-compatible local server (e.g. llama-server, LM Studio) at 127.0.0.1:8000. Everything stays on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Walkthrough schedule") {
                HStack {
                    Text("Morning briefing (today's meetings)")
                    Spacer()
                    TextField("10:00", text: $morningText)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { commitTimes() }
                }
                HStack {
                    Text("Evening briefing (tomorrow's meetings)")
                    Spacer()
                    TextField("18:00", text: $eveningText)
                        .frame(width: 70)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { commitTimes() }
                }
                if let timeError {
                    Text(timeError).font(.caption).foregroundStyle(.red)
                }
                Text("All meetings are listed regardless of whether you accepted them.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Display timezones") {
                ForEach(state.settings.tzOptions, id: \.self) { id in
                    HStack {
                        Image(systemName: id.isEmpty ? "desktopcomputer" : "globe")
                            .foregroundStyle(.secondary)
                        Text(TZOption.label(for: id))
                        Spacer()
                        Text(TZOption(id: id).abbrev)
                            .font(.caption).foregroundStyle(.secondary)
                        Button {
                            state.removeTZOption(id)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red.opacity(0.8))
                        .disabled(state.settings.tzOptions.count <= 1)
                        .help("Remove from the popover switcher")
                    }
                }
                Button {
                    showTZSheet = true
                } label: {
                    Label("Add timezone…", systemImage: "plus.circle")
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
                TextField("Watched app IDs",
                          text: Binding(
                              get: { state.settings.watchedAppIDs.joined(separator: ", ") },
                              set: { newValue in
                                  state.settings.watchedAppIDs = newValue
                                      .split(separator: ",")
                                      .map { $0.trimmingCharacters(in: .whitespaces) }
                                      .filter { !$0.isEmpty }
                                  state.persist()
                              }),
                          prompt: Text("bundle IDs, comma-separated"))
                Text("Defaults: com.microsoft.teams2 (Teams), com.microsoft.edgemac (Edge / GChat PWA), com.google.Chrome, com.brave.Browser.")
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
        }
        .formStyle(.grouped)
        .onAppear {
            morningText = state.settings.morningTime
            eveningText = state.settings.eveningTime
            if state.llmModels.isEmpty { Task { await state.refreshModels() } }
        }
    }

    // MARK: - Bindings

    private func bindingFor<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { state.settings[keyPath: keyPath] },
            set: { state.settings[keyPath: keyPath] = $0; state.persist() }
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

    private func commitTimes() {
        guard let m = TimeSlot.parse(morningText), let e = TimeSlot.parse(eveningText) else {
            timeError = "Use HH:mm (24-hour), e.g. 10:00 or 18:30"
            return
        }
        timeError = nil
        state.settings.morningTime = String(format: "%02d:%02d", m.hour, m.minute)
        state.settings.eveningTime = String(format: "%02d:%02d", e.hour, e.minute)
        morningText = state.settings.morningTime
        eveningText = state.settings.eveningTime
        state.persist()
    }
}