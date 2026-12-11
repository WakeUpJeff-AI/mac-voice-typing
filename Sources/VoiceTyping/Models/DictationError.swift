import Foundation

/// Every failure the app can surface, with a plain-language message.
enum DictationError: LocalizedError, Equatable {
    case noAPIKey
    case invalidAPIKey
    case billingUnavailable(String)
    case rateLimited(String)
    case networkUnavailable
    case timeout
    case serverError(status: Int, message: String)
    case microphonePermissionDenied
    case accessibilityPermissionDenied
    case noMicrophone
    case emptyRecording
    case emptyTranscription
    case temporaryFile(String)
    case audioEngine(String)
    case invalidResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .noAPIKey:
            return L("还没有填 OpenAI API key。打开「设置 → OpenAI 接口」填入你的 key。",
                     "No OpenAI API key yet. Open Settings → OpenAI API and add your key.")
        case .invalidAPIKey:
            return L("OpenAI 不接受这个 API key。打开「设置 → OpenAI 接口」检查一下。",
                     "OpenAI rejected the API key. Open Settings → OpenAI API and check it.")
        case .billingUnavailable(let detail):
            return L("OpenAI 提示账单有问题（\(detail)）。API 是单独计费的，和 ChatGPT 会员无关，请到 platform.openai.com 的 Billing 页面充值或绑卡。",
                     "OpenAI reports a billing problem (\(detail)). API usage is billed separately from ChatGPT subscriptions. Add credit or a payment method at platform.openai.com → Billing.")
        case .rateLimited(let detail):
            return L("请求太频繁，被 OpenAI 限流了。等一会儿再试。\(detail)",
                     "OpenAI rate limit reached. Wait a moment and try again. \(detail)")
        case .networkUnavailable:
            return L("没有网络。检查网络连接后再试。",
                     "No network connection. Check your internet connection and try again.")
        case .timeout:
            return L("OpenAI 没有及时回应。检查网络，或在「设置 → 高级」里把超时时间调长。",
                     "OpenAI did not respond in time. Check your connection, or increase the request timeout in Settings → Advanced.")
        case .serverError(let status, let message):
            return L("OpenAI 接口出错（HTTP \(status)）：\(message)",
                     "OpenAI API error (HTTP \(status)): \(message)")
        case .microphonePermissionDenied:
            return L("没有麦克风权限。打开「系统设置 → 隐私与安全性 → 麦克风」，打开 \(AppInfo.name)。",
                     "Microphone access is off. Open System Settings → Privacy & Security → Microphone and turn on \(AppInfo.name).")
        case .accessibilityPermissionDenied:
            return L("没有辅助功能权限，没法识别快捷键和粘贴文字。打开「系统设置 → 隐私与安全性 → 辅助功能」，打开 \(AppInfo.name)。",
                     "Accessibility access is needed to detect the shortcut and paste text. Open System Settings → Privacy & Security → Accessibility and turn on \(AppInfo.name).")
        case .noMicrophone:
            return L("没有找到麦克风。接上麦克风，或在「设置 → 麦克风」里选一个。",
                     "No microphone was found. Connect one, or pick one in Settings → Microphone.")
        case .emptyRecording:
            return L("录音太短。说话时要一直按住快捷键。",
                     "The recording was too short. Hold the shortcut while you speak.")
        case .emptyTranscription:
            return L("没有识别出文字。说大声一点，或离麦克风近一点。",
                     "Nothing was transcribed. Try speaking a little louder or closer to the microphone.")
        case .temporaryFile(let detail):
            return L("写临时录音文件失败：\(detail)", "Could not write the temporary recording: \(detail)")
        case .audioEngine(let detail):
            return L("录音失败：\(detail)", "Audio recording failed: \(detail)")
        case .invalidResponse:
            return L("OpenAI 返回了看不懂的内容。", "OpenAI returned an unexpected response.")
        case .cancelled:
            return L("已取消。", "Cancelled.")
        }
    }

    /// Short text for the floating overlay.
    var shortDescription: String {
        switch self {
        case .noAPIKey: return L("还没填 API key", "No API key")
        case .invalidAPIKey: return L("API key 无效", "Invalid API key")
        case .billingUnavailable: return L("账单有问题", "Billing problem")
        case .rateLimited: return L("请求太频繁", "Rate limited")
        case .networkUnavailable: return L("没有网络", "No network")
        case .timeout: return L("超时了", "Timed out")
        case .serverError(let status, _): return L("接口出错 \(status)", "API error \(status)")
        case .microphonePermissionDenied: return L("没有麦克风权限", "Microphone denied")
        case .accessibilityPermissionDenied: return L("没有辅助功能权限", "Accessibility denied")
        case .noMicrophone: return L("没有麦克风", "No microphone")
        case .emptyRecording: return L("太短了", "Too short")
        case .emptyTranscription: return L("没听到内容", "Nothing heard")
        case .temporaryFile: return L("文件出错", "File error")
        case .audioEngine: return L("录音出错", "Audio error")
        case .invalidResponse: return L("返回内容异常", "Bad response")
        case .cancelled: return L("已取消", "Cancelled")
        }
    }
}
