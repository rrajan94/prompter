import Foundation

/// The script library, saved as one JSON file. Edits are written shortly after typing stops.
@MainActor
final class ScriptStore: ObservableObject {
    @Published private(set) var scripts: [Script] = []
    /// Shown in the editor when the library could not be read or written.
    @Published private(set) var problem: String?
    let isFirstLaunch: Bool
    let fileURL: URL
    var onTextChange: ((Script) -> Void)?
    var onDelete: ((String) -> Void)?
    private var pending: DispatchWorkItem?

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotchPrompter", isDirectory: true)
    }

    init(folder: URL = ScriptStore.defaultFolder) {
        fileURL = folder.appendingPathComponent("scripts.json")
        isFirstLaunch = !FileManager.default.fileExists(atPath: fileURL.path)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if isFirstLaunch {
            scripts = [Script(text: Script.sample)]
            save()
            return
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            scripts = try decoder.decode([Script].self, from: Data(contentsOf: fileURL))
        } catch {
            // Never overwrite a library that could not be read: set it aside first.
            let backup = folder.appendingPathComponent("scripts-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            problem = "The script library could not be read. It was kept as \(backup.lastPathComponent)."
        }
    }

    var sorted: [Script] { scripts.sorted { $0.updatedAt > $1.updatedAt } }

    var recent: [Script] {
        scripts.sorted { ($0.lastSentAt ?? $0.updatedAt) > ($1.lastSentAt ?? $1.updatedAt) }
    }

    func script(_ id: String?) -> Script? { scripts.first { $0.id == id } }

    @discardableResult
    func add(text: String = "", title: String? = nil) -> Script {
        let s = Script(customTitle: title, text: text)
        scripts.append(s)
        scheduleSave()
        return s
    }

    func duplicate(_ id: String) -> Script? {
        guard let s = script(id) else { return nil }
        return add(text: s.text, title: s.title + " copy")
    }

    func delete(_ id: String) {
        scripts.removeAll { $0.id == id }
        onDelete?(id)
        scheduleSave()
    }

    func setText(_ text: String, for id: String) {
        guard let i = scripts.firstIndex(where: { $0.id == id }), scripts[i].text != text else { return }
        scripts[i].text = text
        scripts[i].updatedAt = Date()
        onTextChange?(scripts[i])
        scheduleSave()
    }

    func setTitle(_ title: String, for id: String) {
        guard let i = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[i].customTitle = title.isEmpty ? nil : title
        scripts[i].updatedAt = Date()
        scheduleSave()
    }

    func markSent(_ id: String) {
        guard let i = scripts.firstIndex(where: { $0.id == id }) else { return }
        scripts[i].lastSentAt = Date()
        scheduleSave()
    }

    /// Adds a text file as a new script named after the file.
    @discardableResult
    func importFile(_ url: URL) -> Script? {
        var encoding = String.Encoding.utf8
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, usedEncoding: &encoding)) else {
            problem = "\(url.lastPathComponent) could not be read as plain text."
            return nil
        }
        return add(text: text, title: url.deletingPathExtension().lastPathComponent)
    }

    private func scheduleSave() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.save() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    /// Writes now. Also called on quit.
    func save() {
        pending?.cancel()
        pending = nil
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(scripts).write(to: fileURL, options: .atomic)
            if problem?.hasPrefix("Saving failed") == true { problem = nil }
        } catch {
            problem = "Saving failed: \(error.localizedDescription)"
        }
    }
}
