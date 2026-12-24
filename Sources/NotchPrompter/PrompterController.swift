import AppKit
import Combine

/// Owns the panel and all of its behaviour: hover, pin, resizing, scrolling and auto-scroll.
@MainActor
final class PrompterController: NSObject, ObservableObject {
    let settings: Settings
    let panel = PrompterPanel()
    let view = PrompterView()
    private var reader: ReaderView { view.reader }

    @Published private(set) var pinned: Bool
    @Published private(set) var playing = false
    @Published private(set) var isHidden = false
    @Published private(set) var expanded = false
    @Published private(set) var scriptID: String?

    private(set) var geometry: NotchGeometry?
    private var hoverTimer: Timer?
    private var hovering = false
    private var lastInside = Date.distantPast
    private var controlsShown = false
    private var flashUntil = Date.distantPast
    private var resizing = false
    private var subscriptions: Set<AnyCancellable> = []

    // Animation, all driven by one display link.
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var spring: (x: CGFloat, v: CGFloat) = (0, 0)
    private var jump: (from: CGFloat, to: CGFloat, elapsed: CFTimeInterval)?
    /// Exact auto-scroll position; the scroll view itself may round to pixels.
    private var autoY: CGFloat = 0
    private var lastUserScroll = Date.distantPast
    private var positionSave: DispatchWorkItem?

    /// Replaced by the self-test, which has no real pointer.
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }

    init(settings: Settings) {
        self.settings = settings
        pinned = settings.pinned
        super.init()
        panel.contentView = view
        panel.ignoresMouseEvents = true
        reader.onUserScroll = { [weak self] in self?.userScrolled() }
        reader.onScroll = { [weak self] in self?.scrolled() }
        view.pill.onAction = { [weak self] a in
            guard let self else { return }
            switch a {
            case .playPause: self.togglePlay()
            case .slower: self.changeSpeed(by: -10)
            case .faster: self.changeSpeed(by: 10)
            case .pin: self.togglePin()
            }
        }
        view.onResize = { [weak self] e, p in self?.resize(e, to: p) }
        view.onResizeEnd = { [weak self] in self?.resizing = false }
        view.onMove = { [weak self] d in self?.move(by: d) }

        // DispatchQueue.main, not RunLoop.main: it also runs while a slider is being dragged.
        settings.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply() }.store(in: &subscriptions)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func start() {
        apply()
        panel.orderFrontRegardless()
        link = view.displayLink(target: self, selector: #selector(tick(_:)))
        link?.add(to: .main, forMode: .common)
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollMouse() }
        }
        RunLoop.main.add(t, forMode: .common)
        hoverTimer = t
        if pinned || settings.floating { setExpanded(true) }
    }

    func perform(_ key: HotKey) {
        switch key {
        case .paragraphDown: jumpParagraph(1)
        case .paragraphUp: jumpParagraph(-1)
        case .sectionNext: jumpSection(1)
        case .sectionPrevious: jumpSection(-1)
        case .top: jumpToTop()
        case .playPause: togglePlay()
        case .faster: changeSpeed(by: 10)
        case .slower: changeSpeed(by: -10)
        case .pin: togglePin()
        case .hide: toggleHidden()
        }
    }

    var summary: String {
        "expanded=\(expanded) pinned=\(pinned) playing=\(playing) hidden=\(isHidden) y=\(Int(reader.scrollY)) wpm=\(Int(settings.wpm)) size=\(Int(panel.frame.width))x\(Int(panel.frame.height))"
    }

    // MARK: Layout

    @objc private func screensChanged() { apply() }

    /// Brings the panel in line with the current settings and display.
    func apply() {
        guard let g = NotchGeometry.current() else { return }
        geometry = g
        let floating = settings.floating
        view.isFloating = floating
        view.stripHeight = floating ? 20 : g.notchHeight
        view.collapsedSize = g.collapsedSize

        let w = min(CGFloat(settings.width), g.screen.width).rounded()
        let h = min(CGFloat(settings.height), g.screen.height).rounded()
        var frame = NSRect(x: g.centerX - w / 2, y: g.screen.maxY - h, width: w, height: h)
        if floating {
            let a = settings.floatingAnchor ?? CGPoint(x: g.centerX, y: g.screen.maxY - g.notchHeight - 40)
            frame.origin = CGPoint(x: a.x - w / 2, y: a.y - h)
            // Keep it reachable if the display it was on is gone.
            if !NSScreen.screens.contains(where: { $0.frame.intersects(frame.insetBy(dx: 40, dy: 10)) }) {
                settings.floatingAnchor = nil
                frame.origin = CGPoint(x: g.centerX - w / 2, y: g.screen.maxY - g.notchHeight - 40 - h)
            }
        }
        if panel.frame != frame { panel.setFrame(frame, display: true) }

        view.layoutAll()
        view.setBackground(opacity: settings.opacity, blur: settings.blur)
        let readerHeight = h - view.stripHeight
        let style = TextStyle(fontSize: settings.fontSize, lineSpacing: settings.lineSpacing, colorHex: settings.textColorHex)
        // The reading line sits a third of the way down the whole panel.
        let offset = settings.focusGuide ? max(10, min(h / 3 - view.stripHeight, readerHeight - style.bodyLineHeight - 4)) : 10
        reader.configure(style: style, padding: settings.padding, guide: settings.focusGuide, readingOffset: offset.rounded())
        if floating && !expanded { setExpanded(true) }
        refreshControls()
    }

    private func resize(_ edge: ResizeEdge, to p: CGPoint) {
        resizing = true
        let f = panel.frame
        // Width grows on both sides, so the panel stays centred on the notch.
        switch edge {
        case .left: settings.width = Double(2 * (f.midX - p.x)).rounded().clamped(to: Settings.widthRange)
        case .right: settings.width = Double(2 * (p.x - f.midX)).rounded().clamped(to: Settings.widthRange)
        case .bottom: break
        }
        settings.height = Double(f.maxY - p.y).rounded().clamped(to: Settings.heightRange)
        apply()
    }

    private func move(by d: CGVector) {
        guard settings.floating else { return }
        let f = panel.frame
        settings.floatingAnchor = CGPoint(x: f.midX + d.dx, y: f.maxY + d.dy)
        apply()
    }

    // MARK: Hover, pin, hide

    /// Polling needs no permission, unlike a global event monitor for some event types,
    /// and keeps working while the panel ignores the mouse.
    func pollMouse() {
        guard let g = geometry, !isHidden else { return }
        let m = mouseLocation()
        let now = Date()
        // The pointer stops exactly on the top edge of the screen, so reach past it.
        let c = g.collapsedSize
        let notch = NSRect(x: g.centerX - c.width / 2, y: g.screen.maxY - c.height, width: c.width, height: c.height + 4)
        var open = panel.frame
        open.size.height += 4
        let inside = expanded ? open.contains(m) : (!settings.floating && notch.contains(m))
        hovering = inside && expanded
        if inside {
            lastInside = now
            if !expanded { setExpanded(true) }
        } else if expanded, !heldOpen, now.timeIntervalSince(lastInside) >= settings.collapseDelay {
            setExpanded(false)
        }
        let show = expanded && (hovering || resizing || now < flashUntil)
        if show != controlsShown {
            controlsShown = show
            view.setControlsVisible(show)
        }
        wake()
    }

    /// While auto-scroll runs the panel stays open, otherwise the script would move unseen.
    private var heldOpen: Bool { pinned || playing || resizing || settings.floating }

    private func setExpanded(_ on: Bool) {
        guard on != expanded else { return }
        expanded = on
        // Collapsed, clicks go straight through to whatever is underneath.
        panel.ignoresMouseEvents = !on
        wake()
    }

    /// Opens the panel for a hotkey; it collapses again after the usual delay.
    private func reveal() {
        if isHidden { setHidden(false) }
        lastInside = Date()
        setExpanded(true)
    }

    private func flash() { flashUntil = Date().addingTimeInterval(1.2) }

    func togglePin() { setPinned(!pinned) }

    func setPinned(_ on: Bool) {
        pinned = on
        settings.pinned = on
        reveal()
        flash()
        refreshControls()
    }

    func toggleHidden() { setHidden(!isHidden) }

    func setHidden(_ on: Bool) {
        isHidden = on
        if on {
            setPlaying(false)
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            if heldOpen { setExpanded(true) }
        }
    }

    // MARK: Script

    /// Loads a script. `resume` returns to where it was last read; otherwise it starts at the top.
    func load(_ script: Script, resume: Bool) {
        savePosition()
        jump = nil
        setPlaying(false)
        scriptID = script.id
        settings.currentScriptID = script.id
        let saved = settings.positions[script.id] ?? 0
        reader.setText(script.text, keepPosition: false)
        if resume { reader.scroll(toChar: saved) } else { savePosition() }
        refreshControls()
    }

    func send(_ script: Script, resume: Bool = false) {
        load(script, resume: resume)
        setPinned(true)
    }

    /// Live update while the script on screen is being edited.
    func textChanged(_ script: Script) {
        guard script.id == scriptID else { return }
        reader.setText(script.text, keepPosition: true)
        refreshControls()
    }

    func scriptDeleted(_ id: String) {
        settings.positions[id] = nil
        guard id == scriptID else { return }
        setPlaying(false)
        scriptID = nil
        settings.currentScriptID = nil
        reader.setText("", keepPosition: false)
        refreshControls()
    }

    func savePosition() {
        positionSave?.cancel()
        positionSave = nil
        guard let id = scriptID else { return }
        settings.positions[id] = reader.anchor().char
    }

    // MARK: Scrolling

    private func userScrolled() {
        lastUserScroll = Date()
        jump = nil
    }

    private func scrolled() {
        view.pill.setProgress(reader.progress)
        positionSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.savePosition() }
        positionSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    var isJumping: Bool { jump != nil }

    func jumpParagraph(_ direction: Int) { jumpAlong(reader.blockTops, direction) }
    func jumpSection(_ direction: Int) { jumpAlong(reader.sectionTops, direction) }

    func jumpToTop() { reveal(); startJump(to: 0) }

    private func jumpAlong(_ tops: [CGFloat], _ direction: Int) {
        reveal()
        // Quick repeated presses build on where the current jump is heading.
        let y = jump?.to ?? reader.scrollY
        if direction > 0 {
            if let next = tops.first(where: { $0 > y + 2 }) { startJump(to: next) }
        } else {
            startJump(to: tops.last(where: { $0 < y - 2 }) ?? 0)
        }
    }

    private func startJump(to y: CGFloat) {
        jump = (reader.scrollY, y.clamped(to: 0...reader.maxScroll), 0)
        wake()
    }

    func togglePlay() {
        setPlaying(!playing)
        reveal()
        flash()
    }

    func setPlaying(_ on: Bool) {
        let v = on && scriptID != nil && reader.maxScroll > 0
        if v {
            // Playing from the end starts again from the top.
            if reader.scrollY >= reader.maxScroll - 1 { reader.setScrollY(0) }
            autoY = reader.scrollY
        }
        lastInside = Date()
        if v != playing { playing = v }
        refreshControls()
        wake()
    }

    func changeSpeed(by delta: Double) {
        settings.changeSpeed(by: delta)
        flash()
        refreshControls()
    }

    private func refreshControls() {
        view.pill.update(playing: playing, wpm: settings.wpm, pinned: pinned)
        view.pill.setProgress(reader.progress)
        view.setDot(scriptID == nil ? nil : playing ? .systemGreen : ScriptRenderer.cueColor)
    }

    // MARK: Animation

    private var autoScrolling: Bool {
        playing && expanded && !isHidden && !(settings.pauseOnHover && hovering)
    }

    private var springTarget: CGFloat { expanded ? 1 : 0 }

    private var needsTicks: Bool { spring.x != springTarget || jump != nil || autoScrolling }

    private func wake() {
        guard let link, link.isPaused, needsTicks else { return }
        lastTick = 0
        link.isPaused = false
    }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? l.duration : l.targetTimestamp - lastTick
        lastTick = l.targetTimestamp
        advance(by: dt.clamped(to: 0...0.05))
        if !needsTicks { l.isPaused = true }
    }

    func advance(by dt: CFTimeInterval) {
        if spring.x != springTarget {
            let steps = 4, h = CGFloat(dt) / 4
            for _ in 0..<steps {
                spring.v += (-320 * (spring.x - springTarget) - 30 * spring.v) * h
                spring.x += spring.v * h
            }
            if abs(spring.x - springTarget) < 0.002, abs(spring.v) < 0.05 { spring = (springTarget, 0) }
            view.expansion = spring.x.clamped(to: 0...1)
        }

        if var j = jump {
            j.elapsed += dt
            let t = CGFloat((j.elapsed / 0.28).clamped(to: 0...1))
            let eased = 1 - pow(1 - t, 3)
            reader.setScrollY(j.from + (j.to - j.from) * eased)
            autoY = reader.scrollY
            jump = t >= 1 ? nil : j
        } else if autoScrolling {
            // After the user moves the text, carry on from wherever they left it.
            if Date().timeIntervalSince(lastUserScroll) < 0.12 {
                autoY = reader.scrollY
            } else {
                if abs(reader.scrollY - autoY) > 1 { autoY = reader.scrollY }
                autoY += CGFloat(settings.wpm / 60 * dt) * reader.pointsPerWord
                reader.setScrollY(autoY)
                if autoY >= reader.maxScroll { setPlaying(false) }
            }
        }
    }
}
