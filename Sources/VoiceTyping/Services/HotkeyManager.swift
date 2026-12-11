import AppKit
import CoreGraphics

/// Global shortcut detection using a CGEvent tap.
///
/// Why an event tap and not `NSEvent.addGlobalMonitor` or Carbon hotkeys?
///  - We need *both* key-down and key-up for push-to-talk. Carbon's
///    RegisterEventHotKey delivers both, but it cannot suppress the key
///    event, so Option+Space would also type a space into the target app.
///  - An active event tap can swallow the matching keystroke so nothing
///    leaks into the focused application, and it reports key repeats so we
///    can ignore them.
/// An active keyboard tap requires the Accessibility permission, which the
/// app needs anyway to paste with ⌘V. No Input Monitoring permission is used.
@MainActor
final class HotkeyManager {

    enum Event { case pressed, released }

    var shortcut: KeyboardShortcut
    var onEvent: ((Event) -> Void)?

    private(set) var isInstalled = false
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var keyIsDown = false
    /// Set while the shortcut key is held so the matching key-up is swallowed
    /// even if the modifier was released first.
    private var swallowNextKeyUp = false

    init(shortcut: KeyboardShortcut) {
        self.shortcut = shortcut
    }

    /// Installs the tap. Returns false if the system refused (usually because
    /// Accessibility permission is missing).
    @discardableResult
    func install() -> Bool {
        if isInstalled { return true }
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
                return manager.handle(type: type, event: event)
            },
            userInfo: refcon
        ) else {
            Logger.shared.warn("Could not create event tap (Accessibility permission missing?)")
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isInstalled = true
        Logger.shared.info("Global shortcut installed: \(shortcut.displayString)")
        return true
    }

    func uninstall() {
        guard isInstalled else { return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        runLoopSource = nil
        isInstalled = false
        keyIsDown = false
        swallowNextKeyUp = false
    }

    /// Called from the tap callback (main run loop).
    nonisolated private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The tap is on the main run loop, so hopping to MainActor is safe.
        MainActor.assumeIsolated {
            handleIsolated(type: type, event: event)
        }
    }

    private func handleIsolated(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS disables taps that are slow to respond; re-enable.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            Logger.shared.warn("Event tap was disabled by the system; re-enabled")
            return Unmanaged.passUnretained(event)

        case .keyDown:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            guard keyCode == shortcut.keyCode else { return Unmanaged.passUnretained(event) }
            let flags = HotkeyManager.relevantFlags(event.flags)
            let wanted = shortcut.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags == wanted else { return Unmanaged.passUnretained(event) }

            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if isRepeat { return nil }              // swallow repeats silently
            if keyIsDown { return nil }
            keyIsDown = true
            swallowNextKeyUp = true
            onEvent?(.pressed)
            return nil                              // don't type the key into the app

        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            guard keyCode == shortcut.keyCode, swallowNextKeyUp else { return Unmanaged.passUnretained(event) }
            swallowNextKeyUp = false
            if keyIsDown {
                keyIsDown = false
                onEvent?(.released)
            }
            return nil

        case .flagsChanged:
            // Push-to-talk: releasing the modifier while the key is still held
            // should also end the recording, otherwise the user has to release
            // the key exactly last.
            if keyIsDown {
                let flags = HotkeyManager.relevantFlags(event.flags)
                let wanted = shortcut.modifierFlags.intersection([.command, .option, .control, .shift])
                if !flags.isSuperset(of: wanted) {
                    keyIsDown = false
                    onEvent?(.released)
                }
            }
            return Unmanaged.passUnretained(event)

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    nonisolated private static func relevantFlags(_ flags: CGEventFlags) -> NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        return result
    }
}
