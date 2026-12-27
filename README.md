<img src="docs/icon.png" width="128" alt="NotchPrompter app icon">

# NotchPrompter

A teleprompter for macOS that hangs from the MacBook notch. You scroll the script yourself with the trackpad or mouse wheel, and the app you are presenting from keeps keyboard focus.

![The prompter open under the notch, with the current line highlighted and the controls at the bottom](docs/prompter.png)

It is written in Swift with SwiftUI and AppKit and has no third-party dependencies. On a Mac without a notch, it sits at the top center of the screen.

> [!WARNING]
> Other people may be able to see the prompter when you share your whole desktop. Share the [Clean Screen window](#screen-sharing) or a single app window instead.

## Install

You need macOS 14 or later. You do not need the full Xcode app.

1. Install Apple's Command Line Tools if you don't have them:

   ```bash
   xcode-select --install
   ```

2. Get the code:

   ```bash
   git clone https://github.com/rrajan94/prompter.git
   cd prompter
   ```

3. Build and launch:

   ```bash
   make run
   ```

   If the build says `plugin for module 'SwiftUIMacros' not found`, your Command Line Tools have the macOS 27 SDK without a plugin that SwiftUI needs. `make` avoids this by using an older installed SDK. If you don't have one, install the Command Line Tools for Xcode 26 from [Apple's downloads page](https://developer.apple.com/download/all/).

The editor opens on first launch with a sample script. After that, look for the small rectangle icon in the menu bar. There is no Dock icon.

To start the app without the terminal, install it in Applications. Then open it by double-clicking it there, or from Spotlight:

```bash
make install
```

## Present with it

1. Click the menu bar icon and choose Open Editor.
2. Click the plus button and paste your script. It saves as you type.
3. Press Send to Notch (⌘↩), or double-click the script in the list. The prompter opens at the top of the script and stays pinned open.
4. Put the cursor over the panel and scroll with two fingers or the mouse wheel.
5. Press ⌃⌥H if you need to hide it quickly.

When the panel isn't pinned, hover over the notch to open it. It closes 1.5 seconds after the cursor leaves, or after whatever delay you choose in Settings.

Drag the bottom corners or the bottom edge to resize the panel. The controls for auto-scroll, speed and pinning appear while the cursor is over it.

### Script format

Scripts are plain text. Separate paragraphs with a blank line.

```text
--- PART 1: THE FRONT SIDE ---

Good morning, everyone. Let's start with a question.

[ASK] Which side would you look at first? [WAIT. ANSWER: B]
```

A line that starts with `---` is a section header and appears in bold blue. Text in square brackets is a cue for you and appears smaller, in amber, so you don't read it aloud by mistake.

### Auto-scroll

Press ⌃⌥P to start or pause it. You can still scroll by hand while it runs, and it continues from wherever you stop. The panel stays open while auto-scroll is playing.

The words-per-minute figure is an estimate based on the average length of your script. Cues and headers don't count as spoken words.

### Pick up where you left off

Send to Notch always starts at the top. To return to your last reading position, use Resume in the editor or pick the script under Recent Scripts in the menu.

### Other options

- To import a `.txt` file, drop it on the script list.
- To detach the panel from the notch, choose Floating Panel in the menu, then drag it by its top edge.
- Settings has sliders for size, opacity, font size, line spacing, padding and speed, plus text color, background blur and the reading-line highlight.

## Hotkeys

These work while another app is focused and need no Accessibility permission.

| Keys | Action |
| --- | --- |
| ⌃⌥↓ / ⌃⌥↑ | Next / previous paragraph |
| ⌃⌥] / ⌃⌥[ | Next / previous section |
| ⌃⌥0 | Jump to top |
| ⌃⌥P | Play / pause auto-scroll |
| ⌃⌥= / ⌃⌥- | Auto-scroll faster / slower |
| ⌃⌥L | Pin / unpin |
| ⌃⌥H | Hide / show the prompter |

Window managers such as Rectangle and Raycast can use the same keys, and VoiceOver uses ⌃⌥ as its own modifier. If a hotkey does something unexpected, change it in the other app. NotchPrompter's hotkeys can't be changed in Settings.

## Screen sharing

To show your whole screen without the prompter, share the Clean Screen window:

1. Click the menu bar icon and choose Clean Screen for Sharing. The first time, macOS asks for Screen Recording permission. Allow it, then quit and reopen NotchPrompter.
2. In Zoom, Meet or Teams, choose to share a **window**, not the entire screen, and pick "Clean Screen (share this window)".
3. Present as usual. The window sits behind your other windows and mirrors the display you opened the menu on, without any NotchPrompter window. Don't minimize it.

Choose the menu item again to stop. After you rebuild the app, macOS may ask for the permission again.

If you share the entire screen directly, the prompter may be visible. The panel asks macOS to leave it out (`sharingType = .none`), but developers [report](https://developer.apple.com/forums/thread/792152) that ScreenCaptureKit ignores this from macOS 15.4, and there is no public API that prevents it.

## Before your session

- [ ] Start a real Zoom meeting and join it from your phone. Share the way you plan to, then open and scroll the prompter while you watch the phone.
- [ ] If you will record the session, make a short test recording and check that too.
- [ ] Set the font size, panel size and opacity with Zoom behind the panel.
- [ ] Try each hotkey with Zoom focused.
- [ ] Send your script to the notch and check that it is pinned.

Repeat the screen sharing test after you update macOS or Zoom.

## Your data

Scripts are stored in `~/Library/Application Support/NotchPrompter/scripts.json`. Settings and reading positions are in macOS preferences under `local.notchprompter`. The app makes no network connections. Clean Screen shows your screen in a window and doesn't record or save it.

## Development

| Command | What it does |
| --- | --- |
| `make run` | Builds the app, quits any running copy and launches the new one |
| `make install` | Builds the app, puts it in Applications and launches it |
| `make build` | Builds `build/NotchPrompter.app` |
| `make test` | Builds the app and runs its self-test |
| `make stop` | Quits the app |
| `make icon` | Redraws the app icon from `Resources/make-icon.swift` |
| `make clean` | Deletes the build output |

The self-test takes about 10 seconds and briefly shows panels and windows on your screen. It uses temporary scripts and settings, so yours are not touched.

The code is in `Sources/NotchPrompter`:

| File | Contents |
| --- | --- |
| `PrompterController.swift` | Hover, pin, resize, scrolling and auto-scroll |
| `PrompterPanel.swift` | The panel window, notch detection and on-panel controls |
| `ReaderView.swift` | The scrolling text view |
| `ScriptRenderer.swift` | Parsing and styling of paragraphs, cues and headers |
| `EditorView.swift`, `ScriptStore.swift` | The editor window and the saved script library |
| `CleanScreen.swift` | The shareable mirror of the screen without the prompter |
| `HotKeys.swift` | Global hotkeys |
| `SettingsView.swift`, `Settings.swift` | The settings window and saved settings |
| `AppDelegate.swift` | App startup, windows and menus |
| `SelfTest.swift` | The checks behind `make test` |

## License

[MIT](LICENSE)
