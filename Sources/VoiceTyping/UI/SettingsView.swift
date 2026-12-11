import SwiftUI
import AVFoundation

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var selection: SettingsTabSelection
    @ObservedObject private var settings: SettingsStore
    @ObservedObject private var permissions: PermissionManager
    private let models: SettingsViewModels

    init(appState: AppState, selection: SettingsTabSelection, models: SettingsViewModels) {
        self.appState = appState
        self.selection = selection
        self.settings = appState.settings
        self.permissions = appState.permissions
        self.models = models
    }

    var body: some View {
        TabView(selection: $selection.tab) {
            GeneralSettingsView(appState: appState, selection: selection, settings: settings,
                                permissions: permissions, shortcutModel: models.shortcut)
                .tabItem { Label(SettingsTab.general.title, systemImage: SettingsTab.general.icon) }
                .tag(SettingsTab.general)
            OpenAISettingsView(appState: appState, settings: settings, model: models.openAI)
                .tabItem { Label(SettingsTab.openAI.title, systemImage: SettingsTab.openAI.icon) }
                .tag(SettingsTab.openAI)
            AudioSettingsView(appState: appState, settings: settings, permissions: permissions, model: models.audio)
                .tabItem { Label(SettingsTab.audio.title, systemImage: SettingsTab.audio.icon) }
                .tag(SettingsTab.audio)
            TranscriptionSettingsView(settings: settings)
                .tabItem { Label(SettingsTab.transcription.title, systemImage: SettingsTab.transcription.icon) }
                .tag(SettingsTab.transcription)
            PrivacySettingsView(appState: appState, settings: settings, model: models.privacy)
                .tabItem { Label(SettingsTab.privacy.title, systemImage: SettingsTab.privacy.icon) }
                .tag(SettingsTab.privacy)
            AdvancedSettingsView(settings: settings)
                .tabItem { Label(SettingsTab.advanced.title, systemImage: SettingsTab.advanced.icon) }
                .tag(SettingsTab.advanced)
        }
        .frame(width: 640, height: 620)
        .onAppear { permissions.refresh() }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var selection: SettingsTabSelection
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var shortcutModel: ShortcutRecorderModel

    private var ready: Bool {
        appState.isAPIKeyConfigured && permissions.microphoneGranted && permissions.accessibilityGranted
    }

    var body: some View {
        Form {
            Section(L("准备工作（三样都打勾才能用）", "Setup (all three are needed)")) {
                SetupRow(title: L("OpenAI API key", "OpenAI API key"),
                         done: appState.isAPIKeyConfigured,
                         doneText: L("已填", "Added"), missingText: L("还没填", "Missing"),
                         detail: L("用你自己的 key 调用 OpenAI 的语音转文字接口。key 只存在这台 Mac 的钥匙串里。",
                                   "Your own key is used to call OpenAI's speech-to-text API. It is stored only in this Mac's Keychain."),
                         buttonTitle: L("去填…", "Add…")) {
                    selection.tab = .openAI
                }
                SetupRow(title: L("麦克风", "Microphone"),
                         done: permissions.microphoneGranted,
                         doneText: L("已允许", "Allowed"), missingText: L("还没允许", "Not allowed"),
                         detail: L("用来录你说的话。只在你按住快捷键的时候录。",
                                   "Records your voice, only while you hold the shortcut."),
                         buttonTitle: L("允许…", "Allow…")) {
                    Task {
                        let ok = await permissions.requestMicrophone()
                        if !ok { permissions.openMicrophoneSettings() }
                    }
                }
                SetupRow(title: L("辅助功能", "Accessibility"),
                         done: permissions.accessibilityGranted,
                         doneText: L("已允许", "Allowed"), missingText: L("还没允许", "Not allowed"),
                         detail: L("两个用途：在别的 App 里也能认出快捷键；把转好的文字用 ⌘V 粘贴到光标处。点按钮后在系统设置的列表里打开 \(AppInfo.name)。",
                                   "Two uses: noticing the shortcut while another app is in front, and pasting the text at the cursor with ⌘V. After clicking, turn on \(AppInfo.name) in the System Settings list."),
                         buttonTitle: L("允许…", "Allow…")) {
                    permissions.requestAccessibility()
                    permissions.openAccessibilitySettings()
                    permissions.startPollingIfNeeded()
                }
                if ready {
                    Text(L("都好了。把光标放进任何输入框，\(settings.activationMode == .pushToTalk ? "按住" : "按一下") \(settings.shortcut.displayString) 说话。",
                           "All set. Put the cursor in any text field and \(settings.activationMode == .pushToTalk ? "hold" : "press") \(settings.shortcut.displayString) to speak."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("怎么触发", "How to start")) {
                Picker(L("方式", "Mode"), selection: $settings.activationMode) {
                    ForEach(ActivationMode.allCases) { mode in Text(mode.label).tag(mode) }
                }
                .pickerStyle(.radioGroup)
                LabeledContent(L("快捷键", "Shortcut")) {
                    ShortcutRecorderView(shortcut: $settings.shortcut, model: shortcutModel)
                }
                Text(L("点一下框，再按新的组合键。默认是 Option + 空格。和别的 App 冲突时在这里换一个。",
                       "Click the field, then press a new combination. The default is Option + Space. Change it here if it clashes with another app."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("提示", "Feedback")) {
                Toggle(L("开始和结束时响一声", "Play a sound at start and end"), isOn: $settings.playSounds)
                Text(L("提示音只在 Mac 自带的喇叭或耳机上响，不会从外接音箱出来。",
                       "The sound plays on the Mac's own speaker or a headset, never on external speakers."))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(L("录音时在屏幕下方显示小浮窗", "Show a small overlay while dictating"), isOn: $settings.showOverlay)
                Toggle(L("转好后自动粘贴到光标处", "Paste the result at the cursor"), isOn: $settings.autoPaste)
                if !settings.autoPaste {
                    Text(L("关掉后，文字只放进剪贴板，你自己按 ⌘V。",
                           "When off, the text is only copied to the clipboard. Press ⌘V yourself."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("启动", "Startup")) {
                Toggle(L("登录时自动打开", "Open at Login"), isOn: $settings.launchAtLogin)
            }
        }
        .formStyle(.grouped)
    }
}

struct SetupRow: View {
    var title: String
    var done: Bool
    var doneText: String
    var missingText: String
    var detail: String
    var buttonTitle: String
    var action: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: done ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(done ? Color.green : Color.red)
                    Text(title).fontWeight(.medium)
                    Text(done ? doneText : missingText).foregroundStyle(.secondary)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !done {
                Button(buttonTitle, action: action)
            }
        }
    }
}

// MARK: - OpenAI

struct OpenAISettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settings: SettingsStore
    @ObservedObject var model: OpenAISettingsModel

    var body: some View {
        Form {
            Section("API key") {
                HStack {
                    Image(systemName: model.keySource == .none ? "xmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(model.keySource == .none ? Color.red : Color.green)
                    VStack(alignment: .leading) {
                        Text(model.keySource == .none ? L("还没有填 API key", "No API key yet") : L("API key 已保存在钥匙串", "API key saved in Keychain"))
                            .fontWeight(.medium)
                        Text(model.keySource == .none
                             ? L("把 key 贴到下面。它只存在这台 Mac 的钥匙串里。", "Paste a key below. It is stored only in this Mac's Keychain.")
                             : (model.storedKeyMasked ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if model.isEditingKey || model.keySource == .none {
                    SecureField("sk-…", text: $model.keyInput)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Button(L("保存到钥匙串", "Save to Keychain")) { saveKey() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.keyInput.trimmingCharacters(in: .whitespacesAndNewlines).count < 20)
                        if model.isEditingKey {
                            Button(L("取消", "Cancel")) { model.isEditingKey = false; model.keyInput = "" }
                        }
                    }
                } else {
                    HStack {
                        Button(L("换一个 key…", "Replace Key…")) { model.isEditingKey = true; model.keyInput = "" }
                        Button(L("删除 key", "Delete Key"), role: .destructive) { model.showDeleteConfirm = true }
                        Button(model.isTesting ? L("正在测试…", "Testing…") : L("测试连接", "Test Connection")) { testConnection() }
                            .disabled(model.isTesting)
                    }
                }
                if !model.statusMessage.isEmpty {
                    Text(model.statusMessage)
                        .font(.caption)
                        .foregroundStyle(model.statusIsError ? Color.red : Color.green)
                        .textSelection(.enabled)
                }
                Text(L("key 在 platform.openai.com 的 API keys 页面创建。API 按用量单独收费，ChatGPT 会员不包含。保存后会自动测试一次连接。",
                       "Create a key at platform.openai.com → API keys. API usage is billed separately; a ChatGPT subscription does not include it. Saving runs one connection test."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("转写模型", "Transcription model")) {
                Picker(L("模型", "Model"), selection: modelBinding) {
                    ForEach(SettingsStore.availableModels, id: \.self) { Text($0).tag($0) }
                    Text(L("自己填…", "Custom…")).tag("__custom__")
                }
                if !SettingsStore.availableModels.contains(settings.transcriptionModel) {
                    TextField(L("模型名称", "Model identifier"), text: $model.customModel, onCommit: {
                        if !model.customModel.isEmpty { settings.transcriptionModel = model.customModel }
                    })
                    .textFieldStyle(.roundedBorder)
                    Text(L("现在用的是：\(settings.transcriptionModel)", "Current: \(settings.transcriptionModel)"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField(L("你会说的语言（语言代码）", "Languages you speak (ISO codes)"), text: $settings.spokenLanguages)
                    .textFieldStyle(.roundedBorder)
                if settings.transcriptionModel.hasPrefix("gpt-transcribe") {
                    Text(L("gpt-transcribe 可以在一段录音里同时认出几种语言，中英混着说要靠它。默认 zh, en（中文、英文）。",
                           "gpt-transcribe can detect several languages in one recording, which mixed Chinese/English speech needs. Default: zh, en."))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(L("注意：这个模型每段录音只认一种语言，中英混说时可能丢掉其中一种。混说请用 gpt-transcribe。",
                           "Note: this model detects one language per recording, so mixed speech may lose one of them. Use gpt-transcribe for mixed speech."))
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            Section(L("识别提示（可选）", "Hints (optional)")) {
                Toggle(L("每次录音时附带下面的提示", "Send the hints below with each recording"), isOn: $settings.sendRecognitionContext)
                Text(L("关（默认）：只发录音、模型名和语言代码，返回什么就贴什么。开：下面两段文字也会一起发给 OpenAI。模型把它当成「你平时怎么说话」的样本，不是指令。专有名词总被认错时再打开。",
                       "Off (default): only the recording, the model name and the language codes are sent, and the result is pasted unchanged. On: the two texts below are sent to OpenAI as well. The model reads them as a sample of how you talk, not as instructions. Turn it on if names keep coming out wrong."))
                    .font(.caption).foregroundStyle(.secondary)

                Text(L("说话样本", "Sample of how you talk")).font(.callout)
                TextEditor(text: $settings.recognitionContext)
                    .font(.system(size: 12))
                    .frame(minHeight: 80)
                    .disabled(!settings.sendRecognitionContext)
                Button(L("恢复默认样本", "Reset sample")) { settings.resetRecognitionContext() }.controlSize(.small)

                Text(L("我的词表（逗号分隔：产品名、人名、行话）", "My vocabulary (comma-separated: product names, people, jargon)")).font(.callout)
                TextEditor(text: $settings.customVocabulary)
                    .font(.system(size: 12))
                    .frame(minHeight: 60)
                    .disabled(!settings.sendRecognitionContext)
                Button(L("恢复默认词表", "Reset vocabulary")) { settings.resetVocabulary() }.controlSize(.small)
                Toggle(L("词表同时作为 keywords 参数发送（试验性，只对 gpt-transcribe 发）",
                         "Also send the vocabulary as `keywords` (experimental, gpt-transcribe only)"),
                       isOn: $settings.sendVocabularyAsKeywords)
                    .disabled(!settings.sendRecognitionContext)
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshKeyState() }
        .confirmationDialog(L("从钥匙串删除 API key？", "Delete the API key from Keychain?"), isPresented: $model.showDeleteConfirm) {
            Button(L("删除 key", "Delete Key"), role: .destructive) { deleteKey() }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(L("以后可以随时再填一个。", "You can add a new key at any time."))
        }
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { SettingsStore.availableModels.contains(settings.transcriptionModel) ? settings.transcriptionModel : "__custom__" },
            set: { newValue in
                if newValue == "__custom__" {
                    model.customModel = settings.transcriptionModel
                    if SettingsStore.availableModels.contains(model.customModel) { model.customModel = "" }
                    settings.transcriptionModel = model.customModel.isEmpty ? "custom-model" : model.customModel
                } else {
                    settings.transcriptionModel = newValue
                }
            })
    }

    private func refreshKeyState() {
        let resolved = APIKeyProvider.resolve()
        model.keySource = resolved.source
        model.storedKeyMasked = resolved.key.map { APIKeyProvider.masked($0) }
        appState.refreshAPIKeyStatus()
    }

    private func saveKey() {
        let trimmed = model.keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try KeychainService.shared.saveAPIKey(trimmed)
            model.keyInput = ""
            model.isEditingKey = false
            model.statusMessage = L("已保存到钥匙串。", "Saved to Keychain.")
            model.statusIsError = false
            Logger.shared.info("API key saved to Keychain")
            refreshKeyState()
            testConnection()
        } catch {
            model.statusMessage = error.localizedDescription
            model.statusIsError = true
        }
    }

    private func deleteKey() {
        do {
            try KeychainService.shared.deleteAPIKey()
            model.statusMessage = L("已从钥匙串删除。", "Deleted from Keychain.")
            model.statusIsError = false
            Logger.shared.info("API key deleted from Keychain")
            refreshKeyState()
        } catch {
            model.statusMessage = error.localizedDescription
            model.statusIsError = true
        }
    }

    private func testConnection() {
        model.isTesting = true
        model.statusMessage = L("正在测试连接…", "Testing connection…")
        model.statusIsError = false
        Task {
            let result = await appState.testConnection()
            switch result {
            case .success(let message):
                model.statusMessage = message
                model.statusIsError = false
            case .failure(let error):
                model.statusMessage = error.errorDescription ?? ""
                model.statusIsError = true
            }
            model.isTesting = false
        }
    }
}

// MARK: - Audio

struct AudioSettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settings: SettingsStore
    @ObservedObject var permissions: PermissionManager
    @ObservedObject var model: AudioSettingsModel
    @ObservedObject private var recorder: AudioRecorder

    init(appState: AppState, settings: SettingsStore, permissions: PermissionManager, model: AudioSettingsModel) {
        self.appState = appState
        self.settings = settings
        self.permissions = permissions
        self.model = model
        self.recorder = appState.recorder
    }

    var body: some View {
        Form {
            Section(L("用哪个麦克风", "Which microphone")) {
                Picker(L("输入设备", "Input device"), selection: $settings.preferredInputDeviceUID) {
                    Text(L("跟随系统", "System default") + (AudioDeviceManager.defaultInputDevice().map { " (\($0.name))" } ?? ""))
                        .tag("")
                    ForEach(model.devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                Button(L("刷新列表", "Refresh list")) { model.devices = AudioDeviceManager.inputDevices() }.controlSize(.small)
                if model.devices.isEmpty {
                    Text(L("没有找到输入设备。", "No input devices found.")).font(.caption).foregroundStyle(.red)
                }
            }
            Section(L("试一下", "Try it")) {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(recorder.level))
                        .progressViewStyle(.linear)
                    HStack {
                        Button(model.isTesting ? L("停止", "Stop") : L("测试麦克风", "Test Microphone")) { toggleTest() }
                            .disabled(appState.status != .idle && !model.isTesting)
                        if model.isTesting {
                            Text(L("现在说话… 最高 \(Int(model.peak * 100))%", "Speak now… peak \(Int(model.peak * 100))%"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !model.testMessage.isEmpty {
                        Text(model.testMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(L("测试只在本机看音量，不上传任何东西。", "The test only shows the level on this Mac. Nothing is uploaded."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("录音格式", "Format")) {
                Text(L("16 kHz 单声道 WAV，每秒大约 32 KB。不按快捷键时不录音，麦克风是关着的。",
                       "16 kHz mono WAV, about 32 KB per second. Nothing is recorded and the microphone is closed unless the shortcut is held."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.devices = AudioDeviceManager.inputDevices() }
        .onDisappear { if model.isTesting { stopTest() } }
        .onChange(of: recorder.level) { _, newValue in
            if model.isTesting { model.peak = max(model.peak, newValue) }
        }
    }

    private func toggleTest() {
        if model.isTesting { stopTest() } else { startTest() }
    }

    private func startTest() {
        Task {
            guard await permissions.requestMicrophone() else {
                model.testMessage = DictationError.microphonePermissionDenied.errorDescription ?? ""
                return
            }
            do {
                try recorder.start(preferredDeviceUID: settings.preferredInputDeviceUID)
                model.isTesting = true
                model.peak = 0
                model.testMessage = ""
            } catch {
                model.testMessage = (error as? DictationError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func stopTest() {
        recorder.cancel()
        model.isTesting = false
        model.testMessage = model.peak > 0.02
            ? L("麦克风正常（最高 \(Int(model.peak * 100))%）。", "Microphone works (peak \(Int(model.peak * 100))%).")
            : L("没有声音。检查选的是不是对的麦克风。", "No signal. Check that the right input device is selected.")
    }
}

// MARK: - Text

struct TranscriptionSettingsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section(L("语言", "Language")) {
                Toggle(L("自动识别语言", "Detect the language automatically"), isOn: $settings.autoDetectLanguage)
                Text(settings.autoDetectLanguage
                     ? L("由模型自己判断你说的是什么语言。", "The model works out which language you are speaking.")
                     : L("对 gpt-transcribe 以外的模型，把语言列表里的第一个（\(settings.spokenLanguageList.first ?? "—")）作为语言提示发过去。列表在「OpenAI 接口」里改。",
                         "For models other than gpt-transcribe, the first entry of your language list (\(settings.spokenLanguageList.first ?? "—")) is sent as the language hint. Edit the list under OpenAI API."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("整理", "Clean-up")) {
                Toggle(L("去掉口头语和重复", "Remove filler words and repetitions"), isOn: $settings.cleanUpTranscription)
                Text(L("关（默认）：说什么就是什么。开：转写后的文字会再发给 OpenAI 的一个聊天模型整理一遍，多等大约一秒，也多一次计费。",
                       "Off (default): you get what you said. On: the transcribed text is sent once more to an OpenAI chat model to tidy it. That adds about a second and a second charge."))
                    .font(.caption).foregroundStyle(.secondary)
                if settings.cleanUpTranscription {
                    TextField(L("整理用的模型", "Clean-up model"), text: $settings.cleanupModel)
                        .textFieldStyle(.roundedBorder)
                }
            }
            Section(L("结尾空格", "Trailing space")) {
                Picker(L("插入文字后", "After inserting"), selection: $settings.spacingMode) {
                    ForEach(SpacingMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Privacy

struct PrivacySettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var settings: SettingsStore
    @ObservedObject var model: PrivacySettingsModel

    var body: some View {
        Form {
            Section(L("发出去的东西", "What leaves this Mac")) {
                Text(L("""
                录音只发给 api.openai.com（HTTPS），用的是你自己的 API key。除此之外不连任何服务器：没有统计、没有账号、不检查更新。\
                打开「识别提示」时，提示文字会跟录音一起发；打开「去掉口头语」时，转好的文字会再发一次。\
                OpenAI 怎么保存和使用 API 数据，以它官网的说明为准。
                """, """
                Recordings go only to api.openai.com over HTTPS, with your own API key. The app contacts no other server: no analytics, no account, no update checks. \
                With Hints on, the hint text is sent along with the recording; with clean-up on, the transcribed text is sent once more. \
                How OpenAI stores and uses API data is described on its own website.
                """))
                .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("历史记录", "History")) {
                Toggle(L("把转写记录保存到硬盘", "Save transcriptions to disk"), isOn: $settings.saveHistory)
                Text(settings.saveHistory
                     ? L("保存在 ~/Library/Application Support/\(AppInfo.folderName)/history.json，最多 200 条。",
                         "Stored in ~/Library/Application Support/\(AppInfo.folderName)/history.json, up to 200 entries.")
                     : L("关（默认）：只在内存里留最近 10 条，方便从菜单里再复制，退出就没了。",
                         "Off (default): the last 10 are kept in memory so you can copy them again from the menu, and are gone when you quit."))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(L("清空记录", "Clear History")) { appState.history.clear(); model.cleared = true }
                    if model.cleared { Text(L("已清空。", "Cleared.")).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Text(L("\(appState.history.entries.count) 条", "\(appState.history.entries.count) entries"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section(L("录音文件", "Recordings")) {
                Toggle(L("转写完就删除临时录音", "Delete the temporary recording after transcription"), isOn: $settings.deleteTemporaryRecordings)
                Text(L("录音只在转写期间放在系统临时文件夹里。出错时、App 启动和退出时也会清理。",
                       "A recording sits in the system temporary folder only while it is being transcribed. It is also removed on failure, at launch and at quit."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Advanced

struct AdvancedSettingsView: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section(L("网络", "Network")) {
                LabeledContent(L("等待 OpenAI 的最长时间", "Request timeout")) {
                    HStack {
                        Slider(value: $settings.requestTimeout, in: 10...120, step: 5)
                        Text(L("\(Int(settings.requestTimeout)) 秒", "\(Int(settings.requestTimeout)) s")).monospacedDigit().frame(width: 50)
                    }
                }
            }
            Section(L("排查问题", "Diagnostics")) {
                Toggle(L("详细日志（同时在日志文件夹里保留最近 10 段录音）", "Debug logging (also keeps the last 10 recordings in the logs folder)"), isOn: $settings.debugLogging)
                Toggle(L("出错时弹系统通知", "Show errors as notifications"), isOn: $settings.showAPIErrors)
                Button(L("打开日志文件夹", "Open Logs Folder")) { NSWorkspace.shared.open(Logger.shared.logDirectory) }
                Text(L("日志里没有 API key，也没有转写出来的文字。只有打开「详细日志」时才会留录音，用完记得关掉。",
                       "Logs contain neither the API key nor the transcribed text. Recordings are kept only while Debug logging is on, so turn it off when you are done."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("关于", "About")) {
                Text(L("\(AppInfo.name) \(AppInfo.version)。按住快捷键说话，松开后文字出现在光标处。使用 OpenAI 的语音转文字 API，需要你自己的 API key。开源（MIT），GitHub 搜 \(AppInfo.repository)。和 OpenAI 公司没有关系。",
                       "\(AppInfo.name) \(AppInfo.version). Hold a shortcut, speak, and the text appears at the cursor. Uses the OpenAI speech-to-text API with your own API key. Open source (MIT): \(AppInfo.repository) on GitHub. Not affiliated with OpenAI."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
