import AppKit

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The scrolling script. A real NSScrollView, so trackpad momentum is the system's own.
///
/// The text's first line sits on the reading line when `scrollY == 0`, so the scroll offset
/// is also the text's y coordinate at the reading line.
final class ReaderView: FlippedView {
    private let scrollView = NSScrollView()
    private let document = FlippedView()
    private let textView = NSTextView(usingTextLayoutManager: false)
    private let band = NSView()
    private let fade = CAGradientLayer()
    private let textHolder = FlippedView()

    private var raw = ""
    private var style = TextStyle()
    private var padding: CGFloat = 24
    private var guide = true
    /// Distance from the top of this view to the reading line.
    private var readingOffset: CGFloat = 40

    private(set) var rendered = RenderedScript(text: NSAttributedString(), blockStarts: [], sectionStarts: [], spokenWords: 0)
    /// Where each paragraph and section starts. Worked out on first use after a layout,
    /// which keeps live resizing of long scripts cheap.
    var blockTops: [CGFloat] {
        if let t = cachedBlockTops { return t }
        let t = rendered.blockStarts.map(top(ofChar:))
        cachedBlockTops = t
        return t
    }
    var sectionTops: [CGFloat] { rendered.sectionStarts.map(top(ofChar:)) }
    private var cachedBlockTops: [CGFloat]?
    private(set) var textHeight: CGFloat = 0

    private var movingByCode = false
    /// Called when the user, not the app, moved the text.
    var onUserScroll: (() -> Void)?
    var onScroll: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true

        band.wantsLayer = true
        band.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        band.layer?.cornerRadius = 5
        addSubview(band)

        textHolder.wantsLayer = true
        textHolder.layer?.mask = fade
        addSubview(textHolder)

        textView.isEditable = false
        textView.isSelectable = false
        textView.drawsBackground = false
        textView.isVerticallyResizable = false
        textView.isHorizontallyResizable = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        document.addSubview(textView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .allowed
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = document
        textHolder.addSubview(scrollView)

        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(boundsMoved),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Content

    /// Loads text. With `keepPosition` the line being read stays on the reading line.
    func setText(_ text: String, keepPosition: Bool) {
        guard text != raw || !keepPosition else { return }
        let mark = keepPosition ? anchor() : (char: 0, fraction: 0)
        raw = text
        render()
        relayout(restoring: mark)
    }

    func configure(style s: TextStyle, padding p: CGFloat, guide g: Bool, readingOffset r: CGFloat) {
        guard s != style || p != padding || g != guide || r != readingOffset else { return }
        let mark = anchor()
        let restyle = s != style
        style = s; padding = p; guide = g; readingOffset = r
        if restyle { render() }
        relayout(restoring: mark)
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        let mark = anchor()
        super.setFrameSize(newSize)
        relayout(restoring: mark)
    }

    private func render() {
        rendered = ScriptRenderer.render(raw, style: style)
        textView.textStorage?.setAttributedString(rendered.text)
    }

    private func relayout(restoring mark: (char: Int, fraction: CGFloat)) {
        guard let lm = textView.layoutManager, let tc = textView.textContainer, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // Resizing the views below also moves the clip view; that is not the user scrolling.
        movingByCode = true
        textHolder.frame = bounds
        scrollView.frame = textHolder.bounds

        let width = max(80, bounds.width - 2 * padding)
        if tc.size.width != width { tc.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
        lm.ensureLayout(for: tc)
        textHeight = ceil(lm.usedRect(for: tc).height)

        let lineHeight = style.bodyLineHeight
        let below = max(0, bounds.height - readingOffset - lineHeight)
        textView.frame = NSRect(x: padding, y: readingOffset, width: width, height: max(textHeight, lineHeight))
        document.frame = NSRect(x: 0, y: 0, width: bounds.width,
                                height: max(bounds.height, readingOffset + textHeight + below))
        movingByCode = false

        cachedBlockTops = nil

        band.isHidden = !guide
        band.frame = NSRect(x: max(6, padding - 10), y: readingOffset - 3,
                            width: bounds.width - 2 * max(6, padding - 10), height: lineHeight + 6)
        updateFade()
        scroll(toChar: mark.char, fraction: mark.fraction)
    }

    private func updateFade() {
        let h = max(1, bounds.height)
        func a(_ v: CGFloat) -> CGColor { NSColor.black.withAlphaComponent(v).cgColor }
        func at(_ y: CGFloat) -> NSNumber { NSNumber(value: Double((y / h).clamped(to: 0...1))) }
        let above: CGFloat = guide ? 0.4 : 1
        fade.frame = bounds
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        fade.colors = [a(0), a(above), a(above), a(1), a(1), a(0)]
        let edge = min(6, readingOffset / 2)
        fade.locations = [0, at(edge), at(max(edge, readingOffset - 4)), at(readingOffset), at(h - 12), 1]
    }

    // MARK: Position

    var maxScroll: CGFloat { max(0, document.frame.height - bounds.height) }

    var scrollY: CGFloat { scrollView.contentView.bounds.origin.y }

    func setScrollY(_ y: CGFloat) {
        movingByCode = true
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y.clamped(to: 0...maxScroll)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        movingByCode = false
    }

    var progress: CGFloat { maxScroll > 0 ? (scrollY / maxScroll).clamped(to: 0...1) : 0 }

    /// Average height one spoken word takes up; converts words per minute to points per second.
    var pointsPerWord: CGFloat { textHeight / CGFloat(max(1, rendered.spokenWords)) }

    /// Character at the reading line, and how far into its line the reading line is.
    func anchor() -> (char: Int, fraction: CGFloat) {
        guard let lm = textView.layoutManager, let tc = textView.textContainer, lm.numberOfGlyphs > 0 else { return (0, 0) }
        let y = scrollY.clamped(to: 0...max(0, textHeight - 1))
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: y), in: tc)
        var range = NSRange()
        let rect = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
        let f = rect.height > 0 ? ((y - rect.minY) / rect.height).clamped(to: 0...1) : 0
        return (lm.characterIndexForGlyph(at: range.location), f)
    }

    func scroll(toChar char: Int, fraction: CGFloat = 0) {
        guard let lm = textView.layoutManager, lm.numberOfGlyphs > 0 else { return setScrollY(0) }
        let c = char.clamped(to: 0...max(0, rendered.text.length - 1))
        let rect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: c), effectiveRange: nil)
        setScrollY(rect.minY + rect.height * fraction)
    }

    private func top(ofChar c: Int) -> CGFloat {
        guard let lm = textView.layoutManager, c < rendered.text.length else { return 0 }
        return lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: c), effectiveRange: nil).minY
    }

    @objc private func boundsMoved() {
        if !movingByCode { onUserScroll?() }
        onScroll?()
    }

    /// Scroll events that land on the controls still scroll the script.
    override func scrollWheel(with event: NSEvent) { scrollView.scrollWheel(with: event) }
}
