import Foundation
import os

/// Simple file + unified-log logger.
///
/// Log files live in ~/Library/Logs/VoiceTyping/. The logger never
/// receives the API key: `OpenAIClient` redacts Authorization headers, and
/// `redact(_:)` strips anything that looks like an OpenAI secret key just in case.
final class Logger: @unchecked Sendable {
    static let shared = Logger()

    enum Level: String { case debug = "DEBUG", info = "INFO", warn = "WARN", error = "ERROR" }

    /// When false, `.debug` lines are dropped. Controlled by Settings → Advanced.
    var debugEnabled = false

    let logDirectory: URL
    private let logFileURL: URL
    private let queue = DispatchQueue(label: AppInfo.bundleID + ".logger")
    private let osLog = os.Logger(subsystem: AppInfo.bundleID, category: "app")
    private let formatter: DateFormatter

    private init() {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/\(AppInfo.folderName)", isDirectory: true)
        logDirectory = logs
        logFileURL = logs.appendingPathComponent("\(AppInfo.folderName).log")
        formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        rotateIfNeeded()
    }

    func debug(_ message: @autoclosure () -> String) {
        guard debugEnabled else { return }
        write(.debug, message())
    }
    func info(_ message: String) { write(.info, message) }
    func warn(_ message: String) { write(.warn, message) }
    func error(_ message: String) { write(.error, message) }

    private func write(_ level: Level, _ rawMessage: String) {
        let message = Logger.redact(rawMessage)
        switch level {
        case .debug: osLog.debug("\(message, privacy: .public)")
        case .info: osLog.info("\(message, privacy: .public)")
        case .warn: osLog.warning("\(message, privacy: .public)")
        case .error: osLog.error("\(message, privacy: .public)")
        }
        let line = "\(formatter.string(from: Date())) [\(level.rawValue)] \(message)\n"
        queue.async { [logFileURL, logDirectory] in
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                // First line ever: the folder is created only when there is something to write.
                try? FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
                try? data.write(to: logFileURL)
            }
        }
    }

    private func rotateIfNeeded() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: logFileURL.path)
        if let size = attrs?[.size] as? Int, size > 2_000_000 {
            let rotated = logDirectory.appendingPathComponent("\(AppInfo.folderName).previous.log")
            try? FileManager.default.removeItem(at: rotated)
            try? FileManager.default.moveItem(at: logFileURL, to: rotated)
        }
    }

    /// Removes anything resembling an OpenAI API key ("sk-…") from a string.
    static func redact(_ text: String) -> String {
        guard text.contains("sk-") else { return text }
        let pattern = #"sk-[A-Za-z0-9_\-]{8,}"#
        return text.replacingOccurrences(of: pattern, with: "sk-•••REDACTED•••", options: .regularExpression)
    }
}
