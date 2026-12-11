import Foundation

/// Names used across the app. Keep these in step with build.sh.
enum AppInfo {
    static let name = "Voice Typing"
    static let bundleID = "io.github.wakeupjeff-ai.voice-typing"
    /// Folder name for logs, history and temporary recordings.
    static let folderName = "VoiceTyping"
    static let repository = "WakeUpJeff-AI/mac-voice-typing"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }
}

/// The interface is Chinese when the system's first language is Chinese, English otherwise.
let useChinese = (Locale.preferredLanguages.first ?? "").hasPrefix("zh")

func L(_ zh: String, _ en: String) -> String { useChinese ? zh : en }
