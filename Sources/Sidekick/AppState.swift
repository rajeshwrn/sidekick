import Foundation
import EventKit
import UserNotifications
import ServiceManagement
import AppKit

// ---------------------------------------------------------------------------
// AppState: wires calendars, LLM, notification capture, walkthroughs and the
// local database together. Owns all background loops.
// ---------------------------------------------------------------------------

@MainActor
final class AppState: ObservableObject {
    static private(set) var shared: AppState!

    // MARK: - Services

    let db: SidekickDB
    let calendar = CalendarEngine()
    let watcher = NotificationWatcher()

    var llm: LLMClient {
        LLMClient(baseURL: settings.llmBaseURL, model: settings.llmModel)
    }

    // MARK: - Published state

    @Published var settings: AppSettings

    @Published var calendarGranted = false
    @Published var calendarAuthorizationRaw = "unknown"
    @Published var calendars: [CalendarRef] = []
    @Published var lastSync: Date?
    @Published var lastOutcome: SyncOutcome?

    @Published var todayRows: [MeetingRow] = []
    @Published var tomorrowRows: [MeetingRow] = []
    @Published var selectedDay = 0            // 0 = today, 1 = tomorrow
    @Published var briefings: [Int: BriefingResult] = [:]

    @Published var notes: [SidekickDB.NoteRow] = []
    @Published var noteSearch = ""
    @Published var noteAppFilter = "all"
    @Published var captured24h = 0

    @Published var llmOK: Bool? = nil
    @Published var llmDetail = ""
    @Published var llmModels: [String] = []
    @Published var notifDBOK: Bool? = nil

    /// Apps installed on this Mac, offered by the "Watched apps" picker in
    /// Settings. Scanned once when the settings window first appears.
    struct InstalledApp: Identifiable, Hashable {
        var id: String { bundleID }
        let bundleID: String
        let name: String
    }
    @Published var installedApps: [InstalledApp] = []

    @Published var setupSheetPresented = false
    @Published var pendingFocusDay: Int? = nil

    // MARK: - Menu popover (mini month calendar + day plan + notes)

    @Published var menuOpen = false
    @Published var menuTab = 0                        // 0 = plan, 1 = notes
    @Published var menuDay = Date()                   // selected day (start, display tz)
    @Published var menuDayRows: [MeetingRow] = []
    @Published var tzTick = 0                         // bumped when display tz changes

    /// Zones enabled in the popover switcher (settings-managed; default: system).
    var tzOptionsList: [TZOption] { settings.tzOptions.map { TZOption(id: $0) } }

    /// The zone currently used for display; falls back to system local when the
    /// stored id is no longer enabled.
    var displayTZ: TZOption {
        let id = settings.tzOptions.contains(settings.displayTimeZone)
            ? settings.displayTimeZone
            : TZOption.system.id
        return TZOption(id: id)
    }
    var menuFmt: DayFmt { DayFmt(timeZone: displayTZ.zone) }

    var selectedRows: [MeetingRow] { selectedDay == 0 ? todayRows : tomorrowRows }
    var selectedBriefing: BriefingResult? { briefings[selectedDay] }

    var setupRequired: Bool {
        !calendarGranted || !hasGoogleSide || !hasOutlookSide
    }
    var hasGoogleSide: Bool { calendars.contains { $0.side == .google } }
    var hasOutlookSide: Bool { calendars.contains { $0.side == .outlook } }

    var nextMeeting: MeetingRow? {
        let now = Date()
        return (todayRows + tomorrowRows).first { $0.end >= now }
    }

    // MARK: - Init / start

    private var tasks: [Task<Void, Never>] = []

    init() {
        let settings = SettingsStore.load()
        self.settings = settings
        do {
            db = try SidekickDB(path: SettingsStore.dbURL.path)
        } catch {
            Log.error("DB open failed: \(error) — falling back to memory")
            // swiftlint:disable:next force_try
            db = try! SidekickDB(path: ":memory:")
        }
        let fmt = DayFmt(timeZone: TimeZone(identifier: settings.displayTimeZone))
        menuDay = fmt.startOfDay(for: Date())
        AppState.shared = self
    }

    func start() {
        Task { await bootstrap() }
        tasks.append(Task { await self.syncLoop() })
        tasks.append(Task { await self.meetingsLoop() })
        tasks.append(Task { await self.notificationLoop() })
        tasks.append(Task { await self.scheduleLoop() })
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
    }

    // MARK: - Bootstrap & checks

    func bootstrap() async {
        await ensureCalendarAccess(promptIfPossible: true)
        refreshCalendarList()
        notifDBOK = watcher.canRead()
        await testLLM(quiet: true)
        captured24h = db.notificationCountSince(Date().addingTimeInterval(-86_400))
        await syncNow()
        refreshMeetings()
        refreshNotes()
        runCleanupIfNeeded()
        Log.info("Bootstrap complete. Calendars: \(calendars.count), granted: \(calendarGranted), FDA: \(notifDBOK == true)")
        for c in calendars {
            Log.info("  calendar [\(c.side?.rawValue ?? "unassigned")] source=\(c.source) title=\(c.title)")
        }
    }

    func ensureCalendarAccess(promptIfPossible: Bool) async {
        let status = calendar.authorization
        switch status {
        case .fullAccess, .authorized:
            calendarGranted = true
        case .notDetermined where promptIfPossible:
            let granted = await calendar.requestAccess()
            calendarGranted = granted
            Log.info("Calendar access request → \(granted)")
        default:
            calendarGranted = false
        }
        calendarAuthorizationRaw = String(describing: calendar.authorization)
    }

    func refreshCalendarList() {
        calendars = calendar.describeCalendars()
    }

    func testLLM(quiet: Bool = false) async {
        let health = await llm.health()
        llmOK = health.ok
        llmDetail = health.detail
        if health.ok { llmModels = health.models }
        if !quiet { Log.info("LLM health: \(health.detail)") }
    }

    /// Re-fetch the model list from the OpenAI-compatible server.
    func refreshModels() async {
        llmModels = await llm.models()
    }

    /// Dropdown choices: server models first, current selection always present.
    var modelChoices: [String] {
        var list = llmModels
        if !list.contains(settings.llmModel) { list.insert(settings.llmModel, at: 0) }
        return list
    }

    // MARK: - Settings persistence

    func persist() {
        SettingsStore.save(settings)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            settings.launchAtLogin = on
            persist()
        } catch {
            Log.error("Launch at login failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Loops

    private func syncLoop() async {
        while !Task.isCancelled {
            let interval = UInt64(max(30, settings.syncIntervalSec))
            try? await Task.sleep(nanoseconds: interval * 1_000_000_000)
            if Task.isCancelled { return }
            if calendarGranted { await syncNow() }
        }
    }

    private func meetingsLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
            if Task.isCancelled { return }
            refreshMeetings()
            runCleanupIfNeeded()   // no-op unless 24 h passed
        }
    }

    private func notificationLoop() async {
        while !Task.isCancelled {
            let interval = UInt64(max(10, settings.notifyPollSec))
            try? await Task.sleep(nanoseconds: interval * 1_000_000_000)
            if Task.isCancelled { return }
            await processCapturedNotifications()
        }
    }

    private func scheduleLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 15 * 1_000_000_000)
            if Task.isCancelled { return }
            await checkSchedule()
        }
    }

    // MARK: - Calendar sync

    func syncNow(manual: Bool = false) async {
        guard calendarGranted else {
            if manual { setupSheetPresented = true }
            return
        }
        let outcome = await calendar.sync(settings: settings, db: db)
        lastOutcome = outcome
        lastSync = Date()
        if manual || !outcome.created.isEmpty || !outcome.removed.isEmpty {
            refreshMeetings()
        }
        if manual {
            Log.info("Manual sync: \(outcome.summary)")
        }
    }

    func refreshMeetings() {
        let cal = Calendar.current
        let now = Date()
        let todayStart = cal.startOfDay(for: now)
        let tomorrowStart = cal.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart
        let dayAfterStart = cal.date(byAdding: .day, value: 1, to: tomorrowStart) ?? tomorrowStart
        todayRows = calendar.meetings(dayStart: todayStart, dayEnd: tomorrowStart, settings: settings)
        tomorrowRows = calendar.meetings(dayStart: tomorrowStart, dayEnd: dayAfterStart, settings: settings)
        if menuOpen { loadMenuDayRows() }
    }

    // MARK: - Menu popover data

    /// Re-reads the selected day's meetings (cheap, single-day fetch).
    func loadMenuDayRows() {
        let start = menuFmt.startOfDay(for: menuDay)
        let end = menuFmt.day(byAdding: 1, to: start) ?? start.addingTimeInterval(86_400)
        menuDayRows = calendar.meetings(dayStart: start, dayEnd: end, settings: settings)
    }

    func selectMenuDay(_ date: Date) {
        menuDay = menuFmt.startOfDay(for: date)
        loadMenuDayRows()
    }

    func shiftMenuDay(_ delta: Int) {
        guard let next = menuFmt.day(byAdding: delta, to: menuDay) else { return }
        selectMenuDay(next)
    }

    func jumpMenuToToday() {
        menuDay = menuFmt.startOfDay(for: Date())
        loadMenuDayRows()
    }

    func setDisplayTimeZone(_ id: String) {
        settings.displayTimeZone = id
        persist()
        tzTick += 1
        jumpMenuToToday()
    }

    // MARK: - Timezone list management (Settings)

    func addTZOption(_ id: String) {
        guard !settings.tzOptions.contains(id) else { return }
        settings.tzOptions.append(id)
        persist()
    }

    func removeTZOption(_ id: String) {
        guard settings.tzOptions.count > 1 else { return }   // keep at least one zone
        settings.tzOptions.removeAll { $0 == id }
        if settings.displayTimeZone == id || !settings.tzOptions.contains(settings.displayTimeZone) {
            settings.displayTimeZone = settings.tzOptions.first ?? TZOption.system.id
            tzTick += 1
        }
        persist()
        jumpMenuToToday()
    }

    // MARK: - Walkthroughs

    private func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    func checkSchedule() async {
        let now = Date()

        if let t = TimeSlot.parse(settings.morningTime),
           let slot = TimeSlot.date(on: now, hour: t.hour, minute: t.minute),
           now >= slot, now.timeIntervalSince(slot) < 600,
           db.kv("fired_morning_\(dayKey(now))") == nil {
            db.setKV("fired_morning_\(dayKey(now))", String(now.timeIntervalSince1970))
            await runWalkthrough(.morning, notify: true)
        }

        if let t = TimeSlot.parse(settings.eveningTime),
           let slot = TimeSlot.date(on: now, hour: t.hour, minute: t.minute),
           now >= slot, now.timeIntervalSince(slot) < 600,
           db.kv("fired_evening_\(dayKey(now))") == nil {
            db.setKV("fired_evening_\(dayKey(now))", String(now.timeIntervalSince1970))
            await runWalkthrough(.evening, notify: true)
        }
    }

    func runWalkthrough(_ slot: WalkSlot, notify: Bool) async {
        let cal = Calendar.current
        let now = Date()
        let targetDay = cal.date(byAdding: .day, value: slot.dayOffset, to: now) ?? now
        let dayStart = cal.startOfDay(for: targetDay)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart

        let rows = calendar.meetings(dayStart: dayStart, dayEnd: dayEnd, settings: settings)
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        let dayLabel = slot == .morning ? "today (\(df.string(from: dayStart)))"
                                        : "tomorrow (\(df.string(from: dayStart)))"
        let result = await BriefingEngine.generate(dayLabel: dayLabel, rows: rows, llm: llm)
        briefings[slot.rawValue] = result
        refreshMeetings()
        if notify {
            await postWalkthroughNotification(slot: slot, count: rows.count, result: result)
        }
        Log.info("Walkthrough \(slot) generated (\(rows.count) meetings, LLM: \(result.usedLLM))")
    }

    private func postWalkthroughNotification(slot: WalkSlot, count: Int, result: BriefingResult) async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])

        let content = UNMutableNotificationContent()
        let noun = count == 1 ? "meeting" : "meetings"
        content.title = slot == .morning
            ? "\(slot.title) — \(count) \(noun) today"
            : "\(slot.title) — \(count) \(noun) tomorrow"
        let overview = result.text
            .components(separatedBy: "\n").first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") })?
            .trimmingCharacters(in: .whitespaces) ?? "Open Sidekick for details."
        content.body = String(overview.prefix(160))
        content.userInfo = ["day": slot.rawValue]
        content.sound = .default

        let request = UNNotificationRequest(identifier: "sidekick.walkthrough.\(UUID().uuidString)",
                                            content: content, trigger: nil)
        try? await center.add(request)
    }

    // MARK: - Notification capture

    func processCapturedNotifications() async {
        guard watcher.canRead() else {
            if notifDBOK != false {
                notifDBOK = false
                Log.warn("Notification DB unreadable — grant Full Disk Access to Sidekick")
            }
            return
        }
        notifDBOK = true

        if db.kv("notif_rec_id") == nil {
            // First run: seed the watermark so we don't ingest history.
            db.setKV("notif_rec_id", String(watcher.latestRecID()))
            return
        }
        let watermark = Int64(db.kv("notif_rec_id") ?? "0") ?? 0
        let fresh = watcher.pollNew(sinceRecID: watermark, watchList: Set(settings.watchedAppIDs))
        guard !fresh.isEmpty else { return }

        var maxID = watermark
        var inserted: [Int64] = []
        for m in fresh {
            maxID = max(maxID, m.recID)
            if let rowID = db.insertNotification(uuid: m.uuid, appID: m.appID, ts: m.ts,
                                                 title: m.title, subtitle: m.subtitle, body: m.body) {
                inserted.append(rowID)
            }
        }
        db.setKV("notif_rec_id", String(maxID))
        captured24h = db.notificationCountSince(Date().addingTimeInterval(-86_400))
        Log.info("Captured \(fresh.count) notification(s) from \(Set(fresh.map(\.appID)).joined(separator: ", "))")
        guard !inserted.isEmpty else { return }
        await extractNotes()
    }

    private func extractNotes() async {
        let unprocessed = db.unprocessedNotifications(limit: 6)
        guard !unprocessed.isEmpty else { return }

        let msgs = unprocessed.map { row in
            CapturedMessage(
                recID: Int64(row["id"] as? Int ?? 0),
                uuid: row["uuid"] as? String ?? "",
                appID: row["app_id"] as? String ?? "",
                ts: Date(timeIntervalSince1970: row["ts"] as? Double ?? 0),
                title: row["title"] as? String ?? "",
                subtitle: row["subtitle"] as? String,
                body: row["body"] as? String ?? "")
        }
        let meetingTitles = (todayRows + tomorrowRows).map(\.title)

        do {
            let raw = try await llm.chat(
                system: NotificationProcessor.systemPrompt(),
                user: NotificationProcessor.userPrompt(batch: msgs, nearbyMeetings: meetingTitles),
                maxTokens: 900)
            guard let items = LLMClient.parseJSONArray(raw) else {
                saveFallbackNotes(msgs, unprocessed: unprocessed)
                return
            }
            for item in items {
                guard let idx = item["index"] as? Int, idx >= 0, idx < msgs.count else { continue }
                let isMessage = (item["is_message"] as? Bool) ?? true
                guard isMessage else { continue }
                let m = msgs[idx]
                let summary = (item["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let checklist = (item["checklist"] as? [String])?
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty } ?? []
                let meetingTitle = item["meeting"] as? String
                let eventRef = linkEvent(to: meetingTitle)
                let rawText = [m.title,
                               m.subtitle.map { "[\($0)]" },
                               m.body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
                db.insertNote(notificationID: Int64(unprocessed[idx]["id"] as? Int ?? 0),
                              ts: m.ts,
                              appID: m.appID,
                              source: m.subtitle ?? m.title,
                              summary: summary ?? String(m.title.prefix(100)),
                              raw: rawText,
                              actionable: true,
                              eventRef: eventRef,
                              checklist: checklist)
            }
            db.markNotificationsProcessed(unprocessed.map { Int64($0["id"] as? Int ?? 0) })
        } catch {
            Log.warn("Note extraction failed: \(error.localizedDescription) — storing raw")
            saveFallbackNotes(msgs, unprocessed: unprocessed)
        }
        refreshNotes()
    }

    private func saveFallbackNotes(_ msgs: [CapturedMessage], unprocessed: [[String: Any]]) {
        for (i, m) in msgs.enumerated() {
            let rawText = [m.title, m.body].filter { !$0.isEmpty }.joined(separator: "\n")
            db.insertNote(notificationID: Int64(unprocessed[i]["id"] as? Int ?? 0),
                          ts: m.ts,
                          appID: m.appID,
                          source: m.subtitle ?? m.title,
                          summary: String(rawText.prefix(120)),
                          raw: rawText,
                          actionable: false,
                          eventRef: nil,
                          checklist: [])
        }
        db.markNotificationsProcessed(unprocessed.map { Int64($0["id"] as? Int ?? 0) })
    }

    private func linkEvent(to meetingTitle: String?) -> String? {
        guard let meetingTitle, !meetingTitle.isEmpty else { return nil }
        let target = CalendarEngine.normalizedTitle(meetingTitle)
        for row in todayRows + tomorrowRows {
            if CalendarEngine.normalizedTitle(row.title) == target
                || row.title.localizedCaseInsensitiveContains(meetingTitle) {
                return "\(row.id)|\(row.title)"
            }
        }
        return nil
    }

    func refreshNotes() {
        notes = db.notes(search: noteSearch,
                         appFilter: noteAppFilter == "all" ? nil : noteAppFilter)
    }

    // MARK: - Completed notes

    /// A note counts as completed once it has a checklist and every item
    /// is ticked off. Notes without checklists are never "completed".
    func isCompleted(_ note: SidekickDB.NoteRow) -> Bool {
        !note.checklist.isEmpty && note.checklist.allSatisfy { $0.done }
    }

    var completedNotes: [SidekickDB.NoteRow] { notes.filter { isCompleted($0) } }
    var activeNotes: [SidekickDB.NoteRow] { notes.filter { !isCompleted($0) } }

    func addManualNote(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var summary = String(trimmed.prefix(100))
        var checklist: [String] = []
        do {
            let raw = try await llm.chat(
                system: "You turn free-form notes into a short summary and a checklist. Reply with ONLY a JSON object: {\"summary\": \"...\", \"checklist\": [\"...\"]}. Summary at most 20 words. Checklist items are concrete tasks, max 6.",
                user: trimmed,
                maxTokens: 400)
            if let obj = LLMClient.parseJSONObject(raw) {
                summary = obj["summary"] as? String ?? summary
                checklist = (obj["checklist"] as? [String]) ?? []
            }
        } catch {
            Log.warn("Manual note LLM failed: \(error.localizedDescription)")
        }
        db.insertNote(notificationID: nil,
                      ts: Date(),
                      appID: "manual",
                      source: "Manual note",
                      summary: summary,
                      raw: trimmed,
                      actionable: true,
                      eventRef: nil,
                      checklist: checklist)
        refreshNotes()
    }

    func deleteNote(_ id: Int64) {
        db.deleteNote(id)
        refreshNotes()
    }

    func deleteChecklistItem(_ itemID: Int) {
        db.deleteChecklistItem(itemID)
        refreshNotes()
    }

    // MARK: - Local-data auto-cleanup

    /// Deletes captured local data older than the configured retention,
    /// at most once per day (or immediately when `force`).
    func runCleanupIfNeeded(force: Bool = false) {
        guard settings.autoClean else { return }
        let now = Date().timeIntervalSince1970
        if !force,
           let last = db.kv("lastCleanup").flatMap(Double.init),
           now - last < 86_400 { return }
        db.setKV("lastCleanup", String(now))
        let cutoff = Date(timeIntervalSinceNow: -Double(settings.retentionDays) * 86_400)
        let removed = db.cleanup(before: cutoff)
        if removed > 0 {
            Log.info("Auto-cleanup removed \(removed) rows older than \(settings.retentionDays) days")
            refreshNotes()
        }
    }

    func setChecklistDone(_ itemID: Int, done: Bool) {
        db.setChecklistDone(itemID, done: done)
        // Keep published state consistent without a full reload cost
        if let dayIndex = notes.firstIndex(where: { note in note.checklist.contains { $0.id == itemID } }) {
            if let ci = notes[dayIndex].checklist.firstIndex(where: { $0.id == itemID }) {
                notes[dayIndex].checklist[ci].done = done
            }
        }
    }

    // MARK: - Misc helpers

    /// Scans the standard app folders for installed .app bundles and exposes
    /// them (name + bundle ID) to the Watched-apps picker. Watched IDs that
    /// aren't installed stay in the list so the configuration is never lost.
    func scanInstalledApps() {
        let fm = FileManager.default
        var dirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
        ]
        var seen = Set<String>()
        var list: [InstalledApp] = []
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir,
                                                          includingPropertiesForKeys: nil) else { continue }
            for url in items where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier,
                      !seen.contains(bundleID) else { continue }
                seen.insert(bundleID)
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                list.append(InstalledApp(bundleID: bundleID, name: name))
            }
        }
        for watchedID in settings.watchedAppIDs where !seen.contains(watchedID) {
            seen.insert(watchedID)
            list.append(InstalledApp(bundleID: watchedID, name: watchedID))
        }
        installedApps = list.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Toggles a bundle ID in the watched-app list (Settings → Chat capture).
    func toggleWatchedApp(_ bundleID: String) {
        if let i = settings.watchedAppIDs.firstIndex(of: bundleID) {
            settings.watchedAppIDs.remove(at: i)
        } else {
            settings.watchedAppIDs.append(bundleID)
        }
        persist()
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openGeneralSettings() {
        if let url = URL(string: "x-apple.systempreferences:") {
            NSWorkspace.shared.open(url)
        }
    }
}