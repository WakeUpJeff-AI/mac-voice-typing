// Renders the real Settings view and the overlay off screen and writes
// assets/screenshot.png. This is how the picture in the README was made.
// It is not part of the app.
//
//   mkdir -p /tmp/vt-shots
//   find Sources/VoiceTyping -name '*.swift' ! -name AppDelegate.swift -print0 \
//     | xargs -0 swiftc -O -module-name VoiceTyping assets/RenderScreenshot.swift -o /tmp/vt-shots/render
//   /tmp/vt-shots/render /tmp/vt-shots -AppleLanguages "(zh-Hans)"
//   cp /tmp/vt-shots/readme.png assets/screenshot.png
//
// The picture shows the permission state of the Mac it was rendered on.
import AppKit
import SwiftUI

@main
@MainActor
enum RenderMain {
    static func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func png(of view: NSView) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    static func save(_ rep: NSBitmapImageRep?, _ path: String) {
        guard let rep, let data = rep.representation(using: .png, properties: [:]) else { print("FAILED \(path)"); return }
        try? data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)")
    }

    /// One picture for the README: the Settings window with the overlay below it.
    static func compose(_ out: String) {
        guard let win = NSImage(contentsOfFile: "\(out)/settings-general.png"),
              let pill = NSImage(contentsOfFile: "\(out)/overlay-recording.png"),
              let winRep = win.representations.first, let pillRep = pill.representations.first else { return }
        let ww = CGFloat(winRep.pixelsWide), wh = CGFloat(winRep.pixelsHigh)
        let pw = CGFloat(pillRep.pixelsWide), ph = CGFloat(pillRep.pixelsHigh)
        let pad: CGFloat = 110, gap: CGFloat = 70
        let W = ww + pad * 2, H = wh + ph + pad * 2 + gap
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSGradient(starting: NSColor(calibratedRed: 0.42, green: 0.52, blue: 0.98, alpha: 1),
                   ending: NSColor(calibratedRed: 0.50, green: 0.36, blue: 0.90, alpha: 1))?
            .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -60)
        let winRect = NSRect(x: pad, y: pad + ph + gap, width: ww, height: wh)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 50
        shadow.shadowOffset = NSSize(width: 0, height: -18)
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        let clip = NSBezierPath(roundedRect: winRect, xRadius: 24, yRadius: 24)
        NSColor.white.setFill(); clip.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        win.draw(in: winRect)
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        pill.draw(in: NSRect(x: (W - pw) / 2, y: pad, width: pw, height: ph))
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.restoreGraphicsState()
        save(rep, "\(out)/readme.png")
    }

    static func main() {
        let out = CommandLine.arguments[1]
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)

        let appState = AppState()
        let models = SettingsViewModels()

        for tab in [SettingsTab.general, .openAI, .privacy] {
            let selection = SettingsTabSelection()
            selection.tab = tab
            let view = SettingsView(appState: appState, selection: selection, models: models)
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = L("\(AppInfo.name) 设置", "\(AppInfo.name) Settings")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 640, height: 620))
            window.setFrameOrigin(NSPoint(x: -3000, y: -3000))
            window.orderBack(nil)
            window.displayIfNeeded()
            pump(1.5)
            if let frameView = window.contentView?.superview {
                save(png(of: frameView), "\(out)/settings-\(tab.rawValue).png")
            }
            window.orderOut(nil)
        }

        let overlayModel = OverlayViewModel()
        overlayModel.state = .recording
        let overlay = NSHostingView(rootView: OverlayView(model: overlayModel, recorder: appState.recorder))
        overlay.frame = NSRect(x: 0, y: 0, width: 240, height: 64)
        let panel = NSPanel(contentRect: overlay.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView = overlay
        panel.setFrameOrigin(NSPoint(x: -3000, y: -3000))
        panel.orderBack(nil)
        pump(0.8)
        save(png(of: overlay), "\(out)/overlay-recording.png")
        overlayModel.state = .success
        pump(0.5)
        save(png(of: overlay), "\(out)/overlay-success.png")
        compose(out)
        exit(0)
    }
}
