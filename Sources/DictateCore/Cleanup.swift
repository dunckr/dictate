import Foundation

/// Rule-based cleanup that runs before (or instead of) the LLM pass.
/// It only removes things; it never adds or reorders words.
public enum Cleanup {
    static let fillers: Set<String> = [
        "um", "umm", "ummm", "uh", "uhh", "uhm", "er", "erm", "ah", "ahh", "hmm", "hmmm", "mm", "mmm",
    ]
    /// Words that are often correctly doubled ("I had had enough", "that that").
    static let allowedRepeats: Set<String> = ["had", "that"]

    public static func apply(_ text: String) -> String {
        var tokens = text.split(whereSeparator: \.isWhitespace).map { Token(String($0)) }
        tokens = dropFillers(tokens)
        tokens = dropYouKnow(tokens)
        tokens = dropRepeats(tokens)
        return tokens.map(\.text).joined(separator: " ")
    }

    struct Token {
        var text: String
        init(_ text: String) { self.text = text }

        /// Lowercased word without surrounding punctuation.
        var core: String {
            text.trimmingCharacters(in: .punctuationCharacters).lowercased()
        }

        var trailing: String {
            String(text.reversed().prefix { $0.isPunctuation }.reversed())
        }

        var endsSentence: Bool { trailing.contains(where: { ".?!".contains($0) }) }
        var hasTrailingPunctuation: Bool { !trailing.isEmpty }

        mutating func capitalize() {
            guard let i = text.firstIndex(where: \.isLetter) else { return }
            text.replaceSubrange(i ... i, with: text[i].uppercased())
        }

        mutating func setTrailing(_ punctuation: String) {
            text = String(text.dropLast(trailing.count)) + punctuation
        }
    }

    static func atSentenceStart(_ out: [Token]) -> Bool {
        out.last.map(\.endsSentence) ?? true
    }

    static func dropFillers(_ tokens: [Token]) -> [Token] {
        var out: [Token] = []
        var capitalizeNext = false
        for token in tokens {
            if fillers.contains(token.core) {
                if atSentenceStart(out) { capitalizeNext = true }
                // "so um." keeps the full stop on "so".
                if token.endsSentence, var last = out.popLast() {
                    last.setTrailing(token.trailing)
                    out.append(last)
                    capitalizeNext = true
                } else if token.trailing == ",", var last = out.popLast() {
                    // "we should, uh, fix" loses both commas, but "Well, um, I"
                    // keeps the comma after an opening word.
                    if last.trailing == ",", !atSentenceStart(out) { last.setTrailing("") }
                    out.append(last)
                }
                continue
            }
            var token = token
            if capitalizeNext { token.capitalize(); capitalizeNext = false }
            out.append(token)
        }
        return out
    }

    /// "You know, it works" becomes "It works". Only at the start of a sentence
    /// and only when followed by a comma, so "you know the answer" is kept.
    static func dropYouKnow(_ tokens: [Token]) -> [Token] {
        var out: [Token] = []
        var i = 0
        while i < tokens.count {
            if i + 1 < tokens.count, atSentenceStart(out),
               tokens[i].core == "you", !tokens[i].hasTrailingPunctuation,
               tokens[i + 1].core == "know", tokens[i + 1].trailing == ",",
               i + 2 < tokens.count {
                var next = tokens[i + 2]
                next.capitalize()
                out.append(next)
                i += 3
                continue
            }
            out.append(tokens[i])
            i += 1
        }
        return out
    }

    /// "the the cat" becomes "the cat". Keeps the second copy, which carries any
    /// punctuation and the speaker's final intent.
    static func dropRepeats(_ tokens: [Token]) -> [Token] {
        var out: [Token] = []
        for token in tokens {
            if let last = out.last, !last.hasTrailingPunctuation, !last.core.isEmpty,
               last.core == token.core, !allowedRepeats.contains(token.core) {
                var token = token
                if last.text.first?.isUppercase == true { token.capitalize() }
                out[out.count - 1] = token
                continue
            }
            out.append(token)
        }
        return out
    }
}
