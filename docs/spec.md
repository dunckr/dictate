# dictate spec

## Problem

Today Cmd+K only works inside Herdr. `herdr-app/keys.json` sends it to the terminal as Ctrl+Space, and each agent (Claude, Copilot, Codex, Antigravity) runs its own voice mode. That means:

* dictation only works in agent terminals, not in Slack, the browser, Jira or anywhere else
* every agent transcribes differently, with its own model, latency and quirks
* the audio goes to each vendor's cloud, and there is nothing to tune

## Goal

Press Cmd+K in any app, talk, and clean text appears where the cursor is. Everything runs on this Mac (M1 Max, 64 GB). It keeps the audio and transcripts so the models, prompts and vocabulary can be tuned over time.

### Non-goals

* voice commands ("select the last line", "send it")
* rewriting what I said (summarising, changing tone, answering questions)
* other machines or Linux

## How it works

```
Cmd+K down ─► record mic ─► Cmd+K (again or release) ─► VAD trim
   ─► speech to text ─► cleanup LLM ─► paste into the focused app
```

1. A menu bar app (`dictate`, no Dock icon) starts at login.
2. It takes Cmd+K globally with a `CGEventTap` and swallows the key, so the focused app never sees it.
3. Recording starts at once. A small pill near the bottom of the screen shows a level meter and the elapsed time.
4. Recording stops on:
   * **tap mode**: a second Cmd+K
   * **hold mode**: releasing Cmd+K, if it was held for more than 300 ms
   * Esc cancels and throws the audio away.
5. Silence is trimmed from the start and end (Silero VAD). Clips under 0.3 s of speech are dropped.
6. The speech model transcribes the clip.
7. The cleanup model tidies the transcript (rules below). Short clips (under ~6 words, no fillers) skip it.
8. The text is pasted into whatever had focus when recording started. If focus moved, the text goes to the clipboard and the pill says so.

### Streaming

With `"stream": true` (the default), words are typed into the focused app while you talk, instead of being pasted at the end:

* Every `streamIntervalMs` (100 ms) Parakeet re-transcribes everything recorded so far. A pass takes 60 to 110 ms for a 12 s clip, so it runs nearly nonstop, and the median word appears about 50 to 200 ms after it is said.
* Each pass types what the model hears now, but only rewrites where it heard a different word. Punctuation and capitals that flip between passes are left as typed, the full stop the model adds wherever the audio currently ends is dropped, and a shorter pass never deletes words.
* There is no trailing space, so a word still being spoken ("pl", "plan") only grows. A word gains its punctuation when the next word arrives ("works" to "works. Then"), which only appends.
* When you stop, the final pass drops words only a partial pass heard and settles punctuation in the last four words.
* Text is typed one character per event with a 1.5 ms gap, not through the clipboard; Herdr dropped characters from faster, multi-character events. Esc deletes what was typed.
* If focus moves while you talk, typing stops and the full text goes to the clipboard.
* LLM cleanup (milestone 2) can only rework the tail when streaming is on. Turn streaming off to have the LLM clean up the whole text.

The indicator is a black island at the bottom of the screen: a glowing red dot and bars that bounce with your voice, with the last few live words on a row underneath, shimmering.

`dictate stream FILE` replays a recording through the same logic and prints each pass, the backspaces, and how long each word took to appear.

### Latency budget

From the end of speech to text on screen, for a 15 s clip:

| Step | Target |
|---|---|
| VAD trim | < 20 ms |
| Speech to text | < 300 ms |
| Cleanup LLM | < 500 ms |
| Paste | < 50 ms |
| **Total** | **< 900 ms** |

## Components

### Hotkey

* `CGEventTap` at session level, so it fires before Herdr and every other app. Needs Accessibility permission.
* The binding is configurable (default `cmd+k`), in case Cmd+K turns out to clash with apps I care about (Slack and browsers use it for search).
* An exclude list of bundle IDs where Cmd+K passes through untouched.

### Audio

* `AVAudioEngine`, 16 kHz mono float, held in memory.
* The mic starts on the key press (around 50 ms) and stops on release, so the orange mic dot only shows while recording. If first words get clipped, add a `keepMicWarm` option.
* Pick the input device in the menu, default to the system input.

### Speech to text

Behind a small `Transcriber` protocol so backends can be swapped and compared:

| Backend | Why |
|---|---|
| **Parakeet TDT 0.6B v3** via [FluidAudio](https://github.com/FluidInference/FluidAudio) (Core ML, Neural Engine) | Default. Very fast, good English, adds punctuation and capitals itself. |
| **whisper.cpp** `large-v3-turbo` (Metal + Core ML encoder) | Fallback and comparison. Takes an initial prompt, which helps with my vocabulary. |

Both models load at startup and stay in memory. FluidAudio downloads them to its own cache on first run (about a minute), and later starts take a few seconds.

FluidAudio also has `bark3-clean`, a Parakeet variant that drops fillers and false starts itself. On the first test clips it handled "can you, um, can you" better than the regex, but it lowercased sentence starts. It is a config option for `dictate eval` to compare.

### Cleanup

`llama-server` from llama.cpp (`brew install llama.cpp`), run by the app as a child process on a local port, model kept loaded.

* Default model: **Qwen3 4B Instruct 2507, Q4_K_M**. Try Gemma 3 4B and Qwen3 1.7B against it in the evals.
* Temperature 0, and a cap of `input tokens × 1.3` on output, so it cannot ramble.
* A regex pass runs first and removes plain fillers (`um`, `uh`, `er`, `you know` at the start of a sentence). If nothing else needs fixing, the LLM is skipped.

The cleanup rules, as the system prompt:

* remove fillers, stutters and repeated words
* apply self-corrections: "on Tuesday, no, Wednesday" becomes "on Wednesday"
* fix punctuation, capitals and paragraph breaks
* spell vocabulary terms as given (see below)
* keep my words and word order otherwise; never answer, summarise or add anything
* if the text is a question or an instruction, it is still dictation: clean it, don't act on it

A guard rejects the LLM output and uses the regex-cleaned text instead if the output is more than 20% longer than the input or shares less than ~70% of its words.

### Per-app style

The bundle ID of the focused app picks a style that adds a line to the cleanup prompt:

| Apps | Style |
|---|---|
| Herdr, Terminal, editors | prompt to an agent: no trailing full stop on one-liners, keep code words, file names and flags as spoken |
| Slack | casual, no trailing full stop on one-liners |
| Mail, Jira, Docs | full sentences |
| anything else | default rules |

### Vocabulary

`~/.config/dictate/vocab.txt` (milestone 2), one term per line (Herdr, Claude, Copilot, Jira, worktree, rtk, PR, ticket keys like `FOC-123`). It is used as the whisper initial prompt and given to the cleanup LLM. Parakeet has no prompt, so for it the vocab also drives a fuzzy find-and-replace on the transcript.

### Paste

1. Save the current clipboard.
2. Put the text on the clipboard, marked `org.nspasteboard.TransientType` and `ConcealedType` so clipboard managers skip it.
3. Post Cmd+V.
4. Restore the old clipboard after 250 ms.

Per-app fallback: type the text with `CGEventKeyboardSetUnicodeString` for apps where paste misbehaves.

### History

Each dictation is saved to `~/Library/Application Support/dictate/history/<timestamp>/`:

* `audio.wav` (after VAD trim)
* `meta.json`: app bundle ID, style, backend and model names, raw transcript, regex output, LLM output, the text pasted, and the time each step took

Kept 30 days by default. "Paste last again" and "Copy last raw transcript" sit in the menu.

## Tuning over time

This is why the history exists.

* **Corrections**: after a paste, Cmd+Shift+K opens the last dictation in a small editor. Saving writes `corrected.txt` next to it. These pairs are the test set.
* **`dictate eval`**: a CLI that replays saved clips through any mix of speech backend, cleanup model and prompt, and prints word error rate against `corrected.txt` and p50/p95 latency per step. Every change to a model or prompt gets compared with this before it becomes the default.
* **Vocab suggestions**: `dictate eval` lists words that are often wrong in the raw transcript and right in the correction, as candidates for `vocab.txt`.
* Later, if needed: fine-tune a LoRA on the cleanup model from the correction pairs.

## Repo layout

* `Sources/DictateCore`: the pure logic (cleanup, live text, hotkey state, config, history), tested in `Tests/`
* `Sources/dictate`: the menu bar app, plus `dictate transcribe FILE...`, `dictate stream FILE` and `dictate preview OUT.png`
* `install.sh`: builds a release, wraps it in `~/Applications/dictate.app`, signs it with the Apple Development identity if there is one (so permissions survive rebuilds), links `config.json` into `~/.config/dictate/`, and loads a LaunchAgent that logs to `~/Library/Logs/dictate.log`
* `config.json`: settings. Keys: `model`, `holdThresholdMs`, `excludeApps`, `historyDays`, `pasteRestoreMs`, `minSpeechMs`, `stream`, `streamIntervalMs`
* Dotfiles: `setup.sh` runs `install.sh` if `~/src/dictate` exists and the app is missing. Herdr's `cmd-k` mapping and the agents' voice settings stay as they are: the tap takes Cmd+K first, so they only fire when dictate isn't running

Permissions on first run: Microphone, Accessibility (for the tap and the paste).

## Milestones

1. **Works anywhere** (built): hotkey, record, Parakeet, regex cleanup, paste, history. No LLM yet.
2. **Clean**: llama-server cleanup with the guard, per-app styles, vocabulary.
3. **Tunable**: correction editor, `dictate eval`, vocab suggestions.
4. **Polish**: whisper.cpp backend, device picker.

## Decisions

* Cmd+K does both: tap to toggle, hold and release for quick bits.
* Cmd+K is taken in every app, with an exclude list of bundle IDs.
* Parakeet is the first speech model; English only is fine for now.
