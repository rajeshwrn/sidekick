import Foundation

/// Client for a local OpenAI-compatible server (llama-server, LM Studio, ...).
/// Default: http://127.0.0.1:8000 with unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M.
struct LLMClient {
    var baseURL: String
    var model: String

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 300
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    struct LLMError: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - Health

    func health() async -> (ok: Bool, detail: String, models: [String]) {
        guard let url = URL(string: baseURL.trimmingTrailingSlash() + "/v1/models") else {
            return (false, "Invalid base URL", [])
        }
        do {
            let (data, resp) = try await awaitWithHardTimeout(URLRequest(url: url))
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                return (false, "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)", [])
            }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let models = (obj?["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
            let detail = models.isEmpty
                ? "Server up (no models listed)."
                : "Server up. Models: \(models.joined(separator: ", "))"
            return (true, detail, models)
        } catch {
            return (false, error.localizedDescription, [])
        }
    }

    /// Model ids served by an OpenAI-compatible server (`GET /v1/models`).
    func models() async -> [String] {
        guard let url = URL(string: baseURL.trimmingTrailingSlash() + "/v1/models") else { return [] }
        do {
            let (data, resp) = try await awaitWithHardTimeout(URLRequest(url: url))
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return [] }
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return (obj?["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
        } catch {
            return []
        }
    }

    // MARK: - Chat

    /// Returns the assistant message content (with <think> blocks stripped).
    func chat(system: String, user: String, maxTokens: Int = 800, temperature: Double = 0.2) async throws -> String {
        var body: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
            "max_tokens": maxTokens,
            "temperature": temperature,
            "stream": false,
        ]
        // Ask llama.cpp-style servers to skip chain-of-thought (ignored elsewhere).
        body["chat_template_kwargs"] = ["enable_thinking": false]

        let text = try await post(body)
        if text == LLMClient.retryMarker {
            body.removeValue(forKey: "chat_template_kwargs")
            return stripThinking(from: try await post(body))
        }
        return stripThinking(from: text)
    }

    static let retryMarker = "__RETRY_WITHOUT_KWARGS__"

    private func post(_ body: [String: Any]) async throws -> String {
        guard let url = URL(string: baseURL.trimmingTrailingSlash() + "/v1/chat/completions") else {
            throw LLMError(message: "Invalid base URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await awaitWithHardTimeout(req)
        guard let http = resp as? HTTPURLResponse else {
            throw LLMError(message: "No HTTP response")
        }
        guard http.statusCode == 200 else {
            let snippet = String(data: data.prefix(300), encoding: .utf8) ?? ""
            // Some servers reject unknown body fields; signal a retry without them.
            if snippet.contains("chat_template_kwargs") || snippet.contains("unexpected field") {
                return LLMClient.retryMarker
            }
            throw LLMError(message: "HTTP \(http.statusCode): \(snippet)")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw LLMError(message: "Unexpected response shape")
        }
        return content
    }

    private func awaitWithHardTimeout(_ req: URLRequest) async throws -> (Data, URLResponse) {
        try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                    let task = self.session.dataTask(with: req) { data, resp, err in
                        if let err { cont.resume(throwing: err) }
                        else if let data, let resp { cont.resume(returning: (data, resp)) }
                        else { cont.resume(throwing: LLMError(message: "Empty response")) }
                    }
                    task.resume()
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 300_000_000_000) // 300 s hard cap
                throw LLMError(message: "LLM request timed out")
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    // MARK: - Text helpers

    func stripThinking(from text: String) -> String {
        var t = text
        while let open = t.range(of: "<think>") {
            if let close = t.range(of: "</think>", range: open.upperBound..<t.endIndex) {
                t.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                t.removeSubrange(open.lowerBound..<t.endIndex)
                break
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extract the first balanced JSON array/object from messy model output.
    static func extractJSON(from text: String) -> String? {
        for (open, close): (Character, Character) in [("[", "]"), ("{", "}")] {
            var searchStart = text.startIndex
            while let startRange = text.range(of: String(open), range: searchStart..<text.endIndex) {
                let start = startRange.lowerBound
                var depth = 0
                var inString = false
                var escaped = false
                var idx = start
                while idx < text.endIndex {
                    let ch = text[idx]
                    if inString {
                        if escaped { escaped = false }
                        else if ch == "\\" { escaped = true }
                        else if ch == "\"" { inString = false }
                    } else {
                        if ch == "\"" { inString = true }
                        else if ch == open { depth += 1 }
                        else if ch == close {
                            depth -= 1
                            if depth == 0 {
                                return String(text[start...idx])
                            }
                        }
                    }
                    idx = text.index(after: idx)
                }
                searchStart = text.index(after: start)
            }
        }
        return nil
    }

    static func parseJSONArray(_ text: String) -> [[String: Any]]? {
        guard let json = extractJSON(from: text),
              let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        return arr
    }

    static func parseJSONObject(_ text: String) -> [String: Any]? {
        guard let json = extractJSON(from: text),
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}

private extension String {
    func trimmingTrailingSlash() -> String {
        var s = self
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}