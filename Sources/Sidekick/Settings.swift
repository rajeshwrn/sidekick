import Foundation

/// Persisted user settings (JSON at ~/Library/Application Support/Sidekick/settings.json).
struct AppSettings: Codable {
    // Local LLM (OpenAI-compatible server, e.g. llama-server / LM Studio)
    var llmBaseURL: String = "http://127.0.0.1:8000"
    var llmModel: String = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"

    // Calendar sync
    var syncIntervalSec: Int = 120
    var blockerTemplate: String = "I am busy — {title}"
    var autoRemoveBlockers: Bool = true
    var includeUnanswered: Bool = false
    var myEmail: String = ""
    var googleCalendarIDs: [String] = []   // empty = auto-detect
    var outlookCalendarIDs: [String] = []  // empty = auto-detect

    // Walkthrough schedule (local time, "HH:mm")
    var morningTime: String = "10:00"   // summarizes *today*
    var eveningTime: String = "18:00"   // summarizes *tomorrow*

    // Display timezone for the menu popover ("": system local; or a
    // TimeZone identifier such as UTC / Asia/Kolkata / Europe/Berlin)
    var displayTimeZone: String = ""
    // Zones the user enabled in the popover switcher ("" = system local).
    // Default: system time only; more can be added/removed in Settings.
    var tzOptions: [String] = [""]

    // Notification capture (Teams / browser chat PWAs / ...)
    var notifyPollSec: Int = 30
    var watchedAppIDs: [String] = [
        "com.microsoft.teams2",
        "com.microsoft.edgemac",
        "com.google.Chrome",
        "com.brave.Browser",
    ]

    var launchAtLogin: Bool = false

    // Local-data auto-cleanup: keep the on-disk DB bounded. Default retention:
    // 30 days; captured notifications, notes, checklists and sync logs older
    // than that are deleted when enabled. Calendar events are never deleted.
    var autoClean: Bool = true
    var retentionDays: Int = 30
}

struct SettingsStore {
    static let dir: URL = {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Sidekick", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static var settingsURL: URL { dir.appendingPathComponent("settings.json") }
    static var dbURL: URL { dir.appendingPathComponent("sidekick.db") }

    static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              var s = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        // Forward-compat: fill any new fields with defaults by re-encoding through defaults
        let defaults = AppSettings()
        if s.llmBaseURL.isEmpty { s.llmBaseURL = defaults.llmBaseURL }
        if s.llmModel.isEmpty { s.llmModel = defaults.llmModel }
        if s.syncIntervalSec < 30 { s.syncIntervalSec = defaults.syncIntervalSec }
        if s.notifyPollSec < 10 { s.notifyPollSec = defaults.notifyPollSec }
        if ![7, 30, 90, 365].contains(s.retentionDays) { s.retentionDays = defaults.retentionDays }
        if s.blockerTemplate.isEmpty { s.blockerTemplate = defaults.blockerTemplate }
        // Timezone migration: seed the option list; keep a previously selected
        // zone visible so an upgrade never hides the user's choice.
        if s.tzOptions.isEmpty { s.tzOptions = [""] }
        if !s.tzOptions.contains(s.displayTimeZone) {
            s.tzOptions.append(s.displayTimeZone)
            if s.tzOptions.count > 1 && s.tzOptions.first != "" { s.tzOptions.insert("", at: 0) }
        }
        return s
    }

    static func save(_ s: AppSettings) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(s) else { return }
        try? data.write(to: settingsURL, options: .atomic)
    }
}

/// Helpers for "HH:mm" strings.
enum TimeSlot {
    static func parse(_ s: String) -> (hour: Int, minute: Int)? {
        let parts = s.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    static func date(on day: Date, hour: Int, minute: Int, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }
}