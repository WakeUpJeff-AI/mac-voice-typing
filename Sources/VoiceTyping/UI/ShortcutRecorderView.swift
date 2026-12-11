import AppKit
import SwiftUI

/// Click, then press a key combination to record a new global shortcut.
struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyboardShortcut
    @ObservedObject var model: ShortcutRecorderModel

    var body: some View {
        HStack(spacing: 8) {
            ShortcutCaptureField(model: model) { captured in
                shortcut = captured
                model.isRecording = false
            }
            .frame(width: 180, height: 26)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(model.isRecording ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: 1)
            )
            .overlay(
                Text(model.isRecording ? L("按下新的快捷键…", "Press keys…") : shortcut.displayString)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(model.isRecording ? Color.accentColor : Color.primary)
                    .allowsHitTesting(false)
            )
            .onTapGesture { model.isRecording.toggle() }

            Button(L("恢复默认", "Reset")) { shortcut = .optionSpace }
                .controlSize(.small)
        }
    }
}

/// NSView that becomes first responder while recording and captures the next key press.
struct ShortcutCaptureField: NSViewRepresentable {
    @ObservedObject var model: ShortcutRecorderModel
    var onCapture: (KeyboardShortcut) -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.onCapture = onCapture
        view.onCancel = { [model] in model.isRecording = false }
        return view
    }

    func updateNSView(_ nsView: CaptureView, context: Context) {
        nsView.onCapture = onCapture
        nsView.onCancel = { [model] in model.isRecording = false }
        if model.isRecording {
            nsView.window?.makeFirstResponder(nsView)
        } else if nsView.window?.firstResponder == nsView {
            nsView.window?.makeFirstResponder(nil)
        }
    }

    final class CaptureView: NSView {
        var onCapture: ((KeyboardShortcut) -> Void)?
        var onCancel: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { // Escape cancels
                onCancel?()
                return
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Require at least one modifier unless it's a function key, to avoid hijacking plain typing.
            let isFunctionKey = event.modifierFlags.contains(.function) && (event.keyCode >= 96 && event.keyCode <= 122)
            guard !flags.isEmpty || isFunctionKey else {
                NSSound.beep()
                return
            }
            onCapture?(KeyboardShortcut(keyCode: event.keyCode, modifiers: flags.rawValue))
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            // Route ⌘-combinations here too instead of letting the menu bar eat them.
            if window?.firstResponder == self {
                keyDown(with: event)
                return true
            }
            return false
        }
    }
}
