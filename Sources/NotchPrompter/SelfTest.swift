import AppKit
import Carbon.HIToolbox
import SwiftUI

/// `make test`: drives the real panel in-process with its own settings and library.
/// The panel appears on screen for a few seconds while it runs.
@MainActor
enum SelfTest {
    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        let d = detail()
        print("\(ok ? "PASS" : "FAIL")  \(name)\(d.isEmpty ? "" : "  (\(d))")")
    }

    private static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private static func waitUntil(_ limit: Double, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(limit)
        while !done(), Date() < end { spin(0.02) }
    }

    /// The groups share nothing, so `make test` runs them side by side.
    static func run(_ group: String?) -> Int32 {
        setvbuf(stdout, nil, _IOFBF, 1 << 16)
        let suite = "local.notchprompter.selftest.\(getpid())"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchPrompterSelfTest-\(getpid())")
        defer {
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        if group == nil || group == "library" { parsing(); library(folder) }
        if group == nil || group == "share" { share() }
        let panelGroups: [(String, (Rig) -> Void)] = [("hover", hover), ("scroll", scroll), ("look", look), ("editor", editor)]
        for (name, test) in panelGroups where group == nil || group == name {
            UserDefaults().removePersistentDomain(forName: suite)
            guard let rig = Rig(UserDefaults(suiteName: suite)!) else { check("A display was found", false); continue }
            test(rig)
            check("The app never became active (\(name))", !NSApp.isActive)
            rig.p.panel.orderOut(nil)
        }
        print(failures == 0 ? "\(group ?? "all"): all checks passed." : "\(group ?? "all"): \(failures) check(s) FAILED.")
        fflush(stdout)
        return failures == 0 ? 0 : 1
    }

    /// A real panel with a pretend pointer and throwaway settings.
    @MainActor private final class Rig {
        let defaults: UserDefaults
        let settings: Settings
        let p: PrompterController
        let g: NotchGeometry
        let away = CGPoint(x: 5, y: 5)
        var mouse = CGPoint(x: 5, y: 5)
        var reader: ReaderView { p.view.reader }

        init?(_ d: UserDefaults) {
            defaults = d
            settings = Settings(defaults: d)
            p = PrompterController(settings: settings)
            guard let geometry = NotchGeometry.current() else { return nil }
            g = geometry
            p.mouseLocation = { [unowned self] in self.mouse }
            p.start()
        }

        func wheel(_ dy: Int32) {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
            p.view.hitTest(NSPoint(x: p.view.bounds.midX, y: p.view.bounds.midY))?.scrollWheel(with: NSEvent(cgEvent: e)!)
        }
    }

    private static func settle(_ p: PrompterController) {
        waitUntil(3) { !p.isJumping }
        spin(0.05)
    }

    static func longScript(words: Int) -> String {
        var out: [String] = [], n = 0, i = 0
        while n < words {
            if i % 10 == 0 { out.append("--- PART \(i / 10 + 1): SECTION ---") }
            let p = "Paragraph \(i) is a short piece of the talk that I read aloud, at my own pace, while the group listens and types in the chat. [WAIT. ANSWER: B]"
            out.append(p)
            n += p.split(separator: " ").count
            i += 1
        }
        return out.joined(separator: "\n\n")
    }

    private static func parsing() {
        let blocks = ScriptRenderer.parse("One\r\ntwo\r\n\r\n  \r\n--- PART 1: THE FRONT SIDE ---\nThree [ASK] four\n\n\nFive")
        check("Paragraphs, headers and CRLF are parsed", blocks == [
            .paragraph("One\ntwo"), .header("--- PART 1: THE FRONT SIDE ---"), .paragraph("Three [ASK] four"), .paragraph("Five")])
        let r = ScriptRenderer.render("--- H ---\n\nHello [WAIT. ANSWER: B] world", style: TextStyle())
        let s = r.text.string as NSString
        func attrs(_ t: String) -> (CGFloat, NSColor) {
            let a = r.text.attributes(at: s.range(of: t).location, effectiveRange: nil)
            return ((a[.font] as! NSFont).pointSize, a[.foregroundColor] as! NSColor)
        }
        let body = attrs("Hello"), cue = attrs("[WAIT"), header = attrs("--- H")
        check("Cues are smaller and amber", cue.0 < body.0 && cue.1 == ScriptRenderer.cueColor)
        check("Headers are smaller and another color", header.0 < body.0 && header.1 == ScriptRenderer.headerColor)
        check("Cues and headers are not counted as spoken", r.spokenWords == 2, "\(r.spokenWords)")
    }

    private static func library(_ folder: URL) {
        let store = ScriptStore(folder: folder)
        check("First launch creates a sample script", store.isFirstLaunch && store.scripts.count == 1)
        let text = "First line\n\n  indented — “quotes”\n\n\n--- END ---\n"
        let s = store.add()
        store.setText(text, for: s.id)
        check("Title follows the first line", store.script(s.id)?.title == "First line")
        store.setTitle("My talk", for: s.id)
        spin(0.7)
        let again = ScriptStore(folder: folder)
        check("Autosave keeps text and title exactly", again.script(s.id)?.text == text && again.script(s.id)?.title == "My talk")
        again.delete(s.id)
        again.save()
        check("Delete is saved", ScriptStore(folder: folder).script(s.id) == nil)
        try? Data("not json".utf8).write(to: again.fileURL)
        let broken = ScriptStore(folder: folder)
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.contains { $0.hasPrefix("scripts-unreadable") } ?? false
        check("An unreadable library is set aside, not overwritten", broken.problem != nil && kept)
    }

    private static func hover(_ r: Rig) {
        let p = r.p, g = r.g, settings = r.settings
        check("Panel is centered on the notch, flush with the top",
              abs(p.panel.frame.midX - g.centerX) <= 0.5 && p.panel.frame.maxY == g.screen.maxY, "\(p.panel.frame)")
        check("Panel level and Space behavior", p.panel.level.rawValue >= NSWindow.Level.statusBar.rawValue
              && p.panel.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]))
        check("Panel can never take focus", !p.panel.canBecomeKey && !p.panel.canBecomeMain && p.panel.styleMask.contains(.nonactivatingPanel))
        check("Panel is excluded from capture (sharingType none)", p.panel.sharingType == .none)

        // Hover
        spin(0.3)
        check("Starts collapsed, clicks pass through", !p.expanded && p.panel.ignoresMouseEvents)
        r.mouse = CGPoint(x: g.centerX, y: g.screen.maxY)
        waitUntil(0.3) { p.expanded }
        check("Hovering the notch expands it", p.expanded && !p.panel.ignoresMouseEvents)
        waitUntil(1.5) { p.view.expansion == 1 }
        check("Expand animation finishes", p.view.expansion == 1)
        r.mouse = r.away
        let left = Date()
        waitUntil(3) { !p.expanded }
        let delay = Date().timeIntervalSince(left)
        check("Leaving collapses it after 1.5 s", (1.4...1.8).contains(delay), String(format: "%.2f s", delay))
        p.setPinned(true)
        settings.collapseDelay = 0.2
        spin(0.7)
        check("Pinned stays open", p.expanded)

        // Hide, floating
        p.perform(.hide)
        check("Hide", !p.panel.isVisible)
        p.perform(.hide)
        check("Show", p.panel.isVisible)
        settings.floating = true
        settings.floatingAnchor = CGPoint(x: g.centerX - 200, y: g.screen.midY)
        p.apply()
        p.view.onMove?(CGVector(dx: 50, dy: -20))
        check("Floating panel moves", abs(p.panel.frame.midX - (g.centerX - 150)) <= 1 && abs(p.panel.frame.maxY - (g.screen.midY - 20)) <= 1)
        settings.floating = false
        p.apply()

        // Hotkeys, through the same Carbon event macOS sends
        var pressed: [HotKey] = []
        let center = HotKeyCenter { pressed.append($0) }
        check("macOS accepts every hotkey", center.failed.isEmpty, center.failed.map(\.keys).joined(separator: " "))
        for key in HotKey.allCases {
            var event: EventRef?
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
            var id = EventHotKeyID(signature: 0x4E50_4D54, id: key.rawValue)
            SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
            SendEventToEventTarget(event, GetEventDispatcherTarget())
        }
        check("Each hotkey event reaches its own action", pressed == HotKey.allCases)
        center.stop()

    }

    private static func scroll(_ r: Rig) {
        let p = r.p, settings = r.settings, reader = r.reader
        let t0 = Date()
        let script = Script(text: longScript(words: 10_000))
        p.load(script, resume: false)
        let loadTime = Date().timeIntervalSince(t0)
        check("A 10,000-word script loads quickly", loadTime < 1, String(format: "%.0f ms", loadTime * 1000))

        p.setPinned(true)
        spin(0.7)

        for _ in 0..<10 { r.wheel(-30) }
        spin(0.4)
        check("Wheel events scroll the script", reader.scrollY > 100, "y=\(Int(reader.scrollY))")

        // Paragraph and section jumps
        p.perform(.top); settle(p)
        check("Jump to top", reader.scrollY == 0)
        p.perform(.paragraphDown); settle(p)
        check("Next paragraph lands on the reading line", abs(reader.scrollY - reader.blockTops[1]) < 1)
        p.perform(.paragraphDown); p.perform(.paragraphDown); settle(p)
        check("Two quick presses move two paragraphs", abs(reader.scrollY - reader.blockTops[3]) < 1, "y=\(reader.scrollY), paragraphs at \(reader.blockTops.prefix(5))")
        p.perform(.paragraphUp); settle(p)
        check("Previous paragraph", abs(reader.scrollY - reader.blockTops[2]) < 1)
        p.perform(.sectionNext); settle(p)
        check("Next section", abs(reader.scrollY - reader.sectionTops[1]) < 1)
        p.perform(.sectionPrevious); settle(p)
        check("Previous section", abs(reader.scrollY - reader.sectionTops[0]) < 1)

        // Auto-scroll
        p.perform(.top); settle(p)
        p.setPlaying(true)
        var steps: [CGFloat] = [], last = reader.scrollY
        let start = Date()
        while Date().timeIntervalSince(start) < 2 {
            spin(0.016)
            steps.append(reader.scrollY - last)
            last = reader.scrollY
        }
        let expected = CGFloat(settings.wpm / 60 * Date().timeIntervalSince(start)) * reader.pointsPerWord
        check("Auto-scroll moves at the set speed", abs(reader.scrollY - expected) < expected * 0.15 + 1,
              String(format: "%.1f of %.1f pt in 2 s", reader.scrollY, expected))
        check("Auto-scroll is smooth", (steps.max() ?? 99) < 2 && (steps.min() ?? -1) >= 0, String(format: "largest step %.2f pt", steps.max() ?? 0))
        for _ in 0..<10 { r.wheel(-40) }
        spin(0.3)
        let moved = reader.scrollY
        spin(1)
        check("Auto-scroll continues from a manual scroll", p.playing && moved > 200 && reader.scrollY > moved && reader.scrollY < moved + 40,
              "\(Int(moved)) then \(Int(reader.scrollY))")
        p.setPlaying(false)
        let wpm = settings.wpm
        p.perform(.faster)
        check("Speed hotkey", settings.wpm == wpm + 10)

    }

    private static func look(_ r: Rig) {
        let p = r.p, g = r.g, settings = r.settings, reader = r.reader
        let script = Script(text: longScript(words: 10_000))
        p.load(script, resume: false)
        p.setPinned(true)
        spin(0.7)

        // Resizing and live settings
        p.perform(.paragraphDown); settle(p)
        let mark = reader.anchor().char
        let f = p.panel.frame
        p.view.onResize?(.right, CGPoint(x: f.midX + 400, y: f.maxY - 300))
        p.view.onResizeEnd?()
        check("Dragging a corner resizes both ways, still centered",
              p.panel.frame.width == 800 && p.panel.frame.height == 300 && abs(p.panel.frame.midX - g.centerX) <= 0.5, "\(p.panel.frame)")
        check("The line being read stays put when resizing", abs(reader.anchor().char - mark) < 100, "char \(mark) then \(reader.anchor().char)")
        settings.width = 640; settings.fontSize = 30; settings.opacity = 0.4
        spin(0.1)
        check("Settings apply live", p.panel.frame.width == 640)
        let reloaded = Settings(defaults: r.defaults)
        check("Settings persist", reloaded.width == 640 && reloaded.height == 300 && reloaded.fontSize == 30 && reloaded.opacity == 0.4 && reloaded.pinned)
        let r0 = Date()
        for i in 0..<20 { settings.width = Double(500 + i * 10); p.apply() }
        let per = Date().timeIntervalSince(r0) / 20
        check("Live resize keeps up with 10,000 words", per < 0.05, String(format: "%.1f ms per step", per * 1000))

        p.perform(.top); settle(p)
        p.perform(.sectionNext)
        settings.height = 340
        p.apply()
        settle(p)
        check("Resizing does not cancel a jump", reader.scrollY > 100, "y=\(Int(reader.scrollY))")

        // Resume
        p.perform(.sectionNext); settle(p)
        p.savePosition()
        let place = reader.scrollY
        p.load(Script(text: "Other"), resume: false)
        p.load(script, resume: true)
        check("Reopening resumes where reading stopped", abs(reader.scrollY - place) < 2)
        p.load(script, resume: false)
        check("Send to Notch starts at the top", reader.scrollY == 0)

    }

    private static func descendants<T: NSView>(_ v: NSView, _ type: T.Type) -> [T] {
        v.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + descendants($0, type) }
    }

    private static func editorWindow(_ store: ScriptStore, _ p: PrompterController) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 200, y: 150, width: 900, height: 600),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "NotchPrompter"
        w.contentViewController = NSHostingController(rootView: EditorView(store: store, prompter: p, send: { p.send($0, resume: $1) }, openSettings: {}))
        w.setContentSize(NSSize(width: 900, height: 600))
        w.orderFrontRegardless()
        return w
    }

    /// The real editor window: paste a script, press Send to Notch.
    private static func editor(_ r: Rig) {
        let p = r.p
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NotchPrompterSelfTestEditor-\(getpid())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ScriptStore(folder: folder)
        store.onTextChange = { p.textChanged($0) }
        let w = editorWindow(store, p)
        spin(0.8)
        guard let tv = descendants(w.contentView!, NSTextView.self).first(where: { $0.isEditable && !$0.isFieldEditor }) else {
            return check("The editor shows a text view", false)
        }
        check("Smart dashes and quotes are off", !tv.isAutomaticDashSubstitutionEnabled && !tv.isAutomaticQuoteSubstitutionEnabled)
        let text = longScript(words: 3_000)
        // A private pasteboard, so the real clipboard is untouched.
        let board = NSPasteboard.withUniqueName()
        board.setString(text, forType: .string)
        tv.selectAll(nil)
        let t0 = Date()
        let read = tv.readSelection(from: board, type: .string)
        let took = Date().timeIntervalSince(t0)
        board.releaseGlobally()
        spin(0.3)
        let id = store.scripts[0].id
        check("Pasting 3,000 words is instant", read && took < 0.3, String(format: "%.0f ms", took * 1000))
        check("Paste keeps every line break", store.script(id)?.text == text)

        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        check("Send to Notch responds to its shortcut", w.performKeyEquivalent(with: key))
        spin(0.8)
        check("Send to Notch opens it expanded, pinned and at the top",
              p.scriptID == id && p.expanded && p.pinned && r.reader.scrollY == 0 && p.view.expansion == 1)
        check("The whole script is in the notch", r.reader.rendered.blockStarts.count == ScriptRenderer.parse(text).count,
              "\(r.reader.rendered.blockStarts.count) blocks")
        w.orderOut(nil)
    }

    /// The live mirror needs Screen Recording permission, so this checks the window it draws into.
    private static func share() {
        guard let screen = NSScreen.main else { return check("A display was found", false) }
        let c = CleanScreen()
        let w = c.open(on: screen)
        check("Clean Screen has a title and can be captured", w.title == CleanScreen.title && w.sharingType == .readOnly && w.level == .normal)
        let a = w.frame.width / w.frame.height, b = screen.frame.width / screen.frame.height
        check("Clean Screen keeps the display's shape", abs(a - b) < 0.01, String(format: "%.3f and %.3f", a, b))

        let surface = IOSurface(properties: [.width: 64, .height: 64, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
        surface.lock(options: [], seed: nil)
        let pixels = surface.baseAddress.assumingMemoryBound(to: UInt32.self)
        for i in 0..<(surface.allocationSize / 4) { pixels[i] = 0xFFFF_0000 }
        surface.unlock(options: [], seed: nil)
        c.display(surface)
        spin(0.7)
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let capture = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage").map { unsafeBitCast($0, to: Capture.self) }
        let image = capture?(.null, 1 << 3, UInt32(w.windowNumber), 1 << 0)?.takeRetainedValue()
        let color = image.flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: $0.width / 2, y: $0.height / 2)?.usingColorSpace(.sRGB) }
        check("A frame shows up in a capture of the window, even behind other windows",
              (color?.redComponent ?? 0) > 0.8 && (color?.greenComponent ?? 1) < 0.3, "\(color.map { "\($0)" } ?? "no image")")
        w.close()
        check("Closing the window turns Clean Screen off", !c.isOn)
    }

    /// `--snapshot <folder>`: pictures of the panel over a bright test pattern.
    static func snapshot(to folder: String) -> Int32 {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let rig = Rig(UserDefaults(suiteName: "local.notchprompter.selftest.\(getpid())")!) else { return 1 }
        defer { UserDefaults().removePersistentDomain(forName: "local.notchprompter.selftest.\(getpid())") }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let p = rig.p, s = rig.settings
        p.panel.sharingType = .readOnly
        func shot(_ name: String, _ window: NSWindow? = nil) {
            spin(0.7)
            guard let image = capture(.null, 1 << 3, UInt32((window ?? p.panel).windowNumber), 1 << 0)?.takeRetainedValue(),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("no image for \(name)") }
            try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            print("\(name) \(image.width)x\(image.height)")
        }
        p.load(Script(text: Script.sample), resume: false)
        shot("collapsed")
        p.setPinned(true)
        rig.mouse = CGPoint(x: rig.g.centerX, y: rig.g.screen.maxY - 100)
        p.perform(.paragraphDown); p.perform(.paragraphDown); p.perform(.paragraphDown)
        shot("expanded")
        s.opacity = 0.2
        shot("opacity20")
        s.opacity = 0.75; s.blur = true; s.height = 300; s.width = 760; p.perform(.sectionNext)
        shot("blur-large")
        s.floating = true
        shot("floating")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("NotchPrompterSnapshot-\(getpid())")
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = ScriptStore(folder: temp)
        store.add(text: longScript(words: 400), title: "Workshop, long version")
        let w = editorWindow(store, p)
        shot("editor", w)
        w.contentViewController = NSHostingController(rootView: SettingsView(settings: s))
        shot("settings", w)
        return 0
    }
}
