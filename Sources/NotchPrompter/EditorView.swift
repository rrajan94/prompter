import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @ObservedObject var store: ScriptStore
    @ObservedObject var prompter: PrompterController
    let send: (Script, _ resume: Bool) -> Void
    let openSettings: () -> Void

    @State private var selection: String?
    @State private var confirmDelete: String?
    @State private var importing = false

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            detail
        }
        .onAppear {
            if store.script(selection) == nil {
                selection = store.script(prompter.scriptID)?.id ?? store.sorted.first?.id
            }
        }
        .alert("Delete this script?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let id = confirmDelete {
                    store.delete(id)
                    if selection == id { selection = store.sorted.first?.id }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(store.script(confirmDelete)?.title ?? "")” will be removed. This can't be undone.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
    }

    private var sidebar: some View {
        List(store.sorted, selection: $selection) { s in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(s.title).lineLimit(1)
                    if s.id == prompter.scriptID {
                        Image(systemName: "rectangle.topthird.inset.filled").font(.caption)
                            .foregroundStyle(.secondary).help("In the notch")
                    }
                }
                Text(s.updatedAt, format: .relative(presentation: .named))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, let s = store.script(id) {
                Button("Send to Notch") { send(s, false) }
                Button("Duplicate") { selection = store.duplicate(id)?.id }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = id }
            }
        } primaryAction: { ids in
            if let s = store.script(ids.first) { send(s, false) }
        }
        .dropDestination(for: URL.self) { urls, _ in importFiles(urls) }
        .onDeleteCommand { confirmDelete = selection }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 14) {
                Button { selection = store.add().id } label: { Label("New", systemImage: "plus") }
                    .help("New script")
                Button { if let id = selection { selection = store.duplicate(id)?.id } } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    .help("Duplicate").disabled(selection == nil)
                Button { confirmDelete = selection } label: { Label("Delete", systemImage: "trash") }
                    .help("Delete").disabled(selection == nil)
                Spacer()
                Button { importing = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .help("Import a .txt file, or drop one on this list")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(.bar)
        }
    }

    @ViewBuilder private var detail: some View {
        if let s = store.script(selection) {
            VStack(spacing: 0) {
                if let p = store.problem {
                    Label(p, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange).padding(8)
                }
                HStack(spacing: 12) {
                    TitleField(store: store, script: s).id(s.id)
                    Spacer(minLength: 0)
                    if (prompter.settings.positions[s.id] ?? 0) > 0 {
                        Button("Resume") { send(s, true) }
                            .help("Open in the notch where you last stopped reading")
                    }
                    Button { send(s, false) } label: { Label("Send to Notch", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Load from the top and pin open (⌘↩)")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                Divider()
                PlainTextEditor(scriptID: s.id, text: s.text) { store.setText($0, for: s.id) }
                Divider()
                HStack {
                    let words = s.text.split(whereSeparator: \.isWhitespace).count
                    Text("\(words) words")
                    Spacer()
                    Text("[cue]  is shown small in amber.  --- starts a section header.")
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
            .toolbar {
                Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
            }
        } else {
            ContentUnavailableView {
                Label("No script selected", systemImage: "text.alignleft")
            } description: {
                Text(store.problem ?? "Create a script and paste your text, or drop a .txt file on the list.")
            } actions: {
                Button("New Script") { selection = store.add().id }
            }
        }
    }

    @discardableResult
    private func importFiles(_ urls: [URL]) -> Bool {
        var added = false
        for url in urls where url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let s = store.importFile(url) { selection = s.id; added = true }
        }
        return added
    }
}

/// Shows the first line of the script until the user types a title of their own.
private struct TitleField: View {
    let store: ScriptStore
    let script: Script
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Title", text: Binding(
            get: { focused ? draft : script.title },
            set: { new in
                guard focused, new != draft else { return }
                draft = new
                store.setTitle(new, for: script.id)
            }))
            .textFieldStyle(.plain)
            .font(.title3.weight(.semibold))
            .focused($focused)
            .onChange(of: focused) { _, now in if now { draft = script.title } }
    }
}

/// NSTextView rather than TextEditor, so smart dashes and quotes can be turned off:
/// they would rewrite the `---` in section headers.
private struct PlainTextEditor: NSViewRepresentable {
    let scriptID: String
    let text: String
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = .systemFont(ofSize: 15)
        tv.textColor = .textColor
        tv.textContainerInset = NSSize(width: 12, height: 14)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        let c = context.coordinator
        c.onChange = onChange
        let switched = c.scriptID != scriptID
        guard switched || tv.string != text else { return }
        c.scriptID = scriptID
        tv.string = text
        if switched {
            tv.breakUndoCoalescing()
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            tv.scrollToBeginningOfDocument(nil)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var scriptID: String?
        var onChange: ((String) -> Void)?
        private var undo: [String: UndoManager] = [:]

        func textDidChange(_ n: Notification) {
            if let tv = n.object as? NSTextView { onChange?(tv.string) }
        }

        /// One undo history per script, so ⌘Z can never bring one script's text into another.
        func undoManager(for view: NSTextView) -> UndoManager? {
            let key = scriptID ?? ""
            if let u = undo[key] { return u }
            let u = UndoManager()
            undo[key] = u
            return u
        }
    }
}
