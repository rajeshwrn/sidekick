import Foundation

/// Tiny file logger. Writes to ~/Library/Logs/Sidekick/sidekick.log,
/// truncates when it grows past ~1 MB. Also prints to stdout/stderr.
enum Log {
    private static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Sidekick", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sidekick.log")
    }()

    private static let queue = DispatchQueue(label: "sidekick.log", qos: .utility)
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func info(_ message: String) { write("INFO ", message) }
    static func warn(_ message: String) { write("WARN ", message) }
    static func error(_ message: String) { write("ERROR", message) }

    private static func write(_ level: String, _ message: String) {
        let line = "\(formatter.string(from: Date())) \(level) \(message)\n"
        FileHandle.standardError.write(Data(line.utf8)) // quick visibility in selftest/dev
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                // rotate if huge
                if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                   let size = attrs[.size] as? Int, size > 1_000_000 {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: url)
                    try? data.write(to: url)
                    return
                }
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: url)
            }
        }
    }
}