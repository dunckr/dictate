import Foundation

/// Keystrokes that turn what is already typed into the target text.
public struct TextEdit: Equatable {
    /// Characters to delete from the end.
    public var backspaces: Int
    public var insert: String

    public init(backspaces: Int, insert: String) {
        self.backspaces = backspaces
        self.insert = insert
    }

    public var isEmpty: Bool { backspaces == 0 && insert.isEmpty }

    public static func from(_ typed: String, to target: String) -> TextEdit {
        let a = Array(typed), b = Array(target)
        var common = 0
        while common < min(a.count, b.count), a[common] == b[common] { common += 1 }
        return TextEdit(backspaces: a.count - common, insert: String(b[common...]))
    }
}

/// The text to show while talking.
///
/// Each pass types what the model hears now, but only where it heard a
/// different word: punctuation and capitals that flip between passes ("Okay,"
/// then "Okay") are left as typed, the full stop the model adds wherever the
/// audio currently ends is dropped, and a shorter pass never deletes words.
/// There is no trailing space, so a word still being spoken ("pl", "plan")
/// only grows. Punctuation is settled once, at the end, in the last words.
public struct LiveText {
    /// Words at the end that take the final pass's punctuation.
    public var liveWords: Int
    /// The words on screen.
    public private(set) var shown: [String] = []

    public init(liveWords: Int = 4) { self.liveWords = liveWords }

    /// The words that may still change, for the shimmer.
    public var tail: String { shown.suffix(liveWords).joined(separator: " ") }

    public var text: String { shown.joined(separator: " ") }

    /// Text for a pass while recording.
    public mutating func update(_ hypothesis: String) -> String {
        var words = Self.words(hypothesis)
        if let last = words.popLast() {
            let trimmed = String(last.reversed().drop { ".,?!;:-".contains($0) }.reversed())
            if !trimmed.isEmpty { words.append(trimmed) }
        }
        shown = merge(words)
        return text
    }

    /// Text for the final pass: the same words where nothing changed, with
    /// the final pass's punctuation in the last `liveWords` words.
    public mutating func finish(_ hypothesis: String) -> String {
        let words = Self.words(hypothesis)
        var same = 0
        while same < min(words.count, shown.count), normalizedWord(words[same]) == normalizedWord(shown[same]) {
            same += 1
        }
        // Unlike a pass while talking, the final pass also drops words that
        // only an earlier pass heard.
        var merged = Array(shown.prefix(same)) + words[same...]
        for i in max(0, merged.count - liveWords) ..< merged.count { merged[i] = words[i] }
        shown = merged
        return text
    }

    private func merge(_ words: [String]) -> [String] {
        var same = 0
        while same < min(words.count, shown.count), normalizedWord(words[same]) == normalizedWord(shown[same]) {
            same += 1
        }
        // Nothing new or different: keep what is there.
        if same == words.count { return shown }
        var kept = Array(shown.prefix(same))
        // The last word on screen may gain punctuation now that the next word
        // has come ("works" to "works."): that only appends, so take it.
        if same > 0, same == shown.count, words[same - 1].hasPrefix(kept[same - 1]),
           words[same - 1].dropFirst(kept[same - 1].count).allSatisfy({ ".,?!;:".contains($0) }) {
            kept[same - 1] = words[same - 1]
        }
        return kept + words[same...]
    }

    static func words(_ hypothesis: String) -> [String] {
        Cleanup.apply(hypothesis).split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

/// Lowercased letters and digits only, so "Slack," and "slack" match.
public func normalizedWord(_ word: some StringProtocol) -> String {
    word.lowercased().filter { $0.isLetter || $0.isNumber }
}

public func normalizedWords(_ text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map(normalizedWord).filter { !$0.isEmpty }
}
