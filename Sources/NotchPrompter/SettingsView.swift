import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: Settings
    var failedHotKeys: [HotKey] = []

    var body: some View {
        Form {
            Section("Size") {
                slider("Width", $settings.width, Settings.widthRange, step: 10) { "\(Int($0)) pt" }
                slider("Height", $settings.height, Settings.heightRange, step: 10) { "\(Int($0)) pt" }
                Toggle("Floating panel (detach from the notch and drag it anywhere)", isOn: $settings.floating)
            }
            Section("Background") {
                slider("Opacity", $settings.opacity, 0.2...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
                Toggle("Blur what is behind the panel", isOn: $settings.blur)
            }
            Section("Text") {
                slider("Font size", $settings.fontSize, 14...40, step: 1) { "\(Int($0)) pt" }
                slider("Line spacing", $settings.lineSpacing, 1...2, step: 0.05) { String(format: "%.2f×", $0) }
                slider("Side padding", $settings.padding, 8...120, step: 4) { "\(Int($0)) pt" }
                ColorPicker("Text color", selection: Binding(
                    get: { Color(nsColor: NSColor(hex: settings.textColorHex)) },
                    set: { settings.textColorHex = NSColor($0).hexString }), supportsOpacity: false)
                Toggle("Focus guide (mark the reading line, dim text above it)", isOn: $settings.focusGuide)
            }
            Section("Behavior") {
                slider("Close after", $settings.collapseDelay, 0...5, step: 0.25) { String(format: "%.2f s", $0) }
                slider("Auto-scroll speed", $settings.wpm, Settings.wpmRange, step: 5) { "~\(Int($0)) wpm" }
                Toggle("Pause auto-scroll while the cursor is over the panel", isOn: $settings.pauseOnHover)
            }
            Section("Hotkeys") {
                ForEach(HotKey.allCases, id: \.self) { k in
                    LabeledContent(k.label) {
                        Text(failedHotKeys.contains(k) ? "\(k.keys)  unavailable" : k.keys)
                            .foregroundStyle(failedHotKeys.contains(k) ? .red : .secondary)
                    }
                }
            }
            Section { Button("Reset Size and Look to Defaults") { settings.resetLook() } }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
    }

    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double,
                        format: @escaping (Double) -> String) -> some View {
        LabeledContent(name) {
            HStack {
                // Rounding here instead of `step:` avoids a row of tick marks.
                Slider(value: Binding(get: { value.wrappedValue },
                                      set: { value.wrappedValue = (($0 / step).rounded() * step).clamped(to: range) }), in: range)
                    .accessibilityLabel(name)
                Text(format(value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)
            }
            .frame(width: 290)
        }
    }
}
