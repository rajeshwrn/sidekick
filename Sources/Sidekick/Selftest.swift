// Headless diagnostics — run with:  ./build.sh && build/Sidekick.app/Contents/MacOS/Sidekick --selftest
// Verifies every subsystem without the GUI: DB, calendars, notification
// capture, and the local model.

import Foundation
import EventKit

@MainActor
enum SelftestRunner {
    static func run() async {
        print("== Sidekick selftest ==")
        print("date: \(Date())")

        // 1. Settings + DB
        let settings = SettingsStore.load()
        print("[1] settings ok — model=\(settings.llmModel) @ \(settings.llmBaseURL)")
        do {
            let db = try SidekickDB(path: SettingsStore.dbURL.path)
            _ = db.notificationCountSince(Date())
            print("[2] database ok — \(SettingsStore.dbURL.path)")
        } catch {
            print("[2] database FAILED: \(error)")
        }

        // 2. Calendars
        let engine = CalendarEngine()
        print("[3] calendar authorization: \(engine.authorization)")
        if engine.authorization == .notDetermined {
            let granted = await engine.requestAccess()
            print("    requestFullAccess → \(granted)")
        }
        if engine.hasAccess {
            let refs = engine.describeCalendars()
            print("[4] calendars (\(refs.count)):")
            for r in refs {
                print("    [\(r.side?.rawValue ?? "-")] \(r.source) / \(r.title)")
            }
            let cal = Calendar.current
            let now = Date()
            let todayStart = cal.startOfDay(for: now)
            let tomorrowStart = cal.date(byAdding: .day, value: 1, to: todayStart)!
            let dayAfter = cal.date(byAdding: .day, value: 1, to: tomorrowStart)!
            let today = engine.meetings(dayStart: todayStart, dayEnd: tomorrowStart, settings: settings)
            let tomorrow = engine.meetings(dayStart: tomorrowStart, dayEnd: dayAfter, settings: settings)
            print("[5] today: \(today.count) meetings, tomorrow: \(tomorrow.count) meetings")
            for r in (today + tomorrow).prefix(6) {
                let tf = DateFormatter()
                tf.dateStyle = .short
                tf.timeStyle = .short
                print("    \(tf.string(from: r.start)) \(r.title) [\(r.status.rawValue)] \(r.badges.joined(separator: "+"))")
            }
        } else {
            print("[4] no calendar access (grant it to the app bundle, then re-run)")
        }

        // 3. Notification capture
        let watcher = NotificationWatcher()
        let readable = watcher.canRead()
        print("[6] notification DB readable: \(readable) (\(NotificationWatcher.usernotedDBURL.path))")
        if readable {
            print("    latest rec_id: \(watcher.latestRecID())")
            let recent = watcher.pollNew(sinceRecID: 0,
                                         watchList: Set(settings.watchedAppIDs),
                                         limit: 8)
            print("[7] recent watched notifications: \(recent.count)")
            for m in recent.suffix(4) {
                print("    [\(m.appID)] \(m.title) — \(m.body.prefix(70).replacingOccurrences(of: "\n", with: " "))")
            }
        } else {
            print("    → grant Full Disk Access to the Sidekick binary (System Settings → Privacy & Security → Full Disk Access)")
        }

        // 4. Local model
        let llm = LLMClient(baseURL: settings.llmBaseURL, model: settings.llmModel)
        let health = await llm.health()
        print("[8] LLM health: \(health.ok ? "OK" : "FAIL") — \(health.detail)")
        if health.ok {
            let t0 = Date()
            do {
                let reply = try await llm.chat(system: "Reply with exactly: OK", user: "ping", maxTokens: 10)
                let dt = Date().timeIntervalSince(t0)
                print("[9] LLM chat ok in \(String(format: "%.1f", dt))s — reply: \(reply.prefix(60))")
            } catch {
                print("[9] LLM chat FAILED: \(error)")
            }
        }

        print("== done ==")
    }
}