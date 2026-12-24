import AppKit
import SwiftUI

/// User settings. Every change is written to UserDefaults at once and applied live.
@MainActor
final class Settings: ObservableObject {
    static let widthRange: ClosedRange<Double> = 300...1000
    static let heightRange: ClosedRange<Double> = 120...600
    static let wpmRange: ClosedRange<Double> = 40...300

    private let d: UserDefaults

    @Published var width: Double { didSet { d.set(width, forKey: "width") } }
    @Published var height: Double { didSet { d.set(height, forKey: "height") } }
    @Published var opacity: Double { didSet { d.set(opacity, forKey: "opacity") } }
    @Published var blur: Bool { didSet { d.set(blur, forKey: "blur") } }
    @Published var fontSize: Double { didSet { d.set(fontSize, forKey: "fontSize") } }
    /// Multiple of the font's natural line height.
    @Published var lineSpacing: Double { didSet { d.set(lineSpacing, forKey: "lineSpacing") } }
    @Published var textColorHex: String { didSet { d.set(textColorHex, forKey: "textColorHex") } }
    @Published var padding: Double { didSet { d.set(padding, forKey: "padding") } }
    @Published var focusGuide: Bool { didSet { d.set(focusGuide, forKey: "focusGuide") } }
    @Published var collapseDelay: Double { didSet { d.set(collapseDelay, forKey: "collapseDelay") } }
    @Published var wpm: Double { didSet { d.set(wpm, forKey: "wpm") } }
    @Published var pauseOnHover: Bool { didSet { d.set(pauseOnHover, forKey: "pauseOnHover") } }
    @Published var floating: Bool { didSet { d.set(floating, forKey: "floating") } }

    // State that should survive a relaunch, but is not shown in Settings.
    var pinned: Bool { didSet { d.set(pinned, forKey: "pinned") } }
    var currentScriptID: String? { didSet { d.set(currentScriptID, forKey: "currentScriptID") } }
    /// Script id -> character index at the reading line.
    var positions: [String: Int] { didSet { d.set(positions, forKey: "positions") } }
    /// Top-centre of the floating panel, in screen coordinates.
    var floatingAnchor: CGPoint? {
        didSet { d.set(floatingAnchor.map { [Double($0.x), Double($0.y)] }, forKey: "floatingAnchor") }
    }

    init(defaults: UserDefaults = .standard) {
        d = defaults
        d.register(defaults: [
            "width": 560.0, "height": 220.0, "opacity": 0.75, "blur": false,
            "fontSize": 22.0, "lineSpacing": 1.2, "textColorHex": "#FFFFFF", "padding": 24.0,
            "focusGuide": true, "collapseDelay": 1.5, "wpm": 120.0,
            "pauseOnHover": false, "floating": false, "pinned": false,
        ])
        width = d.double(forKey: "width").clamped(to: Self.widthRange)
        height = d.double(forKey: "height").clamped(to: Self.heightRange)
        opacity = d.double(forKey: "opacity")
        blur = d.bool(forKey: "blur")
        fontSize = d.double(forKey: "fontSize")
        lineSpacing = d.double(forKey: "lineSpacing")
        textColorHex = d.string(forKey: "textColorHex") ?? "#FFFFFF"
        padding = d.double(forKey: "padding")
        focusGuide = d.bool(forKey: "focusGuide")
        collapseDelay = d.double(forKey: "collapseDelay")
        wpm = d.double(forKey: "wpm")
        pauseOnHover = d.bool(forKey: "pauseOnHover")
        floating = d.bool(forKey: "floating")
        pinned = d.bool(forKey: "pinned")
        currentScriptID = d.string(forKey: "currentScriptID")
        positions = (d.dictionary(forKey: "positions") as? [String: Int]) ?? [:]
        if let a = d.array(forKey: "floatingAnchor") as? [Double], a.count == 2 {
            floatingAnchor = CGPoint(x: a[0], y: a[1])
        }
    }

    func resetLook() {
        width = 560; height = 220; opacity = 0.75; blur = false
        fontSize = 22; lineSpacing = 1.2; textColorHex = "#FFFFFF"; padding = 24; focusGuide = true
    }

    func changeSpeed(by delta: Double) {
        wpm = (wpm + delta).clamped(to: Self.wpmRange)
    }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}

extension NSColor {
    convenience init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0xFFFFFF
        self.init(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
                  blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#FFFFFF" }
        func b(_ x: CGFloat) -> Int { Int((x.clamped(to: 0...1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
    }
}
