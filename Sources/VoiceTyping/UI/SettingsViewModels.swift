import Foundation
import Combine

// View-local state for the Settings screens lives in these small observable
// objects instead of SwiftUI's @State. Reason: @State is implemented as a
// compiler macro in current SDKs, and the macro plugin only ships with full
// Xcode — using plain ObservableObjects keeps the project buildable with the
// Command Line Tools alone.

@MainActor
final class ShortcutRecorderModel: ObservableObject {
    @Published var isRecording = false
}

@MainActor
final class OpenAISettingsModel: ObservableObject {
    @Published var keyInput = ""
    @Published var isEditingKey = false
    @Published var storedKeyMasked: String? = nil
    @Published var keySource: APIKeyProvider.Source = .none
    @Published var statusMessage = ""
    @Published var statusIsError = false
    @Published var isTesting = false
    @Published var showDeleteConfirm = false
    @Published var customModel = ""
}

@MainActor
final class AudioSettingsModel: ObservableObject {
    @Published var devices: [AudioInputDevice] = []
    @Published var isTesting = false
    @Published var testMessage = ""
    @Published var peak: Float = 0
}

@MainActor
final class PrivacySettingsModel: ObservableObject {
    @Published var cleared = false
}

/// Bundle of all per-window view models, created once per Settings window.
@MainActor
final class SettingsViewModels {
    let shortcut = ShortcutRecorderModel()
    let openAI = OpenAISettingsModel()
    let audio = AudioSettingsModel()
    let privacy = PrivacySettingsModel()
}
