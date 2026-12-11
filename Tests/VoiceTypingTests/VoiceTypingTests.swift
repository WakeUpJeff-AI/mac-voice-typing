import XCTest
@testable import VoiceTyping

final class VoiceTypingTests: XCTestCase {

    // MARK: The API key never shows up in logs or on screen

    func testRedactRemovesAPIKeys() {
        let input = "Authorization: Bearer sk-proj-abcdefghijklmnopqrstuvwxyz1234567890"
        let redacted = Logger.redact(input)
        XCTAssertFalse(redacted.contains("abcdefghijklmnop"))
        XCTAssertTrue(redacted.contains("REDACTED"))
        XCTAssertEqual(Logger.redact("no key here"), "no key here")
    }

    func testMaskedKeyHidesMiddle() {
        let key = "sk-proj-abcdefghijklmnopqrstuvwxyz1234"
        let masked = APIKeyProvider.masked(key)
        XCTAssertTrue(masked.hasPrefix("sk-proj"))
        XCTAssertTrue(masked.hasSuffix("1234"))
        XCTAssertFalse(masked.contains("ghijkl"))
    }

    // MARK: Text

    func testSmartSpacing() {
        XCTAssertEqual(TextFormatter.apply(.smart, to: "see you on Friday"), "see you on Friday ")
        XCTAssertEqual(TextFormatter.apply(.smart, to: "今天下午三点开会。"), "今天下午三点开会。")
        XCTAssertEqual(TextFormatter.apply(.none, to: "abc"), "abc")
        XCTAssertEqual(TextFormatter.apply(.alwaysSpace, to: "abc"), "abc ")
    }

    // MARK: Shortcut

    func testDefaultShortcutIsOptionSpace() {
        XCTAssertEqual(KeyboardShortcut.optionSpace.displayString, "⌥ Space")
        XCTAssertTrue(KeyboardShortcut.optionSpace.hasModifiers)
    }

    func testShortcutRoundTripsThroughJSON() throws {
        let original = KeyboardShortcut.optionSpace
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(KeyboardShortcut.self, from: data)
        XCTAssertEqual(original, decoded)
    }

    // MARK: Start/end cue output (external speakers pop when a cue wakes them)

    private func output(_ uid: String, builtIn: Bool = false, headset: Bool = false, muted: Bool = false) -> AudioDeviceManager.CueOutput {
        .init(uid: uid, isBuiltIn: builtIn, isHeadset: headset, isMuted: muted)
    }

    func testCueNeverUsesExternalSpeakers() {
        let mac = output("mac", builtIn: true)
        for muted in [true, false] {
            let usb = output("usb", muted: muted)
            XCTAssertEqual(AudioDeviceManager.chooseCueOutput(alerts: usb, builtIn: mac), "mac")
            XCTAssertNil(AudioDeviceManager.chooseCueOutput(alerts: usb, builtIn: nil))
            XCTAssertNil(AudioDeviceManager.chooseCueOutput(alerts: usb, builtIn: output("mac", builtIn: true, muted: true)))
        }
    }

    func testCueUsesBuiltInOrHeadsetAlertsDevice() {
        let mac = output("mac", builtIn: true)
        XCTAssertEqual(AudioDeviceManager.chooseCueOutput(alerts: mac, builtIn: mac), "mac")
        XCTAssertEqual(AudioDeviceManager.chooseCueOutput(alerts: output("headset", headset: true), builtIn: mac), "headset")
        XCTAssertNil(AudioDeviceManager.chooseCueOutput(alerts: output("headset", headset: true, muted: true), builtIn: mac))
        XCTAssertEqual(AudioDeviceManager.chooseCueOutput(alerts: nil, builtIn: mac), "mac")
    }

    // MARK: What is sent to OpenAI

    private func freshSettings() -> (SettingsStore, () -> Void) {
        let suite = "voice-typing-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (SettingsStore(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
    }

    func testOnlyAudioIsSentByDefault() {
        let (settings, cleanUp) = freshSettings()
        defer { cleanUp() }
        XCTAssertFalse(settings.sendRecognitionContext)
        XCTAssertEqual(settings.effectivePrompt, "")
        XCTAssertFalse(settings.cleanUpTranscription)
        XCTAssertFalse(settings.saveHistory)
        XCTAssertFalse(settings.debugLogging)
        XCTAssertTrue(settings.deleteTemporaryRecordings)
    }

    func testHintsAreSentOnlyWhenSwitchedOn() {
        let (settings, cleanUp) = freshSettings()
        defer { cleanUp() }
        settings.recognitionContext = "sample sentence"
        settings.customVocabulary = "Alpha, Beta\nGamma"
        XCTAssertEqual(settings.effectivePrompt, "")
        settings.sendRecognitionContext = true
        XCTAssertEqual(settings.effectivePrompt, "sample sentence Alpha, Beta\nGamma")
        XCTAssertEqual(settings.vocabularyList, ["Alpha", "Beta", "Gamma"])
    }

    func testLanguageHints() {
        let (settings, cleanUp) = freshSettings()
        defer { cleanUp() }
        XCTAssertEqual(settings.transcriptionModel, "gpt-transcribe")
        XCTAssertEqual(settings.effectiveLanguages, ["zh", "en"])
        XCTAssertNil(settings.singleLanguageHint)          // auto-detect is the default

        settings.spokenLanguages = "JA , en"
        settings.autoDetectLanguage = false
        XCTAssertEqual(settings.effectiveLanguages, ["ja", "en"])
        XCTAssertEqual(settings.singleLanguageHint, "ja")

        settings.transcriptionModel = "whisper-1"         // takes one `language`, no list
        XCTAssertEqual(settings.effectiveLanguages, [])
    }

    func testEveryMessageHasBothLanguages() {
        // L() must return one of its two arguments.
        XCTAssertTrue(["甲", "A"].contains(L("甲", "A")))
        let errors: [DictationError] = [.noAPIKey, .invalidAPIKey, .billingUnavailable("x"), .rateLimited("x"),
                                        .networkUnavailable, .timeout, .serverError(status: 500, message: "x"),
                                        .microphonePermissionDenied, .accessibilityPermissionDenied, .noMicrophone,
                                        .emptyRecording, .emptyTranscription, .temporaryFile("x"), .audioEngine("x"),
                                        .invalidResponse, .cancelled]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty)
            XCTAssertFalse(error.shortDescription.isEmpty)
        }
    }
}
