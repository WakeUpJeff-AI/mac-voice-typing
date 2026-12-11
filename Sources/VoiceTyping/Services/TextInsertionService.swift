import AppKit
import Carbon.HIToolbox

/// Inserts text into the application that was active when dictation started.
///
/// Strategy (works in native apps, Electron apps such as VS Code / Slack,
/// terminals, and browsers):
///   1. Snapshot the clipboard.
///   2. Put the transcription on the clipboard.
///   3. Re-activate the original app if focus moved.
///   4. Post a synthetic ⌘V key event.
///   5. After a short delay, restore the original clipboard.
///
/// Requires the Accessibility permission for the synthetic keystroke.
@MainActor
final class TextInsertionService {

    struct Target {
        let app: NSRunningApplication?
        var name: String { app?.localizedName ?? "unknown app" }
    }

    /// Captures the frontmost application so we can return to it later.
    func captureTarget() -> Target {
        Target(app: NSWorkspace.shared.frontmostApplication)
    }

    func insert(_ text: String, into target: Target, restoreClipboardAfter delay: TimeInterval = 0.8) async throws {
        guard AXIsProcessTrusted() else { throw DictationError.accessibilityPermissionDenied }

        let snapshot = ClipboardManager.snapshot()
        let changeCount = ClipboardManager.setText(text)

        // Return focus to the original app if it lost it (e.g. the user clicked elsewhere).
        if let app = target.app, !app.isTerminated, NSWorkspace.shared.frontmostApplication != app {
            app.activate()
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        // Give the pasteboard a moment to settle, then paste.
        try? await Task.sleep(nanoseconds: 40_000_000)
        postCommandV(to: target.app)
        Logger.shared.info("Pasted \(text.count) characters into \(target.name)")

        // Restore the previous clipboard once the target app has consumed the paste.
        let restoreDelay = delay
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(restoreDelay * 1_000_000_000))
            ClipboardManager.restore(snapshot, ifChangeCountIs: changeCount)
        }
    }

    private func postCommandV(to app: NSRunningApplication?) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        // The target app is frontmost at this point, so a system-level post is
        // the most broadly compatible path (native, Electron, terminals, browsers).
        _ = app
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
