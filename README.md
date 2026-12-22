# dictate

On-device dictation for macOS. Press Cmd+K in any app, talk, and the words stream into whatever has focus. Speech to text runs on this Mac with Parakeet (via [FluidAudio](https://github.com/FluidInference/FluidAudio)); nothing leaves the machine.

* Tap Cmd+K to start and again to stop, or hold it while you talk. Esc cancels.
* Words appear as you say them and are only rewritten when the model hears a different word.
* Fillers (um, uh), stutters and doubled words are removed.
* Every dictation is saved with its audio in `~/Library/Application Support/dictate/history/` for tuning.

## Install

```sh
./install.sh
```

Builds a release, installs `~/Applications/dictate.app`, links `config.json` into `~/.config/dictate/`, and starts it at login. Grant Microphone and Accessibility when asked. The first start downloads the model (about a minute). Logs go to `~/Library/Logs/dictate.log`.

## Develop

`make setup` installs SwiftLint and SwiftFormat and turns on a pre-commit hook that checks staged files. Run `make check` (format, lint, tests) before committing.

```sh
swift test                                   # unit tests
swift run dictate transcribe clip.wav        # run the pipeline on a file
swift run -c release dictate stream clip.wav # replay as if spoken: passes, rewrites, word lag
swift run dictate preview out.png            # render the indicator
```

The design and plans are in [docs/spec.md](docs/spec.md).
