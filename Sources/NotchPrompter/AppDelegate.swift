import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings()
    private let store = ScriptStore()
    private let cleanScreen = CleanScreen()
    private lazy var prompter = PrompterController(settings: settings)
    private var hotKeys: HotKeyCenter?
    private var statusItem: NSStatusItem?
    private var editorWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var terminateSignal: DispatchSourceSignal?
    private var trace: Trace?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        installStatusItem()

        store.onTextChange = { [weak self] in self?.prompter.textChanged($0) }
        store.onDelete = { [weak self] in self?.prompter.scriptDeleted($0) }
        prompter.start()
        if let s = store.script(settings.currentScriptID) ?? store.recent.first {
            prompter.load(s, resume: true)
        }
        hotKeys = HotKeyCenter { [weak self] in self?.prompter.perform($0) }

        // `make run` stops the old copy with SIGTERM; quit normally so everything is saved.
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminateSignal = source

        if ProcessInfo.processInfo.environment["NOTCHPROMPTER_TRACE"] == "1" { trace = Trace(prompter) }
        if store.isFirstLaunch { openEditor() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        prompter.savePosition()
        store.save()
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the editor.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openEditor()
        return false
    }

    private func send(_ script: Script, resume: Bool) {
        store.markSent(script.id)
        prompter.send(script, resume: resume)
    }

    // MARK: Windows

    @objc private func openEditor() {
        if editorWindow == nil {
            editorWindow = makeWindow("NotchPrompter", size: NSSize(width: 900, height: 600), resizable: true, autosave: "Editor",
                                      EditorView(store: store, prompter: prompter,
                                                 send: { [weak self] in self?.send($0, resume: $1) },
                                                 openSettings: { [weak self] in self?.openSettings() }))
        }
        show(editorWindow)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            settingsWindow = makeWindow("NotchPrompter Settings", size: NSSize(width: 480, height: 640), resizable: false, autosave: "Settings",
                                        SettingsView(settings: settings, failedHotKeys: hotKeys?.failed ?? []))
        }
        show(settingsWindow)
    }

    private func show(_ w: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        w?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow<V: View>(_ title: String, size: NSSize, resizable: Bool, autosave: String, _ root: V) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: resizable ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = title
        w.contentViewController = NSHostingController(rootView: root)
        w.setContentSize(size)
        w.isReleasedWhenClosed = false
        w.center()
        w.setFrameAutosaveName(autosave)
        return w
    }

    // MARK: Menus

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "NotchPrompter")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = [.control, .option]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = self
            menu.addItem(i)
            return i
        }
        _ = add("Open Editor", #selector(openEditor))
        menu.addItem(.separator())
        _ = add(prompter.isHidden ? "Show Prompter" : "Hide Prompter", #selector(toggleHidden), "h")
        add("Pin Open", #selector(togglePin), "l").state = prompter.pinned ? .on : .off
        add(prompter.playing ? "Pause Auto-Scroll" : "Play Auto-Scroll", #selector(togglePlay), "p").isEnabled = prompter.scriptID != nil
        add("Floating Panel", #selector(toggleFloating)).state = settings.floating ? .on : .off
        add("Clean Screen for Sharing", #selector(toggleCleanScreen)).state = cleanScreen.isOn ? .on : .off

        let recent = store.recent.prefix(6)
        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Recent Scripts"))
            for s in recent {
                let i = add(String(s.title.prefix(50)), #selector(sendRecent(_:)))
                i.representedObject = s.id
                i.state = s.id == prompter.scriptID ? .on : .off
            }
        }
        menu.addItem(.separator())
        _ = add("Settings…", #selector(openSettings), ",", .command)
        _ = add("Quit NotchPrompter", #selector(quit), "q", .command)
    }

    @objc private func toggleHidden() { prompter.toggleHidden() }
    @objc private func togglePin() { prompter.togglePin() }
    @objc private func togglePlay() { prompter.togglePlay() }
    @objc private func toggleFloating() { settings.floating.toggle() }
    @objc private func toggleCleanScreen() { cleanScreen.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Resumes where reading stopped, so a stray click mid-session does not lose the place.
    @objc private func sendRecent(_ item: NSMenuItem) {
        if let s = store.script(item.representedObject as? String) { send(s, resume: true) }
    }

    /// Never visible for a menu bar app, but ⌘C, ⌘V, ⌘Z and friends need it to work.
    private func installMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), m = NSMenu(title: title)
            items.forEach(m.addItem)
            holder.submenu = m
            main.addItem(holder)
        }
        func item(_ t: String, _ s: Selector, _ k: String, _ m: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k)
            i.keyEquivalentModifierMask = m
            i.tag = tag
            return i
        }
        let settingsItem = item("Settings…", #selector(openSettings), ",")
        settingsItem.target = self
        submenu("NotchPrompter", [settingsItem, item("Quit NotchPrompter", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
            item("Find…", #selector(NSTextView.performFindPanelAction(_:)), "f", tag: Int(NSFindPanelAction.showFindPanel.rawValue)),
        ])
        submenu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"), item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        NSApp.mainMenu = main
    }
}

/// Development aid (NOTCHPROMPTER_TRACE=1): prints a line whenever the prompter's state changes.
@MainActor
final class Trace {
    private var last = ""
    private var timer: Timer?

    init(_ p: PrompterController) {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let line = "\(p.summary) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-") active=\(NSApp.isActive)"
                guard line != self.last else { return }
                self.last = line
                FileHandle.standardError.write(Data((String(format: "%.1f ", ProcessInfo.processInfo.systemUptime) + line + "\n").utf8))
            }
        }
    }
}
