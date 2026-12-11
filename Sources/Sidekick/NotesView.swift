import SwiftUI

struct NotesView: View {
    @EnvironmentObject var state: AppState
    @State private var showAddSheet = false
    @State private var newNoteText = ""
    @State private var showCompleted = false

    private var apps: [String] {
        var list = ["all"]
        for app in state.db.distinctApps() where app != "all" {
            list.append(app)
        }
        return list
    }

    /// Notes shown in the list: completed ones (all checklist items done)
    /// are hidden until revealed, so finished business drops out of sight.
    private var visibleNotes: [SidekickDB.NoteRow] {
        showCompleted ? state.notes : state.activeNotes
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search notes…", text: $state.noteSearch)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { state.refreshNotes() }
                    .onChange(of: state.noteSearch) { _, _ in
                        state.refreshNotes()
                    }
                Picker("", selection: $state.noteAppFilter) {
                    ForEach(apps, id: \.self) { app in
                        Text(app == "all" ? "All apps" : shortApp(app)).tag(app)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
                .onChange(of: state.noteAppFilter) { _, _ in state.refreshNotes() }

                Button {
                    showAddSheet = true
                } label: {
                    Label("Add note", systemImage: "plus")
                }
            }
            .padding(10)

            if !state.completedNotes.isEmpty {
                Button {
                    withAnimation(.snappy) { showCompleted.toggle() }
                } label: {
                    Text(showCompleted
                         ? "Hide \(state.completedNotes.count) completed"
                         : "Show \(state.completedNotes.count) completed")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            if state.notifDBOK == false {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("Teams/chat capture is paused: grant Sidekick Full Disk Access to read notifications.")
                        .font(.caption)
                    Button("Open Privacy…") { state.openSystemSettings() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.1))
            }

            List {
                ForEach(visibleNotes) { note in
                    NoteCard(note: note)
                        .contextMenu {
                            Button("Delete", role: .destructive) {
                                state.deleteNote(Int64(note.id))
                            }
                        }
                }
            }
            .listStyle(.inset)
            .overlay {
                if visibleNotes.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "note.text").font(.largeTitle).foregroundStyle(.secondary)
                        Text(state.notes.isEmpty
                             ? "No notes yet.\nMessages captured from Teams/chat will appear here with AI summaries and checklists."
                             : "All notes are completed — nice work!")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add a note").font(.headline)
                Text("The local model will summarize it and suggest a checklist.")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $newNoteText)
                    .font(.body)
                    .frame(height: 160)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                HStack {
                    Button("Cancel") { showAddSheet = false; newNoteText = "" }
                    Spacer()
                    Button("Save") {
                        let text = newNoteText
                        showAddSheet = false
                        newNoteText = ""
                        Task { await state.addManualNote(text) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(16)
            .frame(width: 480)
        }
    }

    private func shortApp(_ id: String) -> String {
        if id == "manual" { return "Manual" }
        if id.contains("teams") { return "Teams" }
        if id.contains("edge") { return "Edge" }
        if id.contains("Chrome") { return "Chrome" }
        if id.contains("Brave") { return "Brave" }
        return id
    }
}

struct NoteCard: View {
    let note: SidekickDB.NoteRow
    @EnvironmentObject var state: AppState
    @State private var expanded = false
    @State private var showDone = false

    private var pendingItems: [SidekickDB.CheckItem] { note.checklist.filter { !$0.done } }
    private var doneItems: [SidekickDB.CheckItem] { note.checklist.filter { $0.done } }

    private var appName: String {
        if note.appID == "manual" { return "Manual" }
        if note.appID.contains("teams") { return "Teams" }
        if note.appID.contains("edge") { return "Edge" }
        return note.appID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(note.ts, style: .time)
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                Text(appName)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                Text(note.source)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let eventRef = note.eventRef {
                    Label(eventRef.components(separatedBy: "|").last ?? "linked",
                          systemImage: "link")
                        .font(.caption2)
                        .foregroundStyle(.purple)
                        .lineLimit(1)
                }
                Spacer()
                if !note.actionable {
                    Text("raw").font(.caption2).foregroundStyle(.tertiary)
                }
                Button(role: .destructive) {
                    state.deleteNote(Int64(note.id))
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Delete note")
            }

            Text(note.summary)
                .font(.callout)
                .textSelection(.enabled)

            if !note.checklist.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    // Done items stay out of the list until revealed.
                    ForEach(pendingItems) { item in
                        ChecklistRow(item: item)
                    }
                    if !doneItems.isEmpty {
                        Button {
                            withAnimation(.snappy) { showDone.toggle() }
                        } label: {
                            Text(showDone
                                 ? "Hide \(doneItems.count) done"
                                 : "Show \(doneItems.count) done")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        if showDone {
                            ForEach(doneItems) { item in
                                ChecklistRow(item: item)
                            }
                        }
                    }
                }
            }

            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                Text(expanded ? "Hide original" : "Show original")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)

            if expanded {
                Text(note.raw)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.vertical, 4)
    }
}

/// One checklist line: tickable text + delete button.
private struct ChecklistRow: View {
    let item: SidekickDB.CheckItem
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 4) {
            Toggle(isOn: Binding(
                get: { item.done },
                set: { state.setChecklistDone(item.id, done: $0) }
            )) {
                Text(item.text)
                    .font(.caption)
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? .secondary : .primary)
            }
            .toggleStyle(.checkbox)
            Button {
                state.deleteChecklistItem(item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tertiary)
            .help("Delete item")
        }
    }
}