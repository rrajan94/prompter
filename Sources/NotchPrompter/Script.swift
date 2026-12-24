import Foundation

struct Script: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    /// Set once the user edits the title; until then the title follows the first line.
    var customTitle: String?
    var text = ""
    var updatedAt = Date()
    var lastSentAt: Date?

    var title: String {
        if let t = customTitle, !t.trimmingCharacters(in: .whitespaces).isEmpty { return t }
        for line in text.split(whereSeparator: \.isNewline).prefix(50) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { return String(t.prefix(80)) }
        }
        return "Untitled"
    }

    static let sample = """
    --- WELCOME TO NOTCHPROMPTER ---

    This is a sample script. Scroll it with two fingers while your cursor is over this panel.

    Text in square brackets is a cue for you, not something to say out loud. [WAIT. SMILE]

    Move the cursor away and the panel closes. Pin it to keep it open while you present.

    --- PART 1: THE CONTROLS ---

    Control Option Down moves to the next paragraph. Control Option Up goes back.

    [ASK] Who here has used a teleprompter before? [WAIT. READ THE CHAT]

    Drag the bottom corners to change the size of this panel.

    --- PART 2: YOUR SCRIPT ---

    Open the editor from the menu bar, paste your own script, and press Send to Notch.

    [SCREENSHOT THE CHAT]

    That is everything. Good luck with the session.
    """
}
