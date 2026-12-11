import AppKit
import Combine

/// Owns the NSStatusItem and its menu. Reflects recording / transcribing state in the icon.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let appState: AppState
    private let settingsWindow: SettingsWindowController
    private var cancellables = Set<AnyCancellable>()
    private var spinnerTimer: Timer?
    private var spinnerPhase = 0

    init(appState: AppState) {
        self.appState = appState
        self.settingsWindow = SettingsWindowController(appState: appState)
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.toolTip = AppInfo.name
        updateIcon(for: .idle)

        appState.$status
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] status in self?.updateIcon(for: status) }
            .store(in: &cancellables)
    }

    func showSettings(tab: SettingsTab? = nil) { settingsWindow.show(tab: tab) }

    // MARK: Icon

    /// The icon is static while idle and while recording. The only timer is
    /// the small "working" animation, and it lives only while transcribing.
    private func updateIcon(for status: DictationStatus) {
        spinnerTimer?.invalidate()
        spinnerTimer = nil
        guard let button = statusItem.button else { return }
        switch status {
        case .idle:
            button.image = NSImage(systemSymbolName: "mic", accessibilityDescription: L("待命", "Idle"))
            button.contentTintColor = nil
        case .recording:
            button.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: L("正在录音", "Recording"))
            button.contentTintColor = .systemRed
        case .transcribing:
            button.contentTintColor = .systemBlue
            let frames = ["circle.dotted", "circle.dashed", "circle.dashed.inset.filled", "circle.dotted"]
            let label = L("正在转写", "Transcribing")
            spinnerPhase = 0
            button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: label)
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.appState.status == .transcribing else { return }
                    self.spinnerPhase = (self.spinnerPhase + 1) % frames.count
                    self.statusItem.button?.image = NSImage(systemSymbolName: frames[self.spinnerPhase], accessibilityDescription: label)
                }
            }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            spinnerTimer = timer
        }
        button.image?.isTemplate = (status == .idle)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = appState
        state.recheckPermissions()

        let statusLine: String
        switch state.status {
        case .idle:
            if !state.isAPIKeyConfigured {
                statusLine = L("还没有填 API key", "No API key yet")
            } else if !state.permissions.accessibilityGranted {
                statusLine = L("还差辅助功能权限，快捷键暂时不能用", "Accessibility is missing, so the shortcut is off")
            } else {
                let keys = state.settings.shortcut.displayString
                switch state.settings.activationMode {
                case .pushToTalk: statusLine = L("可以用了：按住 \(keys) 说话", "Ready: hold \(keys) and speak")
                case .toggle: statusLine = L("可以用了：按 \(keys) 开始，再按一次结束", "Ready: press \(keys) to start, again to stop")
                }
            }
        case .recording: statusLine = L("正在录音…", "Recording…")
        case .transcribing: statusLine = L("正在转写…", "Transcribing…")
        }
        let statusMenuItem = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        if !state.isAPIKeyConfigured {
            menu.addItem(warningItem(L("填入 OpenAI API key…", "Add your OpenAI API key…"), #selector(openKeySettings)))
        }
        if !state.permissions.accessibilityGranted {
            menu.addItem(warningItem(L("打开辅助功能权限…", "Grant Accessibility access…"), #selector(grantAccessibility)))
        }
        if !state.permissions.microphoneGranted {
            menu.addItem(warningItem(L("打开麦克风权限…", "Grant Microphone access…"), #selector(grantMicrophone)))
        }
        if let error = state.lastError {
            let item = NSMenuItem(title: L("上次出错：\(error.shortDescription)", "Last error: \(error.shortDescription)"),
                                  action: #selector(showLastError), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let startItem = NSMenuItem(title: L("开始录音", "Start Dictation"), action: #selector(startDictation), keyEquivalent: "")
        startItem.target = self
        startItem.isEnabled = state.status == .idle
        menu.addItem(startItem)

        let stopItem = NSMenuItem(title: L("结束录音并转写", "Stop and Transcribe"), action: #selector(stopDictation), keyEquivalent: "")
        stopItem.target = self
        stopItem.isEnabled = state.status == .recording
        menu.addItem(stopItem)

        if state.status != .idle {
            let cancelItem = NSMenuItem(title: L("取消这一次", "Cancel"), action: #selector(cancelDictation), keyEquivalent: "")
            cancelItem.target = self
            menu.addItem(cancelItem)
        }
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: L("设置…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let micTest = NSMenuItem(title: L("测试麦克风", "Test Microphone"), action: #selector(testMicrophone), keyEquivalent: "")
        micTest.target = self
        menu.addItem(micTest)

        let apiTest = NSMenuItem(title: L("测试 OpenAI 连接", "Test OpenAI Connection"), action: #selector(testConnection), keyEquivalent: "")
        apiTest.target = self
        apiTest.isEnabled = state.isAPIKeyConfigured
        menu.addItem(apiTest)
        menu.addItem(.separator())

        // Recent transcriptions submenu
        let recent = NSMenuItem(title: L("最近的转写", "Recent Transcriptions"), action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        recentMenu.autoenablesItems = false
        if state.history.entries.isEmpty {
            let empty = NSMenuItem(title: L("还没有", "Nothing yet"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            recentMenu.addItem(empty)
        } else {
            for entry in state.history.entries.prefix(10) {
                let preview = entry.text.count > 60 ? String(entry.text.prefix(60)) + "…" : entry.text
                let item = NSMenuItem(title: preview, action: #selector(copyRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.text
                item.toolTip = L("点一下复制", "Click to copy")
                recentMenu.addItem(item)
            }
            recentMenu.addItem(.separator())
            let clear = NSMenuItem(title: L("清空", "Clear"), action: #selector(clearHistory), keyEquivalent: "")
            clear.target = self
            recentMenu.addItem(clear)
        }
        if !state.settings.saveHistory {
            recentMenu.addItem(.separator())
            let note = NSMenuItem(title: L("只留在内存里，退出就没了（设置 → 隐私）", "Kept in memory only, gone when you quit (Settings → Privacy)"),
                                  action: nil, keyEquivalent: "")
            note.isEnabled = false
            recentMenu.addItem(note)
        }
        recent.submenu = recentMenu
        menu.addItem(recent)

        let logs = NSMenuItem(title: L("打开日志文件夹", "Open Logs Folder"), action: #selector(openLogs), keyEquivalent: "")
        logs.target = self
        menu.addItem(logs)
        menu.addItem(.separator())

        let quit = NSMenuItem(title: L("退出 \(AppInfo.name)", "Quit \(AppInfo.name)"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func warningItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        return item
    }

    // MARK: Actions

    @objc private func startDictation() { appState.startDictation() }
    @objc private func stopDictation() { appState.stopDictationAndTranscribe() }
    @objc private func cancelDictation() { appState.cancelDictation() }
    @objc private func openSettings() { settingsWindow.show() }
    @objc private func openKeySettings() { settingsWindow.show(tab: .openAI) }
    @objc private func openLogs() { NSWorkspace.shared.open(Logger.shared.logDirectory) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func clearHistory() { appState.history.clear() }
    @objc private func grantAccessibility() {
        settingsWindow.show(tab: .general)          // keeps the checklist up to date while the user is in System Settings
        appState.permissions.requestAccessibility()
        appState.permissions.openAccessibilitySettings()
    }
    @objc private func grantMicrophone() {
        Task {
            let ok = await appState.permissions.requestMicrophone()
            if !ok { appState.permissions.openMicrophoneSettings() }
        }
    }

    @objc private func copyRecent(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { ClipboardManager.setText(text) }
    }

    @objc private func showLastError() {
        guard let error = appState.lastError else { return }
        let alert = NSAlert()
        alert.messageText = AppInfo.name
        alert.informativeText = error.errorDescription ?? ""
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func testMicrophone() { settingsWindow.show(tab: .audio) }

    @objc private func testConnection() {
        Task {
            let result = await appState.testConnection()
            let alert = NSAlert()
            alert.messageText = L("OpenAI 连接", "OpenAI Connection")
            switch result {
            case .success(let message):
                alert.informativeText = message
                alert.alertStyle = .informational
            case .failure(let error):
                alert.informativeText = error.errorDescription ?? ""
                alert.alertStyle = .warning
            }
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}
