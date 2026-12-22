import AppKit

@MainActor
enum Paster {
    /// Clipboard managers that follow nspasteboard.org skip items with these types.
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    /// Pastes into the focused app through the clipboard, then puts the old
    /// clipboard back.
    static func paste(_ text: String, restoreAfterMs: Int) {
        let pb = NSPasteboard.general
        let saved = (pb.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }

        pb.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: transient)
        item.setString("", forType: concealed)
        pb.writeObjects([item])
        let ours = pb.changeCount

        postCommandV()

        Task {
            try? await Task.sleep(for: .milliseconds(restoreAfterMs))
            // Something else was copied in the meantime: leave it.
            guard pb.changeCount == ours else { return }
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
        }
    }

    /// Puts text on the clipboard and leaves it there.
    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}
