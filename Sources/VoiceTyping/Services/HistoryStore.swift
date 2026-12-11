import Foundation
import Combine

struct TranscriptionEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var text: String
    var durationSeconds: Double?
    var targetApp: String?
}

/// Recent transcriptions.
///
/// Privacy: when "Save transcription history" is OFF (the default) entries are
/// kept only in memory (last few, for the menu) and vanish when the app quits.
/// When ON, they are written to ~/Library/Application Support/VoiceTyping/history.json.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [TranscriptionEntry] = []

    private let settings: SettingsStore
    private let maxInMemory = 10
    private let maxPersisted = 200
    private var cancellable: AnyCancellable?

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppInfo.folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }

    init(settings: SettingsStore) {
        self.settings = settings
        if settings.saveHistory { load() }
        cancellable = settings.$saveHistory.dropFirst().sink { [weak self] enabled in
            guard let self else { return }
            if enabled { self.save() } else { self.deletePersistedFile() }
        }
    }

    func add(_ entry: TranscriptionEntry) {
        entries.insert(entry, at: 0)
        let limit = settings.saveHistory ? maxPersisted : maxInMemory
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        if settings.saveHistory { save() }
    }

    func clear() {
        entries.removeAll()
        deletePersistedFile()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([TranscriptionEntry].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    private func deletePersistedFile() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
