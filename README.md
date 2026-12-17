# Tact

A menu bar meeting recorder for macOS that transcribes on device. Record a meeting, and Tact writes a
Markdown transcript with every speaker named into a folder you choose. Audio never leaves your Mac, and
transcripts leave it only if you turn on a summary plugin.

## Features

- **One-click recording** from the menu bar. Saved meetings remember their attendees, language and
  folder. Global shortcut ⌥⇧R.
- **In person, online and hybrid.** Online and hybrid meetings record the microphone and what the Mac
  plays on separate tracks on a shared clock, and hybrid recordings drop the remote side's echo picked up
  by the microphone.
- **Local transcription** with Cohere Transcribe 2 through
  [transcribe2kr.cpp](https://github.com/jayl930/transcribe2kr.cpp) (ggml, Metal), in Korean and English.
  Attendee names are passed to the model as hints.
- **Speaker diarization** with [FluidAudio](https://github.com/FluidInference/FluidAudio). Teach Tact a
  voice once and it names that person in later meetings. Only a voice print is kept, never the audio.
- **Transcript editor**: play the recording along with the text, click a sentence to hear it, correct
  words, rename speakers, search every transcript.
- **Glossary**: save a word spelled your way when you correct it. Saved words are favoured while
  transcribing and fixed in new transcripts.
- **Neural Engine**: the recommended model can run its encoder on the Apple Neural Engine, which is faster
  and keeps the Mac cooler. A switch goes back to the GPU.
- **Summaries with plugins** (optional, off until turned on): send a transcript to Codex, Alli or any API
  you set up, by hand or automatically per meeting.
- **Upload** audio or video recorded elsewhere.
- **Presentation Mode** hides the menu bar while you record.
- English and Korean UI.

## Requirements

- macOS 15 or later on Apple Silicon
- About 0.5 GB or 2.3 GB of disk for the transcription model, downloaded on first launch from
  [Hugging Face](https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF)
- 1.8 GB more for the optional Neural Engine encoder of the recommended model

## Install

1. Download `Tact-v….dmg` from the [latest release](https://github.com/jayl930/tact/releases/latest),
   open it and drag Tact to Applications.
2. Tact is not notarized yet, so macOS blocks the first launch. Open System Settings › Privacy &
   Security and click **Open Anyway**.
3. The setup window downloads the models. After that, Tact lives in the menu bar.
4. macOS asks for the microphone at the first recording. Online and hybrid meetings also need Tact
   enabled in System Settings › Privacy & Security › Screen & System Audio Recording.

Updates are delivered with [Sparkle](https://sparkle-project.org).

## How it works

```
Tact.app ──────────────────────────────────────────┐      TactEngine.xpc ─────────────────────┐
│ menu bar popover, main window (SwiftUI)          │      │ stateless, quits when idle         │
│ capture: AVAudioEngine + ScreenCaptureKit        │ job  │ FluidAudio diarization             │
│ library: SQLite (GRDB), processing queue         │ ───▶ │ Silero VAD, turn-aligned chunks    │
│ Markdown export                                  │ ◀─── │ transcribe2kr.cpp (Metal)          │
└──────────────────────────────────────────────────┘result└────────────────────────────────────┘
```

Recording writes each source to its own AAC track, padded onto one timeline so tracks stay aligned
across pauses, dropouts and device changes. When a recording stops, the queue sends the track paths
and known voice prints to the XPC helper, which diarizes, cuts the audio at speaker turns, transcribes
each piece and returns the transcript. Heavy ML runs out of process, so a model crash never takes the
recorder down. The SQLite library is the source of truth; Markdown files are rendered from it.

| Path | Contents |
| --- | --- |
| `App/` | App target: status item, popover, main window and service wiring |
| `Engine/` | XPC helper `Kryptic.Tact.Engine`: transcriber and diarizer implementations |
| `Packages/TactKit/Sources/TactEngineKit` | Job and result types, engine protocols, pure pipeline, XPC client |
| `Packages/TactKit/Sources/TactCore` | Library (GRDB), queue policy, recording state machine, Markdown, retention |
| `Packages/TactKit/Sources/TactAudio` | Microphone and system audio capture, track writers, playback |
| `Packages/TactKit/Sources/DesignSystem` | Colors and small shared views |
| `scripts/` | Engine build, release packaging, QA harness |

## Building

```sh
brew install xcodegen cmake
scripts/build-engine.sh   # transcribe2kr.cpp xcframework and Silero VAD model, pinned tag
xcodegen generate
open Tact.xcodeproj
```

Run the unit tests (no microphone or model needed):

```sh
swift test --package-path Packages/TactKit
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for conventions, the QA harness and the release process.

## License

[Apache License 2.0](LICENSE). See [NOTICE](NOTICE). Third-party notices are in
[App/Resources/ThirdPartyNotices.txt](App/Resources/ThirdPartyNotices.txt).
