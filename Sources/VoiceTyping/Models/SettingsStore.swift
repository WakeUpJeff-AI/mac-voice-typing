import Foundation
import Combine

enum ActivationMode: String, Codable, CaseIterable, Identifiable {
    case pushToTalk
    case toggle
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pushToTalk: return L("按住说话（按住快捷键，松开结束）", "Push to talk (hold the shortcut)")
        case .toggle: return L("按一下开始，再按一下结束", "Toggle (press to start, press again to stop)")
        }
    }
}

enum SpacingMode: String, Codable, CaseIterable, Identifiable {
    case none
    case smart
    case alwaysSpace
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return L("原样插入", "Insert text exactly as returned")
        case .smart: return L("智能：英文结尾加一个空格，中文结尾不加", "Smart: add a space after English, none after Chinese")
        case .alwaysSpace: return L("结尾总是加一个空格", "Always add a trailing space")
        }
    }
}

/// All user-facing preferences. Backed by UserDefaults.
/// The API key is NOT stored here — see KeychainService.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults: UserDefaults
    private var cancellables = Set<AnyCancellable>()

    // MARK: General
    @Published var launchAtLogin: Bool
    @Published var activationMode: ActivationMode
    @Published var shortcut: KeyboardShortcut
    @Published var playSounds: Bool
    @Published var showOverlay: Bool
    @Published var autoPaste: Bool

    // MARK: OpenAI
    @Published var transcriptionModel: String
    /// Comma-separated ISO-639-1 codes sent as `languages` (gpt-transcribe only).
    @Published var spokenLanguages: String
    @Published var sendRecognitionContext: Bool
    @Published var recognitionContext: String
    @Published var customVocabulary: String
    @Published var sendVocabularyAsKeywords: Bool

    // MARK: Audio
    @Published var preferredInputDeviceUID: String   // "" = system default

    // MARK: Transcription
    @Published var autoDetectLanguage: Bool
    @Published var cleanUpTranscription: Bool
    @Published var cleanupModel: String
    @Published var spacingMode: SpacingMode

    // MARK: Privacy
    @Published var saveHistory: Bool
    @Published var deleteTemporaryRecordings: Bool

    // MARK: Advanced
    @Published var requestTimeout: Double
    @Published var debugLogging: Bool
    @Published var showAPIErrors: Bool

    /// gpt-transcribe takes a `languages` list and can detect several languages
    /// in one recording, which is what mixed Chinese/English speech needs.
    static let defaultModel = "gpt-transcribe"
    static let availableModels = ["gpt-transcribe", "gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]
    static let defaultSpokenLanguages = "zh, en"

    /// The transcription models treat `prompt` as a *sample* of the expected
    /// output, not as instructions. A sample in the way you actually talk
    /// therefore works far better than a paragraph of rules.
    static let defaultRecognitionContext = """
    今天下午三点有个 meeting，我先把 slides 发到群里，大家有空看一下。\
    这个 bug 我已经 fix 了，等一下提一个 pull request，你帮我 review 一下。\
    周末想去看个 live，结束以后再找一家 brunch。\
    Please send me the latest version of the document before Friday.
    """

    static let defaultVocabulary = """
    ChatGPT, Claude, GitHub, Python, JavaScript, TypeScript, Swift, Xcode, Docker, \
    API, JSON, pull request, meeting, deadline, iPhone, MacBook, Wi-Fi
    """

    /// The app uses `shared`; tests pass their own throwaway defaults.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        func string(_ key: String, _ fallback: String) -> String {
            defaults.string(forKey: key) ?? fallback
        }

        launchAtLogin = bool("launchAtLogin", false)
        activationMode = ActivationMode(rawValue: string("activationMode", "")) ?? .pushToTalk
        if let data = defaults.data(forKey: "shortcut"),
           let decoded = try? JSONDecoder().decode(KeyboardShortcut.self, from: data) {
            shortcut = decoded
        } else {
            shortcut = .optionSpace
        }
        playSounds = bool("playSounds", true)
        showOverlay = bool("showOverlay", true)
        autoPaste = bool("autoPaste", true)

        transcriptionModel = string("transcriptionModel", SettingsStore.defaultModel)
        spokenLanguages = string("spokenLanguages", SettingsStore.defaultSpokenLanguages)
        // Pure audio is the default: nothing but the recording is sent.
        sendRecognitionContext = bool("sendRecognitionContext", false)
        recognitionContext = string("recognitionContext", SettingsStore.defaultRecognitionContext)
        customVocabulary = string("customVocabulary", SettingsStore.defaultVocabulary)
        sendVocabularyAsKeywords = bool("sendVocabularyAsKeywords", false)

        preferredInputDeviceUID = string("preferredInputDeviceUID", "")

        autoDetectLanguage = bool("autoDetectLanguage", true)
        cleanUpTranscription = bool("cleanUpTranscription", false)
        cleanupModel = string("cleanupModel", "gpt-4o-mini")
        spacingMode = SpacingMode(rawValue: string("spacingMode", "")) ?? .none

        saveHistory = bool("saveHistory", false)
        deleteTemporaryRecordings = bool("deleteTemporaryRecordings", true)

        requestTimeout = defaults.object(forKey: "requestTimeout") == nil ? 30 : defaults.double(forKey: "requestTimeout")
        debugLogging = bool("debugLogging", false)
        showAPIErrors = bool("showAPIErrors", true)

        Logger.shared.debugEnabled = debugLogging
        bindPersistence()
    }

    private func bindPersistence() {
        $launchAtLogin.dropFirst().sink { [defaults] in defaults.set($0, forKey: "launchAtLogin") }.store(in: &cancellables)
        $activationMode.dropFirst().sink { [defaults] in defaults.set($0.rawValue, forKey: "activationMode") }.store(in: &cancellables)
        $shortcut.dropFirst().sink { [defaults] in
            if let data = try? JSONEncoder().encode($0) { defaults.set(data, forKey: "shortcut") }
        }.store(in: &cancellables)
        $playSounds.dropFirst().sink { [defaults] in defaults.set($0, forKey: "playSounds") }.store(in: &cancellables)
        $showOverlay.dropFirst().sink { [defaults] in defaults.set($0, forKey: "showOverlay") }.store(in: &cancellables)
        $autoPaste.dropFirst().sink { [defaults] in defaults.set($0, forKey: "autoPaste") }.store(in: &cancellables)

        $transcriptionModel.dropFirst().sink { [defaults] in defaults.set($0, forKey: "transcriptionModel") }.store(in: &cancellables)
        $spokenLanguages.dropFirst().sink { [defaults] in defaults.set($0, forKey: "spokenLanguages") }.store(in: &cancellables)
        $sendRecognitionContext.dropFirst().sink { [defaults] in defaults.set($0, forKey: "sendRecognitionContext") }.store(in: &cancellables)
        $recognitionContext.dropFirst().sink { [defaults] in defaults.set($0, forKey: "recognitionContext") }.store(in: &cancellables)
        $customVocabulary.dropFirst().sink { [defaults] in defaults.set($0, forKey: "customVocabulary") }.store(in: &cancellables)
        $sendVocabularyAsKeywords.dropFirst().sink { [defaults] in defaults.set($0, forKey: "sendVocabularyAsKeywords") }.store(in: &cancellables)

        $preferredInputDeviceUID.dropFirst().sink { [defaults] in defaults.set($0, forKey: "preferredInputDeviceUID") }.store(in: &cancellables)

        $autoDetectLanguage.dropFirst().sink { [defaults] in defaults.set($0, forKey: "autoDetectLanguage") }.store(in: &cancellables)
        $cleanUpTranscription.dropFirst().sink { [defaults] in defaults.set($0, forKey: "cleanUpTranscription") }.store(in: &cancellables)
        $cleanupModel.dropFirst().sink { [defaults] in defaults.set($0, forKey: "cleanupModel") }.store(in: &cancellables)
        $spacingMode.dropFirst().sink { [defaults] in defaults.set($0.rawValue, forKey: "spacingMode") }.store(in: &cancellables)

        $saveHistory.dropFirst().sink { [defaults] in defaults.set($0, forKey: "saveHistory") }.store(in: &cancellables)
        $deleteTemporaryRecordings.dropFirst().sink { [defaults] in defaults.set($0, forKey: "deleteTemporaryRecordings") }.store(in: &cancellables)

        $requestTimeout.dropFirst().sink { [defaults] in defaults.set($0, forKey: "requestTimeout") }.store(in: &cancellables)
        $debugLogging.dropFirst().sink { [defaults] in
            defaults.set($0, forKey: "debugLogging")
            Logger.shared.debugEnabled = $0
        }.store(in: &cancellables)
        $showAPIErrors.dropFirst().sink { [defaults] in defaults.set($0, forKey: "showAPIErrors") }.store(in: &cancellables)
    }

    /// The prompt sent to the transcription API: sample text + vocabulary.
    /// Empty unless the user switched hints on (pure audio is sent).
    var effectivePrompt: String {
        guard sendRecognitionContext else { return "" }
        var parts: [String] = []
        let ctx = recognitionContext.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ctx.isEmpty { parts.append(ctx) }
        let vocab = customVocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vocab.isEmpty { parts.append(vocab) }
        return parts.joined(separator: " ")
    }

    var spokenLanguageList: [String] {
        spokenLanguages
            .split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// `languages` is only accepted by gpt-transcribe; other models get nothing.
    var effectiveLanguages: [String] {
        transcriptionModel.hasPrefix("gpt-transcribe") ? spokenLanguageList : []
    }

    var vocabularyList: [String] {
        customVocabulary
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Single-language hint for models that take one `language` code: the
    /// first entry of the spoken-languages list, or nil for auto-detect.
    var singleLanguageHint: String? {
        autoDetectLanguage ? nil : spokenLanguageList.first
    }

    func resetRecognitionContext() { recognitionContext = SettingsStore.defaultRecognitionContext }
    func resetVocabulary() { customVocabulary = SettingsStore.defaultVocabulary }
}
