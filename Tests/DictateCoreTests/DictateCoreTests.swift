@testable import DictateCore
import Foundation
import Testing

struct CleanupTests {
    @Test(arguments: [
        ("Um, so I think it works.", "So I think it works."),
        ("I think, uh, it works.", "I think it works."),
        ("Well, um, I think so.", "Well, I think so."),
        ("We should, uh, fix it.", "We should fix it."),
        ("So uh I think um it works", "So I think it works"),
        ("It works um.", "It works."),
        ("It works. Uh, then we ship.", "It works. Then we ship."),
        ("Ummm hmm okay", "Okay"),
        ("the the cat sat", "the cat sat"),
        ("The the cat sat", "The cat sat"),
        ("I had had enough", "I had had enough"),
        ("I I I think so", "I think so"),
        ("You know, it works.", "It works."),
        ("You know the answer.", "You know the answer."),
        ("Do you know, it works.", "Do you know, it works."),
        ("Erm. Right.", "Right."),
        ("", ""),
        ("Fix the umbrella and the error", "Fix the umbrella and the error"),
    ])
    func cleans(input: String, expected: String) {
        #expect(Cleanup.apply(input) == expected)
    }
}

struct HotkeyStateTests {
    @Test func tapTogglesRecording() {
        var s = HotkeyState(holdThreshold: 0.3)
        #expect(s.keyDown(at: 0) == .start)
        #expect(s.keyUp(at: 0.1) == .none)
        #expect(s.recording)
        #expect(s.keyDown(at: 5) == .stop)
        #expect(s.keyUp(at: 5.1) == .none)
        #expect(!s.recording)
    }

    @Test func holdStopsOnRelease() {
        var s = HotkeyState(holdThreshold: 0.3)
        #expect(s.keyDown(at: 0) == .start)
        #expect(s.keyUp(at: 2) == .stop)
        #expect(!s.recording)
    }

    @Test func resetCancels() {
        var s = HotkeyState(holdThreshold: 0.3)
        _ = s.keyDown(at: 0)
        s.reset()
        #expect(s.keyUp(at: 1) == .none)
        #expect(s.keyDown(at: 2) == .start)
    }
}

struct ConfigTests {
    @Test func missingKeysUseDefaults() throws {
        let config = try JSONDecoder().decode(
            Config.self,
            from: Data(#"{"excludeApps":["com.tinyspeck.slackmacgap"]}"#.utf8)
        )
        #expect(config.model == "parakeet-v2")
        #expect(config.excludeApps == ["com.tinyspeck.slackmacgap"])
    }
}

struct HistoryTests {
    @Test func savesAndPrunes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = History(root: root)
        let old = Date(timeIntervalSinceNow: -40 * 86400)
        func record(_ date: Date) -> DictationRecord {
            DictationRecord(
                date: date,
                app: nil,
                model: "m",
                raw: "a",
                cleaned: "a",
                pasted: true,
                audioSeconds: 1,
                timingsMs: [:]
            )
        }
        try history.save(record(old))
        let recent = try history.save(record(Date()))
        history.prune(olderThanDays: 30)
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(left == [recent.lastPathComponent])
    }
}

struct StreamingTests {
    @Test func editKeepsCommonPrefix() {
        #expect(TextEdit.from("So I think we should, ", to: "So I think we should fix it.")
            == TextEdit(backspaces: 2, insert: " fix it."))
        #expect(TextEdit.from("", to: "Hi") == TextEdit(backspaces: 0, insert: "Hi"))
        #expect(TextEdit.from("Hi ", to: "") == TextEdit(backspaces: 3, insert: ""))
        #expect(TextEdit.from("café ", to: "café.") == TextEdit(backspaces: 1, insert: "."))
    }

    @Test func liveTextCleans() {
        var live = LiveText()
        #expect(live.update("Um, so I") == "So I")
        var empty = LiveText()
        #expect(empty.update("uh").isEmpty)
    }

    @Test func punctuationFlipsOnlyAppend() {
        var live = LiveText()
        var previous = ""
        for pass in [
            "Okay.",
            "Okay, so",
            "Okay so the pl",
            "Okay, so the plan.",
            "Okay so the plan for today.",
            "Okay, so the plan for today is",
        ] {
            let text = live.update(pass)
            #expect(text.hasPrefix(previous), "\(pass) deleted text: \(previous) -> \(text)")
            previous = text
        }
        #expect(previous == "Okay, so the plan for today is")
        // A shorter pass deletes nothing.
        #expect(live.update("Okay so the") == previous)
    }

    @Test func aDifferentWordIsRewritten() {
        var live = LiveText()
        _ = live.update("fix the herder tab")
        #expect(live.update("fix the herdr tab bar") == "fix the herdr tab bar")
    }

    @Test func sentenceBreaksOnlyAppend() {
        var live = LiveText()
        #expect(live.update("It works.") == "It works")
        #expect(live.update("It works. Then") == "It works. Then")
    }

    @Test func partialHyphensDontStick() {
        var live = LiveText()
        #expect(live.update("if that all-") == "if that all")
        #expect(live.update("if that all- works") == "if that all works")
    }

    @Test func finishDropsWordsOnlyAPartialHeard() {
        var live = LiveText()
        _ = live.update("fix the tab bar now")
        #expect(live.finish("Fix the tab bar.") == "Fix the tab bar.")
    }

    @Test func finishSettlesTailPunctuation() {
        var live = LiveText(liveWords: 2)
        _ = live.update("Okay so the plan is done")
        #expect(live.finish("Okay, so the plan is done.") == "Okay so the plan is done.")
    }

    @Test func normalizesWords() {
        #expect(normalizedWords("We test it in Slack, and") == ["we", "test", "it", "in", "slack", "and"])
    }
}
