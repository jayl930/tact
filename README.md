# Tact

A menu bar app that records meetings and turns them into Markdown transcripts on your Mac. Nothing leaves the Mac.

- Pick a saved meeting (or a new one) in the menu bar, press Record. Pause and Stop while it runs.
- In person, Online and Hybrid meetings. Online and Hybrid also record what the Mac plays, on a separate track.
- Import audio recorded elsewhere.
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
