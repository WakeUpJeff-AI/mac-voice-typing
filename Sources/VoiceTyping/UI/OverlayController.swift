import AppKit
import SwiftUI
import Combine

enum OverlayState: Equatable {
    case hidden
    case recording
    case transcribing
    case success
    case error(String)
}

/// Small floating status pill near the bottom of the screen.
/// A non-activating NSPanel so keyboard focus stays in the user's app.
@MainActor
final class OverlayController {
    private let panel: NSPanel
    private let model: OverlayViewModel
    private var hideTask: Task<Void, Never>?

    init(recorder: AudioRecorder) {
        let model = OverlayViewModel()
        self.model = model
        let content = OverlayView(model: model, recorder: recorder)
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(x: 0, y: 0, width: 240, height: 64)

        panel = NSPanel(contentRect: hosting.frame,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hosting
    }

    func show(_ state: OverlayState) {
        hideTask?.cancel()
        model.state = state
        switch state {
        case .hidden:
            panel.orderOut(nil)
        case .recording, .transcribing:
            position()
            panel.orderFrontRegardless()
        case .success:
            position()
            panel.orderFrontRegardless()
            scheduleHide(after: 0.7)
        case .error:
            position()
            panel.orderFrontRegardless()
            scheduleHide(after: 3.0)
        }
    }

    func hide() { show(.hidden) }

    private func scheduleHide(after seconds: Double) {
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.panel.orderOut(nil)
            self?.model.state = .hidden
        }
    }

    /// Centre-bottom of the screen that currently has the mouse (usually the one being worked on).
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 80)
        panel.setFrameOrigin(origin)
    }
}

@MainActor
final class OverlayViewModel: ObservableObject {
    @Published var state: OverlayState = .hidden
}

struct OverlayView: View {
    @ObservedObject var model: OverlayViewModel
    @ObservedObject var recorder: AudioRecorder

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if case .recording = model.state {
                    LevelBars(level: recorder.level)
                        .frame(height: 12)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 240, height: 64)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.82))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .animation(.easeInOut(duration: 0.15), value: model.state)
    }

    private var title: String {
        switch model.state {
        case .hidden: return ""
        case .recording: return L("正在听…", "Listening…")
        case .transcribing: return L("正在转写…", "Transcribing…")
        case .success: return L("已输入", "Inserted")
        case .error(let message): return message
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case .recording:
            Image(systemName: "mic.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.red)
        case .transcribing:
            ProgressView()
                .controlSize(.small)
                .tint(.white)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.green)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.orange)
        }
    }
}

/// Simple live level indicator: a row of bars whose height follows the input level.
struct LevelBars: View {
    var level: Float
    private let barCount = 14

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<barCount, id: \.self) { i in
                let threshold = Float(i) / Float(barCount)
                let active = level > threshold
                RoundedRectangle(cornerRadius: 1)
                    .fill(active ? Color.green : Color.white.opacity(0.2))
                    .frame(width: 5, height: active ? CGFloat(4 + Double(i) * 0.6) : 4)
            }
        }
        .animation(.linear(duration: 0.05), value: level)
    }
}
