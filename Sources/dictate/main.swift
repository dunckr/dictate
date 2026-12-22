import AppKit
import DictateCore

/// `dictate transcribe [--model NAME] FILE...` runs the same pipeline on saved
/// audio and prints timings, without the hotkey or paste. With no arguments
/// it runs the menu bar app.
let args = Array(CommandLine.arguments.dropFirst())

if args.first == "transcribe" || args.first == "stream" {
    Task {
        do {
            if args.first == "stream" {
                try await streamFile(Array(args.dropFirst()))
            } else {
                try await transcribeFiles(Array(args.dropFirst()))
            }
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("dictate: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    dispatchMain()
}

MainActor.assumeIsolated {
    if args.first == "preview", args.count > 1 {
        // Renders the island mid-word to a PNG.
        MainActor.assumeIsolated {
            let pill = Pill()
            for _ in 0 ..< 20 { pill.setLevel(0.8) }
            pill.setLiveText(args.count > 2 ? args[2] : "streaming change for")
            try? pill.renderPNG(to: URL(fileURLWithPath: args[1]), steps: 12)
        }
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

func transcribeFiles(_ args: [String]) async throws {
    var model = (try? Config.load())?.model ?? Config().model
    var files: [String] = []
    var i = 0
    while i < args.count {
        if args[i] == "--model", i + 1 < args.count {
            model = args[i + 1]
            i += 2
        } else {
            files.append(args[i])
            i += 1
        }
    }
    guard !files.isEmpty else {
        print("usage: dictate transcribe [--model NAME] FILE...")
        return
    }

    let engine = Engine(model: model)
    var t = Date()
    try await engine.load()
    print("model \(model) loaded in \(ms(since: t)) ms")

    for file in files {
        let samples = try Engine.readWav(URL(fileURLWithPath: file))
        t = Date()
        guard let speech = try await engine.speech(in: samples, minSpeech: 0.3) else {
            print("\(file): no speech")
            continue
        }
        let vad = ms(since: t)
        t = Date()
        let raw = try await engine.transcribe(speech)
        let asr = ms(since: t)
        let seconds = String(format: "%.1f", Double(samples.count) / Double(Engine.sampleRate))
        print("""
        \(file) (\(seconds) s, vad \(vad) ms, asr \(asr) ms)
          raw:     \(raw)
          cleaned: \(Cleanup.apply(raw))
        """)
    }
}

func ms(since date: Date) -> Int { Int(Date().timeIntervalSince(date) * 1000) }

/// Replays a file as if it were being spoken and prints the text on screen
/// after each pass, then how long each word took to appear after it was said.
/// Options: --model NAME, --interval MS, --quiet.
func streamFile(_ args: [String]) async throws {
    guard let file = args.last else {
        print("usage: dictate stream [--model NAME] [--interval MS] [--quiet] FILE")
        return
    }
    func option(_ name: String) -> String? {
        args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }
    let config = (try? Config.load()) ?? Config()
    let model = option("--model") ?? config.model
    let interval = Double(option("--interval").flatMap(Int.init) ?? config.streamIntervalMs) / 1000
    let quiet = args.contains("--quiet")

    let engine = Engine(model: model)
    try await engine.load()
    let samples = try Engine.readWav(URL(fileURLWithPath: file))
    let rate = Double(Engine.sampleRate)
    let duration = Double(samples.count) / rate

    // Each pass: when it finished and what the model heard (raw, so word
    // positions line up with the final transcript's timings).
    var screens: [(at: TimeInterval, text: String)] = []
    var typed = ""
    var live = LiveText()
    var backspaces = 0
    var now = interval
    var passes: [Int] = []
    while now < duration {
        let t = Date()
        let hypothesis = try await engine.transcribe(Array(samples[..<Int(now * rate)]))
        let cost = Date().timeIntervalSince(t)
        passes.append(Int(cost * 1000))
        let done = now + cost
        let target = live.update(hypothesis)
        let edit = TextEdit.from(typed, to: target)
        if !edit.isEmpty {
            backspaces += edit.backspaces
            typed = target
            screens.append((done, hypothesis))
            if !quiet {
                print(String(format: "%5.2fs  %@%@", done, edit.backspaces > 0 ? "[⌫\(edit.backspaces)] " : "", typed))
            }
        }
        // The next pass starts when this one is done, or on the next tick.
        now = max(now + interval, done)
    }
    let t = Date()
    let finalResult = try await engine.transcribeDetailed(samples)
    let finalAt = duration + Date().timeIntervalSince(t)
    let final = live.finish(finalResult.text)
    backspaces += TextEdit.from(typed, to: final).backspaces
    screens.append((finalAt, finalResult.text))

    // A word counts as shown from the first screen that has it right (same
    // word in the same place), as the final transcript has it.
    let finalWords = normalizedWords(finalResult.text)
    let ends = Engine.wordEndTimes(finalResult)
    var lags: [Double] = []
    for (i, end) in ends.enumerated() where i < finalWords.count {
        let shown = screens.first { screen in
            let words = normalizedWords(screen.text)
            return i < words.count && words[i] == finalWords[i]
        }?.at ?? finalAt
        lags.append((shown - end) * 1000)
    }
    lags.sort()
    func pct(_ p: Double) -> Int { lags.isEmpty ? 0 : Int(lags[min(lags.count - 1, Int(Double(lags.count) * p))]) }
    print("""
    final: \(final)
    word lag ms: p50 \(pct(0.5))  p90 \(pct(0.9))  max \(pct(0.99))   backspaces \(backspaces)   \
    pass ms: median \(passes.sorted()[passes.count / 2]) max \(passes.max() ?? 0)
    """)
}
