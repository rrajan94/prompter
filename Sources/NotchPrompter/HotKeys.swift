import AppKit
import Carbon.HIToolbox

/// Every global hotkey. All use Control + Option.
enum HotKey: UInt32, CaseIterable {
    case paragraphDown = 1, paragraphUp, sectionNext, sectionPrevious, top
    case playPause, faster, slower, pin, hide

    var keyCode: Int {
        switch self {
        case .paragraphDown: kVK_DownArrow
        case .paragraphUp: kVK_UpArrow
        case .sectionNext: kVK_ANSI_RightBracket
        case .sectionPrevious: kVK_ANSI_LeftBracket
        case .top: kVK_ANSI_0
        case .playPause: kVK_ANSI_P
        case .faster: kVK_ANSI_Equal
        case .slower: kVK_ANSI_Minus
        case .pin: kVK_ANSI_L
        case .hide: kVK_ANSI_H
        }
    }

    var keys: String {
        switch self {
        case .paragraphDown: "⌃⌥↓"
        case .paragraphUp: "⌃⌥↑"
        case .sectionNext: "⌃⌥]"
        case .sectionPrevious: "⌃⌥["
        case .top: "⌃⌥0"
        case .playPause: "⌃⌥P"
        case .faster: "⌃⌥="
        case .slower: "⌃⌥-"
        case .pin: "⌃⌥L"
        case .hide: "⌃⌥H"
        }
    }

    var label: String {
        switch self {
        case .paragraphDown: "Next paragraph"
        case .paragraphUp: "Previous paragraph"
        case .sectionNext: "Next section"
        case .sectionPrevious: "Previous section"
        case .top: "Jump to top"
        case .playPause: "Play or pause auto-scroll"
        case .faster: "Auto-scroll faster"
        case .slower: "Auto-scroll slower"
        case .pin: "Pin or unpin"
        case .hide: "Hide or show the prompter"
        }
    }
}

/// Carbon hotkeys: they work in every app and need no Accessibility permission.
@MainActor
final class HotKeyCenter {
    private static let signature: OSType = 0x4E50_4D54 // "NPMT"
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private let action: (HotKey) -> Void
    /// Hotkeys macOS refused to register.
    private(set) var failed: [HotKey] = []

    init(action: @escaping (HotKey) -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let event, let context,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr else { return OSStatus(eventNotHandledErr) }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(context).takeUnretainedValue()
            let raw = id.id
            MainActor.assumeIsolated {
                if let key = HotKey(rawValue: raw) { center.action(key) }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)

        for key in HotKey.allCases {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key.keyCode), UInt32(controlKey | optionKey),
                                             EventHotKeyID(signature: Self.signature, id: key.rawValue),
                                             GetEventDispatcherTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) } else { failed.append(key) }
        }
    }

    func stop() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}
