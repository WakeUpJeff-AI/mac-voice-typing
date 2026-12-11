import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, openAI, audio, transcription, privacy, advanced
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L("通用", "General")
        case .openAI: return L("OpenAI 接口", "OpenAI API")
        case .audio: return L("麦克风", "Microphone")
        case .transcription: return L("文字", "Text")
        case .privacy: return L("隐私", "Privacy")
        case .advanced: return L("高级", "Advanced")
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .openAI: return "key"
        case .audio: return "mic"
        case .transcription: return "text.quote"
        case .privacy: return "hand.raised"
        case .advanced: return "wrench.and.screwdriver"
        }
    }
}

@MainActor
final class SettingsTabSelection: ObservableObject {
    @Published var tab: SettingsTab = .general
}

/// Hosts the SwiftUI settings in a standard macOS window.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let appState: AppState
    private let selection = SettingsTabSelection()
    private let models = SettingsViewModels()

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    func show(tab: SettingsTab? = nil) {
        if let tab { selection.tab = tab }
        if window == nil {
            let view = SettingsView(appState: appState, selection: selection, models: models)
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = L("\(AppInfo.name) 设置", "\(AppInfo.name) Settings")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 640, height: 620))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        // While the window is open, keep the permission rows up to date.
        appState.permissions.startPollingIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closing the window ends everything it started: the permission check
    /// and a microphone test that was left running.
    func windowWillClose(_ notification: Notification) {
        appState.permissions.stopPolling()
        if models.audio.isTesting {
            appState.recorder.cancel()
            models.audio.isTesting = false
        }
    }
}
