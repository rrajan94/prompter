import AppKit
import ScreenCaptureKit

/// A window that mirrors a whole display with every NotchPrompter window left out.
///
/// No public API stops another app from capturing the panel, but this app can choose what goes
/// into its own capture. Sharing this window shows the desktop without the prompter.
@MainActor
final class CleanScreen: NSObject, NSWindowDelegate, SCStreamDelegate, SCStreamOutput {
    static let title = "Clean Screen (share this window)"

    private(set) var window: NSWindow?
    private var stream: SCStream?
    var isOn: Bool { window != nil }

    func toggle() { isOn ? stop() : start() }

    private func start() {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return explain("Clean Screen needs Screen Recording permission",
                           "Turn on NotchPrompter in System Settings > Privacy & Security > Screen & System Audio Recording. Then quit NotchPrompter, open it again and choose Clean Screen.")
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        let w = open(on: screen)
        let scale = screen.backingScaleFactor
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                // Never fall back to an unfiltered capture: that would show the prompter.
                guard let display = content.displays.first(where: { $0.displayID == id.uint32Value }),
                      let me = content.applications.first(where: { $0.processID == getpid() }) else {
                    throw CocoaError(.featureUnsupported)
                }
                guard window === w else { return }
                let config = SCStreamConfiguration()
                config.width = Int(CGFloat(display.width) * scale)
                config.height = Int(CGFloat(display.height) * scale)
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.showsCursor = true
                // Excluding the app, not single windows, also covers windows opened later and this one.
                let s = SCStream(filter: SCContentFilter(display: display, excludingApplications: [me], exceptingWindows: []),
                                 configuration: config, delegate: self)
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
                stream = s
                try await s.startCapture()
                if stream !== s { try? await s.stopCapture() }
            } catch {
                guard window === w else { return }
                fail(error)
            }
        }
    }

    func stop() {
        let s = stream, w = window
        stream = nil
        window = nil
        w?.delegate = nil
        w?.close()
        if let s { Task { try? await s.stopCapture() } }
    }

    /// Opens the empty window behind everything else. Meeting apps can still capture it there.
    @discardableResult
    func open(on screen: NSScreen) -> NSWindow {
        let area = screen.visibleFrame, full = screen.frame.size
        let k = min(area.width / full.width, area.height / full.height)
        let size = NSSize(width: (full.width * k).rounded(.down), height: (full.height * k).rounded(.down))
        // It has a title so meeting apps list it, but no visible title bar, so viewers see only the screen.
        let w = NSWindow(contentRect: NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = Self.title
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.contentAspectRatio = full
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.backgroundColor = .black
        w.sharingType = .readOnly
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.contentsGravity = .resizeAspect
        w.delegate = self
        window = w
        w.orderBack(nil)
        return w
    }

    func display(_ frame: IOSurface) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window?.contentView?.layer?.contents = frame
        CATransaction.commit()
    }

    private func fail(_ error: Error) {
        stop()
        explain("Clean Screen stopped", "Your meeting is no longer seeing your screen. Choose Clean Screen from the menu to start it again.\n\n\(error.localizedDescription)")
    }

    private func explain(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    func windowWillClose(_ notification: Notification) { stop() }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // Idle frames carry no image; the last one stays up.
        guard type == .screen, let image = buffer.imageBuffer,
              let surface = CVPixelBufferGetIOSurface(image)?.takeUnretainedValue() else { return }
        // Delivered on the main queue, as asked for in addStreamOutput.
        MainActor.assumeIsolated {
            if stream === self.stream { display(unsafeBitCast(surface, to: IOSurface.self)) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            if stream === self.stream { fail(error) }
        }
    }
}
