import EventKit
import Foundation

// ---------------------------------------------------------------------------
// Calendar engine (EventKit).
//
// Reads the Google-side and Outlook-side calendars that are connected to this
// Mac (System Settings → Internet Accounts), mirrors "my" meetings between
// them as busy-blockers, and produces the meeting lists used by the
// walkthrough / timeline.
// ---------------------------------------------------------------------------

struct CalendarRef: Codable, Identifiable, Hashable {
    enum Side: String, Codable { case google, outlook, ignored }
    let id: String        // EKCalendar.calendarIdentifier
    let title: String
    let source: String
    var side: Side?
}

enum MyStatus: String {
    case organizer, accepted, declined, tentative, noResponse, unknown

    var label: String {
        switch self {
        case .organizer:  return "You organized"
        case .accepted:   return "Accepted"
        case .declined:   return "Declined"
        case .tentative:  return "Tentative"
        case .noResponse: return "No response"
        case .unknown:    return "Not invited"
        }
    }

    var symbol: String {
        switch self {
        case .organizer:  return "crown.fill"
        case .accepted:   return "checkmark.circle.fill"
        case .declined:   return "xmark.circle.fill"
        case .tentative:  return "questionmark.circle.fill"
        case .noResponse: return "clock.fill"
        case .unknown:    return "questionmark"
        }
    }
}

struct MeetingRow: Identifiable, Hashable {
    let id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var status: MyStatus
    var organizer: String?
    var location: String?
    var link: URL?
    var badges: [String]          // ["G"], ["O"] or ["G", "O"]
    var calendarNames: [String]
}

struct SyncOutcome {
    var ranAt = Date()
    var googleEvents = 0
    var outlookEvents = 0
    var created: [String] = []
    var removed: [String] = []
    var errors: [String] = []

    var summary: String {
        var parts = ["\(created.count) blocker(s) created", "\(removed.count) removed"]
        if !errors.isEmpty { parts.append("\(errors.count) error(s)") }
        return parts.joined(separator: ", ")
    }
}

/// Marker embedded in blocker notes so we can recognize & clean up our own events.
enum SyncMarker {
    static let prefix = "[sidekick-sync]"

    static func notes(for src: EKEvent, fromSide: String) -> String {
        "\(prefix) src=\(src.eventIdentifier ?? "unknown")\nSynced from \(fromSide): \(src.title ?? "")"
    }

    static func isBlocker(_ event: EKEvent) -> Bool {
        sourceID(of: event) != nil
    }

    static func sourceID(of event: EKEvent) -> String? {
        guard let notes = event.notes, let r = notes.range(of: prefix) else { return nil }
        let rest = String(notes[r.upperBound...])
        guard let eq = rest.range(of: "src=") else { return nil }
        let token = rest[eq.upperBound...].split(separator: "\n").first.map(String.init) ?? ""
        return token.isEmpty ? nil : token
    }
}

final class CalendarEngine {
    let store = EKEventStore()
    static var didFocusDump = false

    // MARK: - Access

    var authorization: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    var hasAccess: Bool {
        authorization == .fullAccess || authorization == .authorized
    }

    func requestAccess() async -> Bool {
        await withCheckedContinuation { cont in
            if #available(macOS 14.0, *) {
                store.requestFullAccessToEvents { granted, _ in cont.resume(returning: granted) }
            } else {
                store.requestAccess(to: .event) { granted, _ in cont.resume(returning: granted) }
            }
        }
    }

    // MARK: - Calendars

    func describeCalendars() -> [CalendarRef] {
        store.calendars(for: .event).map { cal in
            CalendarRef(id: cal.calendarIdentifier,
                        title: cal.title,
                        source: cal.source.title,
                        side: sideOf(cal))
        }.sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    private func sideOf(_ cal: EKCalendar) -> CalendarRef.Side? {
        let src = cal.source.title.lowercased()
        let title = cal.title.lowercased()
        if title.contains("holiday") || title.contains("birthday") || title.contains("birthdays") {
            return nil
        }
        if src.contains("google") { return .google }
        if src.contains("exchange") || src.contains("outlook") || src.contains("microsoft")
            || src.contains("office") || src.contains("o365") || src.contains("m365") {
            return .outlook
        }
        if cal.type == .exchange { return .outlook }
        return nil
    }

    /// Calendars to use for each side. Explicit settings win; otherwise heuristics.
    func resolvedCalendars(settings: AppSettings) -> (google: [EKCalendar], outlook: [EKCalendar]) {
        let all = store.calendars(for: .event)
        func pick(ids: [String], fallbackSide: CalendarRef.Side) -> [EKCalendar] {
            if !ids.isEmpty {
                return all.filter { ids.contains($0.calendarIdentifier) }
            }
            return all.filter { sideOf($0) == fallbackSide }
        }
        return (pick(ids: settings.googleCalendarIDs, fallbackSide: .google),
                pick(ids: settings.outlookCalendarIDs, fallbackSide: .outlook))
    }

    // MARK: - Fetch helpers

    private func fetch(_ calendars: [EKCalendar], from: Date, to: Date) -> [EKEvent] {
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        return store.events(matching: predicate)
    }

    private var windowStart: Date {
        Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
    }
    private var windowEnd: Date {
        Calendar.current.date(byAdding: .day, value: 31, to: Date()) ?? Date()
    }

    // MARK: - Status & matching

    func myStatus(of event: EKEvent, myEmail: String) -> MyStatus {
        // Outlook for Mac renames declined meetings to "Declined: <title>" but
        // leaves the EventKit attendee response untouched, so the title prefix
        // is the only reliable decline signal on the Exchange side.
        let title = (event.title ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if title.hasPrefix("declined:") { return .declined }

        let emails = myEmail.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }

        if let org = event.organizer {
            if org.isCurrentUser { return .organizer }
            if !emails.isEmpty, let email = participantEmail(org),
               emails.contains(email.lowercased()) {
                return .organizer
            }
        }
        func statusOf(_ attendees: [EKParticipant]) -> MyStatus? {
            for a in attendees where a.isCurrentUser {
                return mapStatus(a.participantStatus)
            }
            if !emails.isEmpty {
                for a in attendees {
                    if let email = participantEmail(a), emails.contains(email.lowercased()) {
                        return mapStatus(a.participantStatus)
                    }
                }
            }
            return nil
        }
        if let s = statusOf(event.attendees ?? []) { return s }
        return .unknown
    }

    /// Title prefix identifying our blockers. CalDAV sync (Google & Exchange)
    /// strips `notes`, so the `[sidekick-sync]` marker is often unreadable on
    /// remote calendars — the rendered template prefix is the fallback signal.
    func blockerTitlePrefix(_ template: String) -> String? {
        guard let r = template.range(of: "{title}") else { return nil }
        let p = String(template[..<r.lowerBound])
        return p.isEmpty ? nil : p
    }

    func isSyncBlocker(_ event: EKEvent, prefix: String?) -> Bool {
        if SyncMarker.isBlocker(event) { return true }
        guard let prefix else { return false }
        return (event.title ?? "").hasPrefix(prefix)
    }

    private func mapStatus(_ s: EKParticipantStatus) -> MyStatus {
        switch s {
        case .accepted, .delegated, .completed: return .accepted
        case .declined:                          return .declined
        case .tentative:                         return .tentative
        default:                                 return .noResponse
        }
    }

    func participantEmail(_ p: EKParticipant) -> String? {
        guard let url = p.url as URL? else { return nil }
        let absolute = url.absoluteString
        if absolute.lowercased().hasPrefix("mailto:") {
            return String(absolute.dropFirst("mailto:".count))
        }
        if let host = url.host, host.contains("@") { return host }
        if url.scheme == nil { return absolute }
        return nil
    }

    /// Should this event be mirrored to the other calendar? ("created or accepted")
    func isUserMeeting(_ event: EKEvent, myEmail: String, includeUnanswered: Bool) -> Bool {
        guard event.startDate != nil, event.endDate != nil else { return false }
        switch myStatus(of: event, myEmail: myEmail) {
        case .organizer, .accepted, .tentative: return true
        case .declined:                          return false
        case .noResponse, .unknown:              return includeUnanswered
        }
    }

    static func normalizedTitle(_ raw: String) -> String {
        var s = raw.lowercased()
        s = s.replacingOccurrences(of: "[^\\p{L}\\p{N} ]+", with: " ", options: .regularExpression)
        // strip leading reply/forward prefixes
        while true {
            let pattern = "^(re|fwd|fw|aw|wg|fv|sv|rv|tr|vs)\\s*(:|-|–)?\\s*"
            guard let range = s.range(of: pattern, options: .regularExpression) else { break }
            s.removeSubrange(range)
        }
        return s.split(separator: " ").joined(separator: " ")
    }

    func eventsMatch(_ a: EKEvent, _ b: EKEvent) -> Bool {
        guard timesCompatible(a, b) else { return false }
        let na = Self.normalizedTitle(a.title ?? "")
        let nb = Self.normalizedTitle(b.title ?? "")
        if na.isEmpty || nb.isEmpty { return false }
        if na == nb { return true }
        let shorter = Swift.min(na.count, nb.count)
        if shorter >= 8 { return na.contains(nb) || nb.contains(na) }
        return false
    }

    /// Time compatibility with tolerance for all-day/timed representation
    /// drift: CalDAV round-trips can flip `isAllDay` on multi-day events, so
    /// when the flags differ we accept the same calendar day.
    func timesCompatible(_ a: EKEvent, _ b: EKEvent) -> Bool {
        guard let sa = a.startDate, let sb = b.startDate else { return false }
        if a.isAllDay == b.isAllDay {
            if a.isAllDay { return Calendar.current.isDate(sa, inSameDayAs: sb) }
            return abs(sa.timeIntervalSince(sb)) <= 150
        }
        return Calendar.current.isDate(sa, inSameDayAs: sb)
    }

    // MARK: - Sync

    func sync(settings: AppSettings, db: SidekickDB) async -> SyncOutcome {
        var outcome = SyncOutcome()
        guard hasAccess else {
            outcome.errors.append("Calendar access not granted")
            db.logSync(kind: "error", detail: "Calendar access not granted")
            return outcome
        }

        let (gCals, oCals) = resolvedCalendars(settings: settings)
        let gEvents = fetch(gCals, from: windowStart, to: windowEnd)
        let oEvents = fetch(oCals, from: windowStart, to: windowEnd)
        outcome.googleEvents = gEvents.count
        outcome.outlookEvents = oEvents.count

        if gCals.isEmpty || oCals.isEmpty {
            let missing = gCals.isEmpty && oCals.isEmpty ? "Google and Outlook"
                        : gCals.isEmpty ? "Google" : "Outlook"
            outcome.errors.append("No \(missing) calendar found — add the account in System Settings → Internet Accounts")
            db.logSync(kind: "warn", detail: "Missing \(missing) calendars")
            return outcome
        }

        let titlePrefix = blockerTitlePrefix(settings.blockerTemplate)
        let gBlockers = gEvents.filter { isSyncBlocker($0, prefix: titlePrefix) }
        let oBlockers = oEvents.filter { isSyncBlocker($0, prefix: titlePrefix) }
        let gReal = gEvents.filter { !isSyncBlocker($0, prefix: titlePrefix) }
        let oReal = oEvents.filter { !isSyncBlocker($0, prefix: titlePrefix) }
        Log.info("diag counts prefix=\"\(titlePrefix ?? "nil")\" gBlockers=\(gBlockers.count) oBlockers=\(oBlockers.count) gReal=\(gReal.count) oReal=\(oReal.count)")

        // Diagnostics: which events does the app consider declined, per side?
        for e in gReal where myStatus(of: e, myEmail: settings.myEmail) == .declined {
            Log.info("diag declined-on-Google: \(e.title ?? "(no title)")")
        }
        for e in oReal where myStatus(of: e, myEmail: settings.myEmail) == .declined {
            Log.info("diag declined-on-Outlook: \(e.title ?? "(no title)")")
        }

        // One-shot focused dump: what does EventKit see for the declined meetings?
        if !Self.didFocusDump {
            Self.didFocusDump = true
            let needles = ["tech lead", "vdc ops", "declined"]
            func dump(_ events: [EKEvent], side: String) {
                for e in events {
                    let t = (e.title ?? "").lowercased()
                    guard needles.contains(where: { t.contains($0) }) else { continue }
                    let st = myStatus(of: e, myEmail: settings.myEmail)
                    let atts = (e.attendees ?? []).map { a in
                        "\(participantEmail(a) ?? "?"):\(mapStatus(a.participantStatus).rawValue):cur=\(a.isCurrentUser)"
                    }.joined(separator: ", ")
                    let org = e.organizer.flatMap(participantEmail) ?? "-"
                    Log.info("diag focus side=\(side) status=\(st.rawValue) \"\(e.title ?? "")\" \(e.startDate.map { fmt($0) } ?? "-") [\(atts)] org=\(org)")
                }
            }
            dump(gEvents, side: "G")
            dump(oEvents, side: "O")
        }



        // Google → Outlook
        if let target = targetCalendar(preferredIDs: settings.outlookCalendarIDs, in: oCals) {
            let gByID = Dictionary(gEvents.compactMap { e -> (String, EKEvent)? in
                guard let id = e.eventIdentifier else { return nil }
                return (id, e)
            }, uniquingKeysWith: { a, _ in a })
            for e in gReal where isUserMeeting(e, myEmail: settings.myEmail,
                                               includeUnanswered: settings.includeUnanswered) {
                if oReal.contains(where: { eventsMatch(e, $0) }) { continue }
                if oBlockers.contains(where: { eventsMatch(e, $0) }) { continue }
                do {
                    let st = myStatus(of: e, myEmail: settings.myEmail)
                    try createBlocker(from: e, in: target, template: settings.blockerTemplate, side: "Google Calendar")
                    outcome.created.append("G→O “\(e.title ?? "(no title)")” \(fmt(e.startDate))")
                    db.logSync(kind: "create", detail: "G→O “\(e.title ?? "")” \(fmt(e.startDate)) [\(st.rawValue)]")
                } catch {
                    let msg = "G→O create failed: \(error.localizedDescription)"
                    outcome.errors.append(msg)
                    db.logSync(kind: "error", detail: msg)
                }
            }
            if settings.autoRemoveBlockers {
                for b in oBlockers {
                    // Marker when readable; the blocker's own time+title must
                    // also match a live source event, because Exchange exposes
                    // the recurring master id and a declined single instance
                    // disappears from EventKit entirely.
                    let src = SyncMarker.sourceID(of: b)
                    let original = src.flatMap { gByID[$0] }
                    let inst = gReal.first { e in
                        eventsMatch(b, e)
                            && isUserMeeting(e, myEmail: settings.myEmail,
                                             includeUnanswered: settings.includeUnanswered)
                    }
                    let keep: Bool
                    if let original {
                        keep = isUserMeeting(original, myEmail: settings.myEmail,
                                             includeUnanswered: settings.includeUnanswered)
                            && inst != nil
                    } else {
                        keep = inst != nil
                    }
                    Log.info("diag remove G→O keep=\(keep) orig=\(original != nil) inst=\"\(inst?.title ?? "none")\" \"\(b.title ?? "")\"")
                    guard !keep else { continue }
                    do {
                        try store.remove(b, span: .thisEvent, commit: true)
                        outcome.removed.append("G→O stale “\(b.title ?? "")”")
                        db.logSync(kind: "remove", detail: "G→O stale blocker “\(b.title ?? "")”")
                    } catch {
                        outcome.errors.append("G→O remove failed: \(error.localizedDescription)")
                    }
                }
            }
        } else {
            let msg = "No writable Outlook calendar for blockers"
            outcome.errors.append(msg)
            db.logSync(kind: "error", detail: msg)
        }

        // Outlook → Google
        if let target = targetCalendar(preferredIDs: settings.googleCalendarIDs, in: gCals) {
            let oByID = Dictionary(oEvents.compactMap { e -> (String, EKEvent)? in
                guard let id = e.eventIdentifier else { return nil }
                return (id, e)
            }, uniquingKeysWith: { a, _ in a })
            for e in oReal where isUserMeeting(e, myEmail: settings.myEmail,
                                               includeUnanswered: settings.includeUnanswered) {
                if gReal.contains(where: { eventsMatch(e, $0) }) { continue }
                if gBlockers.contains(where: { eventsMatch(e, $0) }) { continue }
                do {
                    let st = myStatus(of: e, myEmail: settings.myEmail)
                    try createBlocker(from: e, in: target, template: settings.blockerTemplate, side: "Outlook Calendar")
                    outcome.created.append("O→G “\(e.title ?? "(no title)")” \(fmt(e.startDate))")
                    db.logSync(kind: "create", detail: "O→G “\(e.title ?? "")” \(fmt(e.startDate)) [\(st.rawValue)]")
                } catch {
                    let msg = "O→G create failed: \(error.localizedDescription)"
                    outcome.errors.append(msg)
                    db.logSync(kind: "error", detail: msg)
                }
            }
            if settings.autoRemoveBlockers {
                for b in gBlockers {
                    let src = SyncMarker.sourceID(of: b)
                    let original = src.flatMap { oByID[$0] }
                    // Exchange recurring events expose the *master* id, so the
                    // marker alone can't see a single declined instance. The
                    // blocker's own time+title must also match a live source
                    // event on the Outlook side.
                    let inst = oReal.first { e in
                        eventsMatch(b, e)
                            && isUserMeeting(e, myEmail: settings.myEmail,
                                             includeUnanswered: settings.includeUnanswered)
                    }
                    let keep: Bool
                    if let original {
                        keep = isUserMeeting(original, myEmail: settings.myEmail,
                                             includeUnanswered: settings.includeUnanswered)
                            && inst != nil
                    } else {
                        keep = inst != nil
                    }
                    Log.info("diag remove O→G keep=\(keep) orig=\(original != nil) inst=\"\(inst?.title ?? "none")\" \"\(b.title ?? "")\"")
                    guard !keep else { continue }
                    do {
                        try store.remove(b, span: .thisEvent, commit: true)
                        outcome.removed.append("O→G stale “\(b.title ?? "")”")
                        db.logSync(kind: "remove", detail: "O→G stale blocker “\(b.title ?? "")”")
                    } catch {
                        outcome.errors.append("O→G remove failed: \(error.localizedDescription)")
                    }
                }
            }
        } else if gCals.isEmpty {
            // already reported above
        } else {
            let msg = "No writable Google calendar for blockers"
            outcome.errors.append(msg)
            db.logSync(kind: "error", detail: msg)
        }

        db.logSync(kind: "sync", detail: "Scanned \(gEvents.count) Google + \(oEvents.count) Outlook events; \(outcome.summary)")
        return outcome
    }

    private func targetCalendar(preferredIDs: [String], in calendars: [EKCalendar]) -> EKCalendar? {
        if !preferredIDs.isEmpty {
            for id in preferredIDs {
                if let cal = calendars.first(where: { $0.calendarIdentifier == id }),
                   cal.allowsContentModifications {
                    return cal
                }
            }
        }
        return calendars.first(where: { $0.allowsContentModifications })
    }

    private func createBlocker(from src: EKEvent, in calendar: EKCalendar,
                               template: String, side: String) throws {
        let ev = EKEvent(eventStore: store)
        ev.calendar = calendar
        ev.title = template.replacingOccurrences(of: "{title}", with: src.title ?? "(busy)")
        ev.startDate = src.startDate ?? Date()
        ev.endDate = src.endDate ?? (src.startDate ?? Date()).addingTimeInterval(1800)
        ev.isAllDay = src.isAllDay
        ev.availability = .busy
        ev.timeZone = src.timeZone ?? .current
        ev.notes = SyncMarker.notes(for: src, fromSide: side)
        if let location = src.location, !location.isEmpty { ev.location = location }
        try store.save(ev, span: .thisEvent, commit: true)
    }

    // MARK: - Meeting lists (timeline + briefing)

    func meetings(dayStart: Date, dayEnd: Date, settings: AppSettings) -> [MeetingRow] {
        guard hasAccess else { return [] }
        let (gCals, oCals) = resolvedCalendars(settings: settings)
        let all = fetch(gCals + oCals, from: dayStart, to: dayEnd)
        let gIDs = Set(gCals.map(\.calendarIdentifier))
        let real = all.filter { !SyncMarker.isBlocker($0) }

        var rows: [MeetingRow] = []
        var consumedOutlook = Set<String>()

        func row(for e: EKEvent, badges: [String], names: [String],
                 status: MyStatus, title: String) -> MeetingRow {
            MeetingRow(id: e.eventIdentifier,
                       title: title,
                       start: e.startDate ?? dayStart,
                       end: e.endDate ?? dayStart,
                       isAllDay: e.isAllDay,
                       status: status,
                       organizer: e.organizer?.name,
                       location: e.location,
                       link: extractLink(e),
                       badges: badges,
                       calendarNames: names)
        }

        for e in real where gIDs.contains(e.calendar?.calendarIdentifier ?? "") {
            let title = e.title ?? "(no title)"
            let match = real.first(where: { other in
                !gIDs.contains(other.calendar?.calendarIdentifier ?? "") && eventsMatch(e, other)
            })
            if let match {
                consumedOutlook.insert(match.eventIdentifier)
                let status = betterStatus(myStatus(of: e, myEmail: settings.myEmail),
                                          myStatus(of: match, myEmail: settings.myEmail))
                let mergedTitle = Self.normalizedTitle(title).count >= Self.normalizedTitle(match.title ?? "").count ? title : (match.title ?? title)
                rows.append(row(for: e, badges: ["G", "O"],
                                names: [e.calendar?.title ?? "", match.calendar?.title ?? ""],
                                status: status, title: mergedTitle))
            } else {
                rows.append(row(for: e, badges: ["G"],
                                names: [e.calendar?.title ?? ""],
                                status: myStatus(of: e, myEmail: settings.myEmail),
                                title: title))
            }
        }

        for e in real where !gIDs.contains(e.calendar?.calendarIdentifier ?? "")
                            && !consumedOutlook.contains(e.eventIdentifier) {
            rows.append(row(for: e, badges: ["O"],
                            names: [e.calendar?.title ?? ""],
                            status: myStatus(of: e, myEmail: settings.myEmail),
                            title: e.title ?? "(no title)"))
        }

        return rows.sorted { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            return lhs.start < rhs.start
        }
    }

    private func betterStatus(_ a: MyStatus, _ b: MyStatus) -> MyStatus {
        let rank: (MyStatus) -> Int = {
            switch $0 {
            case .organizer: return 0
            case .accepted:  return 1
            case .tentative: return 2
            case .noResponse: return 3
            case .declined:  return 4
            case .unknown:   return 5
            }
        }
        return rank(a) <= rank(b) ? a : b
    }

    func extractLink(_ e: EKEvent) -> URL? {
        let haystack = [e.location ?? "", e.notes ?? ""].joined(separator: " ")
        let pattern = "https?://[^\\s<>\"']+"
        guard let range = haystack.range(of: pattern, options: .regularExpression),
              let url = URL(string: String(haystack[range])) else { return nil }
        return url
    }

    private func fmt(_ date: Date?) -> String {
        guard let date else { return "?" }
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: date)
    }
}