import AppKit
import AVFoundation
import ApplicationServices

/// Microphone and Accessibility permission handling.
///
/// Only two permissions are needed:
///  - Microphone: to record your voice.
///  - Accessibility: to observe the global shortcut (CGEvent tap) and to send
///    the ⌘V keystroke that pastes the transcription. No Input Monitoring is
///    required because an *active* event tap is covered by Accessibility.
///
/// Nothing here runs while the app is idle. The state is re-read when
/// something happens (the menu opens, the app becomes active, the system
/// announces an Accessibility change, dictation starts). The one repeating
/// timer runs only while the Settings window is open and a permission is
/// still missing.
@MainActor
final class PermissionManager: ObservableObject {
    static let shared = PermissionManager()

    @Published private(set) var microphoneStatus: AVAuthorizationStatus = .notDetermined
    @Published private(set) var accessibilityGranted: Bool = false

    private var pollTimer: Timer?
    private var accessibilityObserver: NSObjectProtocol?

    private init() {
        refresh()
        // macOS posts this when the Accessibility list changes. It is not a
        // documented contract, so it is only a shortcut: the other refresh
        // points above still cover the case where it never arrives.
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The new state is readable a moment after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    var microphoneGranted: Bool { microphoneStatus == .authorized }
    var allGranted: Bool { microphoneGranted && accessibilityGranted }

    /// Re-reads both permissions. Never shows a system dialog.
    func refresh() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic != microphoneStatus { microphoneStatus = mic }

        let trusted = AXIsProcessTrusted()
        if trusted != accessibilityGranted {
            accessibilityGranted = trusted
            if trusted { NotificationCenter.default.post(name: .accessibilityGranted, object: nil) }
        }
        if allGranted { stopPolling() }
    }

    /// Requests microphone access if not yet decided. Returns the final decision.
    /// Shows the system dialog, so call it only after the user asked for it.
    func requestMicrophone() async -> Bool {
        refresh()
        switch microphoneStatus {
        case .authorized:
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            refresh()
            return granted
        default:
            return false
        }
    }

    /// Shows the system Accessibility dialog. Call it only after the user asked for it.
    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    /// Checks once a second so the Settings window updates when the user flips
    /// a switch in System Settings. Stops by itself once everything is granted;
    /// the Settings window stops it when it closes.
    func startPollingIfNeeded() {
        refresh()
        guard !allGranted, pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    var isPolling: Bool { pollTimer != nil }

    func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    private func open(_ urlString: String) {
        if let url = URL(string: urlString) { NSWorkspace.shared.open(url) }
    }
}

extension Notification.Name {
    static let accessibilityGranted = Notification.Name("VoiceTyping.accessibilityGranted")
}
