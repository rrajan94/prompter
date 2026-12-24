import AppKit

/// Borderless overlay that can never become key or main, so it cannot take focus from Zoom.
final class PrompterPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 220),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        canHide = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        isMovable = false
        // Development only: lets screenshots of the panel be taken while testing.
        let capturable = ProcessInfo.processInfo.environment["NOTCHPROMPTER_ALLOW_CAPTURE"] == "1"
        sharingType = capturable ? .readOnly : .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise push the panel down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Where the prompter lives on the built-in display.
struct NotchGeometry: Equatable {
    var screen: CGRect
    var centerX: CGFloat
    var notchHeight: CGFloat
    var collapsedSize: CGSize
    var hasNotch: Bool

    @MainActor static func current() -> NotchGeometry? {
        let builtIn = NSScreen.screens.first { s in
            guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(n.uint32Value) != 0
        }
        guard let s = builtIn ?? NSScreen.screens.first else { return nil }
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            let h = s.safeAreaInsets.top
            return NotchGeometry(screen: s.frame, centerX: (l.maxX + r.minX) / 2, notchHeight: h,
                                 collapsedSize: CGSize(width: max(200, r.minX - l.maxX + 16), height: h), hasNotch: true)
        }
        let bar = max(24, s.frame.maxY - s.visibleFrame.maxY)
        return NotchGeometry(screen: s.frame, centerX: s.frame.midX, notchHeight: bar,
                             collapsedSize: CGSize(width: 200, height: bar), hasNotch: false)
    }
}

enum ResizeEdge { case left, right, bottom }

/// Everything drawn in the panel. The window always has the expanded size; collapsing only
/// shrinks `shell`, which clips the content, so the text never reflows while animating.
final class PrompterView: FlippedView {
    let shell = FlippedView()
    private let content = FlippedView()
    private let blurView = NSVisualEffectView()
    private let fill = FlippedView()
    private let fillGradient = CAGradientLayer()
    private let foreground = FlippedView()
    let reader = ReaderView()
    let pill = ControlPill()
    private let grips: [GripView]
    private let dragStrip = DragStrip()
    private let dot = NSView()

    var collapsedSize = CGSize(width: 200, height: 32)
    var stripHeight: CGFloat = 32
    var isFloating = false
    /// 0 collapsed, 1 expanded.
    var expansion: CGFloat = 0 { didSet { layoutShell() } }

    var onResize: ((ResizeEdge, CGPoint) -> Void)?
    var onResizeEnd: (() -> Void)?
    var onMove: ((CGVector) -> Void)? { didSet { dragStrip.onMove = onMove } }

    override init(frame: NSRect) {
        grips = [GripView(edge: .left), GripView(edge: .right), GripView(edge: .bottom)]
        super.init(frame: frame)
        wantsLayer = true
        shell.wantsLayer = true
        shell.layer?.masksToBounds = true
        addSubview(shell)
        shell.addSubview(content)
        content.wantsLayer = true

        blurView.material = .hudWindow
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.appearance = NSAppearance(named: .darkAqua)
        blurView.isHidden = true
        content.addSubview(blurView)

        fill.wantsLayer = true
        fill.layer?.addSublayer(fillGradient)
        content.addSubview(fill)

        foreground.wantsLayer = true
        content.addSubview(foreground)
        foreground.addSubview(reader)
        foreground.addSubview(dragStrip)
        for g in grips {
            g.onDrag = { [weak self] e, p in self?.onResize?(e, p) }
            g.onEnd = { [weak self] in self?.onResizeEnd?() }
            foreground.addSubview(g)
        }
        foreground.addSubview(pill)

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 2
        shell.addSubview(dot)
        setControlsVisible(false, animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setBackground(opacity: CGFloat, blur: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let solid = NSColor.black.cgColor
        let body = NSColor.black.withAlphaComponent(opacity).cgColor
        // Beside the notch the fill stays solid black, so the panel reads as the notch itself.
        fillGradient.colors = isFloating ? [body, body, body, body] : [solid, solid, body, body]
        let h = max(1, bounds.height)
        fillGradient.locations = [0, NSNumber(value: Double((stripHeight - 2) / h)),
                                  NSNumber(value: Double((stripHeight + 10) / h)), 1]
        blurView.isHidden = !blur
        CATransaction.commit()
    }

    func setDot(_ color: NSColor?) {
        dot.isHidden = color == nil
        dot.layer?.backgroundColor = color?.cgColor
    }

    func setControlsVisible(_ visible: Bool, animated: Bool = true) {
        let views: [NSView] = [pill] + grips + [dragStrip]
        pill.isEnabled = visible
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? 0.15 : 0
            for v in views { v.animator().alphaValue = visible ? 1 : 0 }
        }
    }

    override func layout() {
        super.layout()
        layoutAll()
    }

    func layoutAll() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = bounds
        blurView.frame = b
        fill.frame = b
        fillGradient.frame = b
        foreground.frame = b
        dragStrip.isHidden = !isFloating
        dragStrip.frame = NSRect(x: 0, y: 0, width: b.width, height: stripHeight)
        reader.frame = NSRect(x: 0, y: stripHeight, width: b.width, height: max(0, b.height - stripHeight))
        let c: CGFloat = 22
        for g in grips {
            switch g.edge {
            case .left: g.frame = NSRect(x: 0, y: b.height - c, width: c, height: c)
            case .right: g.frame = NSRect(x: b.width - c, y: b.height - c, width: c, height: c)
            case .bottom: g.frame = NSRect(x: c, y: b.height - 8, width: b.width - 2 * c, height: 8)
            }
        }
        let p = pill.fittingSize
        pill.frame = NSRect(x: ((b.width - p.width) / 2).rounded(), y: b.height - p.height - 10, width: p.width, height: p.height)
        CATransaction.commit()
        layoutShell()
    }

    private func layoutShell() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = expansion
        let w = collapsedSize.width + (bounds.width - collapsedSize.width) * t
        let h = collapsedSize.height + (bounds.height - collapsedSize.height) * t
        let r = NSRect(x: (bounds.width - w) / 2, y: 0, width: w, height: h)
        shell.frame = r
        shell.layer?.cornerRadius = 9 + 9 * t
        shell.layer?.cornerCurve = .continuous
        // Flipped view: maxY is the bottom edge.
        shell.layer?.maskedCorners = isFloating
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        content.frame = NSRect(x: -r.minX, y: 0, width: bounds.width, height: bounds.height)
        foreground.alphaValue = ((t - 0.35) / 0.65).clamped(to: 0...1)
        // The physical notch covers the middle, so the dot sits on the sliver beside it.
        dot.frame = NSRect(x: w - 7, y: collapsedSize.height / 2 - 2, width: 4, height: 4)
        dot.alphaValue = (1 - t * 4).clamped(to: 0...1)
        CATransaction.commit()
    }
}

/// Resize handle. Reports the pointer in screen coordinates, so it works while the window moves.
final class GripView: FlippedView {
    let edge: ResizeEdge
    var onDrag: ((ResizeEdge, CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var grabOffset = CGVector.zero

    init(edge: ResizeEdge) {
        self.edge = edge
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: edge == .bottom ? .resizeUpDown : .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        guard let f = window?.frame else { return }
        let m = NSEvent.mouseLocation
        let corner = CGPoint(x: edge == .left ? f.minX : f.maxX, y: f.minY)
        grabOffset = CGVector(dx: corner.x - m.x, dy: corner.y - m.y)
    }

    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        onDrag?(edge, CGPoint(x: m.x + grabOffset.dx, y: m.y + grabOffset.dy))
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.55).setStroke()
        let p = NSBezierPath()
        p.lineWidth = 2
        p.lineCapStyle = .round
        let b = bounds
        switch edge {
        case .bottom:
            p.move(to: NSPoint(x: b.midX - 18, y: b.maxY - 4))
            p.line(to: NSPoint(x: b.midX + 18, y: b.maxY - 4))
        case .left:
            p.move(to: NSPoint(x: 5, y: b.maxY - 14))
            p.curve(to: NSPoint(x: 14, y: b.maxY - 5), controlPoint1: NSPoint(x: 5, y: b.maxY - 8), controlPoint2: NSPoint(x: 8, y: b.maxY - 5))
        case .right:
            p.move(to: NSPoint(x: b.maxX - 5, y: b.maxY - 14))
            p.curve(to: NSPoint(x: b.maxX - 14, y: b.maxY - 5), controlPoint1: NSPoint(x: b.maxX - 5, y: b.maxY - 8), controlPoint2: NSPoint(x: b.maxX - 8, y: b.maxY - 5))
        }
        p.stroke()
    }
}

/// Top strip used to move the panel in floating mode.
final class DragStrip: FlippedView {
    var onMove: ((CGVector) -> Void)?
    private var last = CGPoint.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { last = NSEvent.mouseLocation }
    override func mouseDragged(with event: NSEvent) {
        let m = NSEvent.mouseLocation
        onMove?(CGVector(dx: m.x - last.x, dy: m.y - last.y))
        last = m
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 18, y: 8, width: 36, height: 4), xRadius: 2, yRadius: 2).fill()
    }
}

/// Play/pause, speed, pin and progress. Clicks work without activating the app.
final class ControlPill: FlippedView {
    enum Action { case playPause, slower, faster, pin }

    var onAction: ((Action) -> Void)?
    var isEnabled = false

    private final class PillButton: NSButton {
        var run: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        @objc func fire() { run?() }
    }

    private let play = PillButton(), slower = PillButton(), faster = PillButton(), pin = PillButton()
    private let speed = NSTextField(labelWithString: ""), progress = NSTextField(labelWithString: "")
    private let stack = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.96).cgColor
        layer?.cornerRadius = 14

        for (b, action, label) in [(play, Action.playPause, "Play or pause auto-scroll"), (slower, .slower, "Slower"),
                                   (faster, .faster, "Faster"), (pin, .pin, "Pin open")] {
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.refusesFirstResponder = true
            b.target = b
            b.action = #selector(PillButton.fire)
            b.toolTip = label
            b.setAccessibilityLabel(label)
            b.run = { [weak self] in
                guard let self, self.isEnabled else { return }
                self.onAction?(action)
            }
            b.widthAnchor.constraint(equalToConstant: 24).isActive = true
            b.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        for l in [speed, progress] {
            l.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            l.textColor = NSColor(white: 1, alpha: 0.85)
            l.alignment = .center
        }
        speed.widthAnchor.constraint(equalToConstant: 58).isActive = true
        progress.widthAnchor.constraint(equalToConstant: 36).isActive = true
        setImage(slower, "minus", on: false)
        setImage(faster, "plus", on: false)

        stack.orientation = .horizontal
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 8, bottom: 2, right: 8)
        [play, slower, speed, faster, pin, progress].forEach(stack.addArrangedSubview)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        update(playing: false, wpm: 120, pinned: false)
        setProgress(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setImage(_ b: NSButton, _ symbol: String, on: Bool) {
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: b.toolTip)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        b.contentTintColor = on ? ScriptRenderer.cueColor : .white
    }

    func update(playing: Bool, wpm: Double, pinned: Bool) {
        setImage(play, playing ? "pause.fill" : "play.fill", on: playing)
        setImage(pin, pinned ? "pin.fill" : "pin", on: pinned)
        speed.stringValue = "~\(Int(wpm)) wpm"
    }

    func setProgress(_ p: CGFloat) {
        let s = "\(Int((p * 100).rounded()))%"
        if progress.stringValue != s { progress.stringValue = s }
    }
}
