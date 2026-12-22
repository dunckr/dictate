import AppKit
import AVFoundation
import DictateCore

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private var config = Config()
    private var configError: String?
    private var engine: Engine!
    private let recorder = Recorder()
    private let hotkey = Hotkey()
    private let pill = Pill()
    private let history = History()
    private var keys = HotkeyState(holdThreshold: 0.3)
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Loading model…", action: nil, keyEquivalent: "")

    private var ready = false
    private var busy = false
    private var target: NSRunningApplication?
    private var recordingStarted = Date()
    private var last: DictationRecord?

    /// Streaming state for the current dictation.
    private var streamTask: Task<Void, Never>?
    /// What has been typed into the target app so far.
    private var typed = ""
    private var live = LiveText()
    private var firstTextMs: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        do { config = try Config.load() } catch {
            configError = "config.json: \(error.localizedDescription)"
        }
        keys.holdThreshold = Double(config.holdThresholdMs) / 1000
        engine = Engine(model: config.model)
        history.prune(olderThanDays: config.historyDays)

        setUpMenu()
        recorder.onLevel = { [weak self] level in self?.pill.setLevel(level) }
        hotkey.isRecording = { [weak self] in MainActor.assumeIsolated { self?.keys.recording ?? false } }
        hotkey.passThrough = { [weak self] in MainActor.assumeIsolated { self?.focusedAppExcluded() ?? false } }
        hotkey.onDown = { [weak self] in MainActor.assumeIsolated { self?.keyDown() } }
        hotkey.onUp = { [weak self] in MainActor.assumeIsolated { self?.keyUp() } }
        hotkey.onEscape = { [weak self] in MainActor.assumeIsolated { self?.cancel() } }

        AVCaptureDevice.requestAccess(for: .audio) { granted in
            NSLog("dictate: microphone %@", granted ? "allowed" : "denied")
        }
        startHotkey(prompt: true)
        loadModel()
    }

    // MARK: Setup

    private func startHotkey(prompt: Bool) {
        if hotkey.start() {
            if !prompt { setStatus(ready ? "Ready: \(config.model)" : "Loading \(config.model)…") }
            NSLog("dictate: hotkey active")
            return
        }
        if prompt {
            // The kAXTrustedCheckOptionPrompt global is not concurrency-safe; this is its value.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        setStatus("Needs Accessibility permission")
        // Permission is granted in System Settings; try again until it is.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.startHotkey(prompt: false) }
    }

    private func loadModel() {
        setStatus("Loading \(config.model)…")
        Task {
            do {
                try await engine.load()
                ready = true
                setStatus(configError ?? "Ready: \(config.model)")
            } catch {
                setStatus("Model failed: \(error.localizedDescription)")
            }
        }
    }

    private func setUpMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "dictate")
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(item("Paste last again", #selector(pasteLast)))
        menu.addItem(item("Copy last raw transcript", #selector(copyLastRaw)))
        menu.addItem(.separator())
        menu.addItem(item("Open history", #selector(openHistory)))
        menu.addItem(item("Edit config", #selector(editConfig)))
        menu.addItem(.separator())
        menu.addItem(item("Quit dictate", #selector(quit), key: "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func setStatus(_ text: String) {
        guard statusLine.title != text else { return }
        statusLine.title = text
        NSLog("dictate: %@", text)
    }

    private func focusedAppExcluded() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return config.excludeApps.contains(id)
    }

    // MARK: Recording

    private func keyDown() {
        switch keys.keyDown(at: ProcessInfo.processInfo.systemUptime) {
        case .start: start()
        case .stop: finish()
        case .none: break
        }
    }

    private func keyUp() {
        if keys.keyUp(at: ProcessInfo.processInfo.systemUptime) == .stop { finish() }
    }

    private func start() {
        guard ready, !busy else {
            keys.reset()
            pill.show(busy ? "Still transcribing…" : statusLine.title, hideAfter: 1.5)
            return
        }
        target = NSWorkspace.shared.frontmostApplication
        do {
            try recorder.start()
        } catch {
            keys.reset()
            pill.show("Mic failed: \(error.localizedDescription)", hideAfter: 3)
            return
        }
        recordingStarted = Date()
        typed = ""
        live = LiveText()
        firstTextMs = nil
        pill.showRecording()
        statusItem.button?.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "recording")
        if config.stream { streamTask = Task { await streamLoop() } }
    }

    private func stopRecording() -> [Float] {
        streamTask?.cancel()
        statusItem.button?.image = NSImage(systemSymbolName: "mic", accessibilityDescription: "dictate")
        return recorder.stop()
    }

    private var targetFocused: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == target?.processIdentifier
    }

    /// Re-transcribes everything so far and types it, rewriting whatever changed.
    private func streamLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(config.streamIntervalMs))
            guard !Task.isCancelled else { return }
            let samples = recorder.snapshot()
            guard samples.count > Engine.sampleRate * 3 / 10,
                  let hypothesis = try? await engine.transcribe(samples) else { continue }
            // Everything here runs on the main actor, so once finish() has
            // cancelled this task nothing below can type behind its back.
            guard !Task.isCancelled else { return }
            sync(to: live.update(hypothesis))
            pill.setLiveText(live.tail)
        }
    }

    /// Types or deletes so the app shows `text`. Stops once focus has moved.
    @discardableResult
    private func sync(to text: String) -> Bool {
        guard targetFocused else { return false }
        let edit = TextEdit.from(typed, to: text)
        guard !edit.isEmpty else { return true }
        Typer.apply(edit)
        typed = text
        if firstTextMs == nil, !text.isEmpty {
            firstTextMs = Int(Date().timeIntervalSince(recordingStarted) * 1000)
        }
        return true
    }

    private func cancel() {
        keys.reset()
        _ = stopRecording()
        let streaming = streamTask
        streamTask = nil
        Task {
            await streaming?.value
            sync(to: "")
            pill.show("Cancelled", hideAfter: 0.8)
        }
    }

    private func finish() {
        let samples = stopRecording()
        let streaming = streamTask
        streamTask = nil
        let audioSeconds = Double(samples.count) / Double(Engine.sampleRate)
        let started = Date()
        let app = target
        busy = true
        pill.show("Transcribing…")

        Task {
            defer { busy = false }
            await streaming?.value
            var timings: [String: Int] = [:]
            if let firstTextMs { timings["firstText"] = firstTextMs }
            func lap(_ name: String, since: Date) -> Date {
                timings[name] = Int(Date().timeIntervalSince(since) * 1000)
                return Date()
            }
            do {
                var t = Date()
                guard let speech = try await engine.speech(in: samples, minSpeech: Double(config.minSpeechMs) / 1000)
                else {
                    sync(to: "")
                    pill.show("No speech", hideAfter: 1)
                    return
                }
                t = lap("vad", since: t)
                let raw = try await engine.transcribe(speech)
                t = lap("asr", since: t)
                let cleaned = config.stream ? live.finish(raw) : Cleanup.apply(raw)
                t = lap("cleanup", since: t)
                guard !cleaned.isEmpty else {
                    sync(to: "")
                    pill.show("No words", hideAfter: 1)
                    return
                }

                let streamed = config.stream
                let delivered: Bool
                if streamed {
                    // Fix up whatever was typed while talking.
                    delivered = sync(to: cleaned)
                } else {
                    delivered = targetFocused
                    if delivered { Paster.paste(cleaned, restoreAfterMs: config.pasteRestoreMs) }
                }
                if delivered {
                    pill.hide()
                } else {
                    Paster.copy(cleaned)
                    pill.show("Focus changed: copied", hideAfter: 2)
                }
                _ = lap("paste", since: t)
                timings["total"] = Int(Date().timeIntervalSince(started) * 1000)

                let record = DictationRecord(
                    date: recordingStarted, app: app?.bundleIdentifier, model: config.model,
                    raw: raw, cleaned: cleaned, pasted: delivered, streamed: streamed,
                    audioSeconds: audioSeconds, timingsMs: timings
                )
                last = record
                save(record, audio: speech)
            } catch {
                pill.show("Failed: \(error.localizedDescription)", hideAfter: 3)
            }
        }
    }

    private func save(_ record: DictationRecord, audio: [Float]) {
        guard config.historyDays > 0 else { return }
        do {
            let dir = try history.save(record)
            try Engine.writeWav(audio, to: dir.appendingPathComponent("audio.wav"))
        } catch {
            NSLog("dictate: could not save history: \(error)")
        }
    }

    // MARK: Menu actions

    @objc private func pasteLast() {
        guard let text = last?.cleaned else { return }
        // Let the menu close so focus is back on the previous app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [config] in
            Paster.paste(text, restoreAfterMs: config.pasteRestoreMs)
        }
    }

    @objc private func copyLastRaw() {
        if let raw = last?.raw { Paster.copy(raw) }
    }

    @objc private func openHistory() {
        try? FileManager.default.createDirectory(at: history.root, withIntermediateDirectories: true)
        NSWorkspace.shared.open(history.root)
    }

    @objc private func editConfig() {
        let url = Config.url
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? Data("{}\n".utf8).write(to: url)
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
