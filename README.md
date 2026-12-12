# Tact

A menu bar app that records meetings and turns them into Markdown transcripts on your Mac. Nothing leaves the Mac.

- Pick a saved meeting (or a new one) in the menu bar, press Record. Pause and Stop while it runs.
- In person, Online and Hybrid meetings. Online and Hybrid also record what the Mac plays, on a separate track.
- Upload audio recorded elsewhere.
- Transcribes in the background with Cohere Transcribe 2 ([transcribe2kr.cpp](https://github.com/jayl930/transcribe2kr.cpp)), finds speakers with [FluidAudio](https://github.com/FluidInference/FluidAudio), and names the ones whose voices you taught in People. The meeting's attendees are passed to the model as name hints.
- Saves `YYYY-MM-DD Meeting.md` into the folder you chose.

Requires macOS 15 on Apple Silicon. The models (speaker models, and the 2.3 GB or 0.5 GB transcription model from [Hugging Face](https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF)) download on first launch.

## Build

```sh
brew install xcodegen cmake
scripts/build-engine.sh        # transcribe2kr.cpp xcframework + Silero VAD, pinned tag
xcodegen generate
open Tact.xcodeproj
```

Unit tests: `swift test --package-path Packages/TactKit`.

## QA

`scripts/qa` runs a separate copy of the app (bundle id `Kryptic.Tact.QA`) against a scratch home folder, so it never touches your library:

```sh
scripts/qa/qa.sh app /tmp/tactqa                                    # build TactQA.app
scripts/qa/qa.sh home /tmp/tactqa "$HOME/Library/Application Support/Tact"   # link installed models
scripts/qa/manifest.py /tmp/tactqa/out /tmp/tactqa/set.json clips/*.wav
scripts/qa/qa.sh run /tmp/tactqa /tmp/tactqa/set.json /tmp/tactqa/result.json
scripts/qa/score.py cer /tmp/tactqa/result.json refs.json           # or: speakers … truth.json
```

`make_joined.py` builds files with known speaker turns from a public set such as Zeroth-Korean.
