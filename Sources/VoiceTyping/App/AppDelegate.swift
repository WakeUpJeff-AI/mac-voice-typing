import AppKit

/// Entry point. The app is AppKit-hosted (menu bar / NSStatusItem) and uses
/// SwiftUI for the Settings window and the overlay content.
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState!
    private var menuBar: MenuBarController!

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Logger.shared.info("\(AppInfo.name) \(AppInfo.version) launched (\(Bundle.main.bundleIdentifier ?? "no bundle"))")
        installEditMenu()
        appState = AppState()
        menuBar = MenuBarController(appState: appState)
        appState.start()
        // First run, or something is missing: show the checklist instead of
        // firing system permission dialogs at the user.
        // (`--no-setup-window` starts quietly; used when measuring idle cost.)
        if appState.needsSetup, !CommandLine.arguments.contains("--no-setup-window") {
            menuBar.showSettings(tab: .general)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        appState?.recheckPermissions()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.cancelDictation()
        appState?.hotkey.uninstall()
        AudioRecorder.purgeTemporaryFiles()
        Logger.shared.info("\(AppInfo.name) quit")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A menu bar app has no visible main menu, but text fields still take
    /// ⌘V / ⌘C / ⌘X / ⌘A / ⌘Z from it. Without this, pasting the API key
    /// with the keyboard does nothing.
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}
