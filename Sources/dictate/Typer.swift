import CoreGraphics
import DictateCore
import Foundation

/// Types into the focused app with synthetic key events, so text can appear
/// while still talking without touching the clipboard.
enum Typer {
    static let backspaceKey: CGKeyCode = 51

    static func apply(_ edit: TextEdit) {
        for _ in 0 ..< edit.backspaces { press(backspaceKey) }
        type(edit.insert)
    }

    static func type(_ text: String) {
        // One character per event, with a short gap. Terminals (Herdr) drop
        // characters from multi-character events or from events sent too fast.
        for character in text {
            let units = Array(String(character).utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { continue }
                // Cmd may still be held in hold mode; the events must not carry it.
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.post(tap: .cghidEventTap)
            }
            usleep(gapMicroseconds)
        }
    }

    static let gapMicroseconds: useconds_t = 1500

    static func press(_ key: CGKeyCode) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        usleep(gapMicroseconds)
    }
}
