import Foundation

// ---------------------------------------------------------------------------
// Walkthrough briefings: turns the day's meeting list into a short briefing
// using the local LLM, with a graceful raw-list fallback.
// ---------------------------------------------------------------------------

enum WalkSlot: Int {
    case morning = 0   // 10:00 → today
    case evening = 1   // 18:00 → tomorrow

    var dayOffset: Int { self == .morning ? 0 : 1 }

    var title: String {
        switch self {
        case .morning: return "Morning walkthrough"
        case .evening: return "Tomorrow's plan"
        }
    }
}

struct BriefingResult {
    var text: String
    var usedLLM: Bool
    var generatedAt = Date()
}

struct BriefingEngine {
    static func meetingsText(_ rows: [MeetingRow], dayLabel: String) -> String {
        guard !rows.isEmpty else { return "No meetings on \(dayLabel)." }
        var lines: [String] = []
        let tf = DateFormatter()
        tf.timeStyle = .short
        for r in rows {
            let when = r.isAllDay ? "all-day" : tf.string(from: r.start)
            let extras = [r.organizer.map { "org: \($0)" }, r.location].compactMap { $0 }.joined(separator: ", ")
            lines.append("- \(when) | \(r.title) | \(r.status.label)\(extras.isEmpty ? "" : " | \(extras)")")
        }
        return lines.joined(separator: "\n")
    }

    static func generate(dayLabel: String, rows: [MeetingRow], llm: LLMClient) async -> BriefingResult {
        let raw = meetingsText(rows, dayLabel: dayLabel)
        guard !rows.isEmpty else {
            return BriefingResult(text: "No meetings scheduled for \(dayLabel). Enjoy the open calendar! 🎉", usedLLM: false)
        }

        let system = """
        You are a concise executive assistant preparing a meeting briefing. \
        Respond in compact markdown. Be factual and never invent details. \
        Keep the whole briefing under 220 words. Do not use emojis.
        """
        let user = """
        Briefing for \(dayLabel). \(rows.count) meeting(s).

        Meetings:
        \(raw)

        Produce exactly these sections:
        1. **Overview** — 2-3 sentences summarizing the day.
        2. **Key meetings** — one bullet per meeting, at most 12 words each. List them STRICTLY in chronological order: all-day entries first, then timed meetings from earliest start time to latest. Do not reorder by importance.
        3. **Conflicts & notes** — overlapping or back-to-back meetings, meetings without a response, missing locations/links; write "None found" if there is nothing to flag.
        """

        do {
            let text = try await llm.chat(system: system, user: user, maxTokens: 700)
            if text.isEmpty { return BriefingResult(text: raw, usedLLM: false) }
            return BriefingResult(text: text, usedLLM: true)
        } catch {
            Log.warn("Briefing LLM failed: \(error.localizedDescription)")
            let header = "Local model unavailable — showing raw list.\n\n"
            return BriefingResult(text: header + raw, usedLLM: false)
        }
    }
}

// ---------------------------------------------------------------------------
// Notification capture prompt + processing helpers.
// ---------------------------------------------------------------------------

struct CapturedMessage {
    let recID: Int64
    let uuid: String
    let appID: String
    let ts: Date
    let title: String
    let subtitle: String?
    let body: String
}

enum NotificationProcessor {
    static func systemPrompt() -> String {
        """
        You analyze desktop notifications from chat and meeting apps (Teams, Google Chat via browser, ...). \
        Reply with ONLY a JSON array — no prose, no markdown fences.
        """
    }

    static func userPrompt(batch: [CapturedMessage], nearbyMeetings: [String]) -> String {
        var lines: [String] = []
        for (i, m) in batch.enumerated() {
            lines.append("""
            [\(i)] app=\(m.appID) chat='\(m.subtitle ?? "-")' title='\(m.title)' body='\(m.body.replacingOccurrences(of: "\n", with: " ").prefix(500))'
            """)
        }
        let meetings = nearbyMeetings.isEmpty
            ? "(none listed)"
            : nearbyMeetings.joined(separator: "; ")
        return """
        Classify each notification from the list below.

        Rules:
        - is_message=true ONLY for real chat messages, meeting invites or meeting updates the user should remember or act on.
        - is_message=false for: reactions to messages, presence noise ("is available", "now available"), join/leave notices, delivery receipts, pure emoji, calendar reminders with no content.
        - summary: at most 20 words, factual, no preamble.
        - checklist: 0-4 concrete follow-up tasks for the user (empty array if none). Phrase them as short imperatives.
        - people: names of people mentioned (max 5).
        - meeting: if the notification clearly relates to one of these calendar meetings, give that meeting's exact title, else null. Meetings: \(meetings)

        Notifications:
        \(lines.joined(separator: "\n"))

        Respond with a JSON array of exactly \(batch.count) objects:
        [{"index":0,"is_message":true,"summary":"...","checklist":["..."],"people":["..."],"meeting":"... or null"}]
        """
    }
}