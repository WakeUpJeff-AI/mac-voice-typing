import AppKit
import Combine
import ServiceManagement

enum DictationStatus: Equatable {
    case idle
    case recording
    case transcribing
}

/// Central coordinator: owns the services and drives the dictation workflow.
@MainActor
final class AppState: ObservableObject {
    @Published private(set) var status: DictationStatus = .idle
    @Published private(set) var lastError: DictationError?
    @Published private(set) var apiKeySource: APIKeyProvider.Source = .none

    let settings: SettingsStore
    let permissions: PermissionManager
    let recorder: AudioRecorder
    let history: HistoryStore
    let overlay: OverlayController
    let hotkey: HotkeyManager
    let insertion = TextInsertionService()

    /// The speech-to-text backend.
    var transcriptionService: TranscriptionService = OpenAITranscriptionService()

    private var target: TextInsertionService.Target?
    private var cancellables = Set<AnyCancellable>()
    private var transcriptionTask: Task<Void, Never>?

    init(settings: SettingsStore = .shared) {
        self.settings = settings
        self.permissions = PermissionManager.shared
        self.recorder = AudioRecorder()
        self.history = HistoryStore(settings: settings)
        self.overlay = OverlayController(recorder: recorder)
        self.hotkey = HotkeyManager(shortcut: settings.shortcut)

        refreshAPIKeyStatus()
        AudioRecorder.purgeTemporaryFiles()

        hotkey.onEvent = { [weak self] event in
            self?.handleHotkey(event)
        }

        settings.$shortcut.dropFirst().sink { [weak self] shortcut in
            guard let self else { return }
            self.hotkey.shortcut = shortcut
            Logger.shared.info("Shortcut changed to \(shortcut.displayString)")
        }.store(in: &cancellables)

        settings.$launchAtLogin.dropFirst().sink { [weak self] enabled in
            self?.applyLaunchAtLogin(enabled)
        }.store(in: &cancellables)

        NotificationCenter.default.publisher(for: .accessibilityGranted)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.installHotkeyIfPossible() }
            .store(in: &cancellables)
    }

    // MARK: Startup

    /// Never shows a system permission dialog: those appear only when the
    /// user clicks a "Grant…" button or starts dictating.
    func start() {
        permissions.refresh()
        installHotkeyIfPossible()
        if !permissions.accessibilityGranted {
            Logger.shared.info("Accessibility not granted yet; the shortcut is off until it is")
        }
        syncLaunchAtLoginState()
    }

    /// True until the three things dictation needs are in place.
    var needsSetup: Bool {
        !isAPIKeyConfigured || !permissions.microphoneGranted || !permissions.accessibilityGranted
    }

    /// Cheap re-read at moments when the answer may have changed.
    func recheckPermissions() {
        permissions.refresh()
        installHotkeyIfPossible()
    }

    func installHotkeyIfPossible() {
        guard permissions.accessibilityGranted else { return }
        if !hotkey.install() {
            Logger.shared.error("Failed to install global shortcut")
        }
    }

    func refreshAPIKeyStatus() {
        apiKeySource = APIKeyProvider.resolve().source
    }

    var isAPIKeyConfigured: Bool { apiKeySource != .none }

    // MARK: Hotkey

    private func handleHotkey(_ event: HotkeyManager.Event) {
        switch settings.activationMode {
        case .pushToTalk:
            switch event {
            case .pressed: startDictation()
            case .released: stopDictationAndTranscribe()
            }
        case .toggle:
            guard event == .pressed else { return }
            switch status {
            case .idle: startDictation()
            case .recording: stopDictationAndTranscribe()
            case .transcribing: break
            }
        }
    }

    // MARK: Workflow

    func startDictation() {
        guard status == .idle else { return }
        lastError = nil

        permissions.refresh()
        refreshAPIKeyStatus()
        guard isAPIKeyConfigured else {
            fail(.noAPIKey)
            return
        }
        guard permissions.microphoneGranted else {
            if permissions.microphoneStatus == .notDetermined {
                Task {
                    if await permissions.requestMicrophone() { self.startDictation() } else { self.fail(.microphonePermissionDenied) }
                }
            } else {
                fail(.microphonePermissionDenied)
            }
            return
        }

        target = insertion.captureTarget()
        do {
            try recorder.start(preferredDeviceUID: settings.preferredInputDeviceUID)
        } catch let error as DictationError {
            fail(error)
            return
        } catch {
            fail(.audioEngine(error.localizedDescription))
            return
        }
        status = .recording
        if settings.showOverlay { overlay.show(.recording) }
        playSound(start: true)
        Logger.shared.info("Dictation started in \(target?.name ?? "?")")
    }

    func stopDictationAndTranscribe() {
        guard status == .recording else { return }
        guard let result = recorder.stop() else {
            status = .idle
            overlay.hide()
            return
        }
        playSound(start: false)

        // Very short holds are almost always accidental.
        if result.duration < 0.35 {
            deleteTemp(result.url)
            fail(.emptyRecording)
            return
        }

        status = .transcribing
        if settings.showOverlay { overlay.show(.transcribing) }

        let request = TranscriptionRequest(
            audioFileURL: result.url,
            model: settings.transcriptionModel,
            prompt: settings.effectivePrompt,                       // "" unless context is switched on
            language: settings.singleLanguageHint,
            languages: settings.effectiveLanguages,
            keywords: (settings.sendRecognitionContext && settings.sendVocabularyAsKeywords) ? settings.vocabularyList : [],
            timeout: settings.requestTimeout
        )
        let target = self.target
        let started = Date()
        if settings.debugLogging { DebugRecordingStore.keep(result.url) }

        transcriptionTask = Task { [weak self] in
            guard let self else { return }
            defer { self.transcriptionTask = nil }
            do {
                var transcription = try await self.transcriptionService.transcribe(request)
                if self.settings.deleteTemporaryRecordings { self.deleteTemp(result.url) }

                guard !transcription.text.isEmpty else { throw DictationError.emptyTranscription }

                if self.settings.cleanUpTranscription {
                    let cleaner = OpenAICleanupService(model: self.settings.cleanupModel)
                    if let cleaned = try? await cleaner.cleanUp(transcription.text, timeout: self.settings.requestTimeout) {
                        transcription.text = cleaned
                    }
                }

                let finalText = TextFormatter.apply(self.settings.spacingMode, to: transcription.text)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                Logger.shared.info("Transcribed \(finalText.count) chars in \(elapsed) ms")

                self.history.add(TranscriptionEntry(date: Date(), text: finalText,
                                                    durationSeconds: result.duration,
                                                    targetApp: target?.name))

                if self.settings.autoPaste, let target {
                    try await self.insertion.insert(finalText, into: target)
                } else {
                    ClipboardManager.setText(finalText)
                }
                self.status = .idle
                if self.settings.showOverlay { self.overlay.show(.success) } else { self.overlay.hide() }
            } catch let error as DictationError {
                self.deleteTemp(result.url)
                self.status = .idle
                self.fail(error)
            } catch {
                self.deleteTemp(result.url)
                self.status = .idle
                self.fail(.serverError(status: 0, message: error.localizedDescription))
            }
        }
    }

    /// Discards the current recording / in-flight request.
    func cancelDictation() {
        transcriptionTask?.cancel()
        recorder.cancel()
        status = .idle
        overlay.hide()
    }

    /// Menu-driven start/stop (same as toggle mode).
    func toggleFromMenu() {
        switch status {
        case .idle: startDictation()
        case .recording: stopDictationAndTranscribe()
        case .transcribing: break
        }
    }

    // MARK: Helpers

    private func fail(_ error: DictationError) {
        lastError = error
        status = .idle
        Logger.shared.error("Dictation failed: \(error.errorDescription ?? "")")
        if settings.showOverlay { overlay.show(.error(error.shortDescription)) }
        if settings.showAPIErrors {
            switch error {
            case .emptyRecording, .emptyTranscription, .cancelled:
                break // the overlay is enough for these
            default:
                NotificationPresenter.showError(error)
            }
        }
    }

    private func deleteTemp(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func playSound(start: Bool) {
        guard settings.playSounds else { return }
        // Never falls back to the default output: external speakers pop when a
        // short cue wakes them (see AudioDeviceManager.chooseCueOutput).
        guard let uid = AudioDeviceManager.cueOutputDeviceUID(),
              let sound = NSSound(named: start ? "Tink" : "Pop") else { return }
        sound.playbackDeviceIdentifier = uid
        sound.play()
    }

    // MARK: Launch at login

    private func applyLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            Logger.shared.info("Launch at login \(enabled ? "enabled" : "disabled")")
        } catch {
            Logger.shared.error("Launch at login failed: \(error.localizedDescription)")
        }
    }

    private func syncLaunchAtLoginState() {
        let registered = SMAppService.mainApp.status == .enabled
        if registered != settings.launchAtLogin {
            settings.launchAtLogin = registered
        }
    }

    // MARK: Tests (used by menu + settings)

    func testConnection() async -> Result<String, DictationError> {
        do {
            let message = try await transcriptionService.testConnection()
            return .success(message)
        } catch let error as DictationError {
            return .failure(error)
        } catch {
            return .failure(.serverError(status: 0, message: error.localizedDescription))
        }
    }
}

/// With Debug logging on, the last 10 recordings are copied to
/// ~/Library/Logs/VoiceTyping/recordings so a bad transcription can be
/// listened to again. Off by default.
enum DebugRecordingStore {
    static let directory: URL = Logger.shared.logDirectory.appendingPathComponent("recordings", isDirectory: true)

    static func keep(_ url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dest = directory.appendingPathComponent("dictation-\(formatter.string(from: Date())).wav")
        try? FileManager.default.copyItem(at: url, to: dest)
        // Keep only the newest 10.
        if let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey]) {
            let sorted = items.sorted { (a, b) in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da > db
            }
            for old in sorted.dropFirst(10) { try? FileManager.default.removeItem(at: old) }
        }
    }
}

/// Post-processing that doesn't need a network call.
enum TextFormatter {
    static func apply(_ mode: SpacingMode, to text: String) -> String {
        switch mode {
        case .none:
            return text
        case .alwaysSpace:
            return text + " "
        case .smart:
            guard let last = text.unicodeScalars.last else { return text }
            // CJK characters and CJK punctuation → no trailing space.
            let v = last.value
            let isCJK = (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) ||
                        (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v)
            return isCJK ? text : text + " "
        }
    }
}
