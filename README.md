<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" alt="Tact icon">
</p>

<h1 align="center">Tact</h1>

<p align="center"><b>Your meetings, by speaker, in your folder.</b></p>

<p align="center">
  <a href="https://github.com/jayl930/tact/releases/latest">Download</a> ·
  <a href="#install">Install</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="#for-developers">For developers</a>
</p>

<p align="center">
  <a href="https://github.com/jayl930/tact/actions/workflows/ci.yml"><img src="https://github.com/jayl930/tact/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/jayl930/tact/releases/latest"><img src="https://img.shields.io/github/v/release/jayl930/tact" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-lightgrey" alt="macOS 15 or later on Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue.svg" alt="Apache 2.0 license"></a>
</p>

<p align="center">
  <img src="docs/screenshots/shot-1-hero.png" width="860" alt="Tact's menu bar popover over its main window, showing a transcript with each speaker named">
</p>

Tact sits in your menu bar. Pick a meeting, click record, and when you stop, a Markdown transcript
with every speaker named is waiting in your folder. It works for in-person, online and hybrid
meetings, in Korean and English.

Runs entirely on your Mac: no account, no server, no audio uploads. [Privacy](#privacy)

## What it does

<table>
<tr>
<td width="50%"><img src="docs/screenshots/shot-2-presets.png" alt="A saved meeting in the popover, with its attendees picker open"></td>
<td width="50%"><img src="docs/screenshots/shot-3-speakers.png" alt="A transcript with a speaker menu open on Learn voice"></td>
</tr>
<tr>
<td><b>Presets for your regular meetings.</b> Attendees, language, and save folder stay set for recurring calls, so you can start in a click.</td>
<td><b>Knows who's talking.</b> Tag a voice in one transcript, and Tact labels that speaker automatically in future meetings.</td>
</tr>
<tr>
<td><img src="docs/screenshots/shot-4-summaries.png" alt="A meeting summary made by Codex, next to the transcript tab"></td>
<td><img src="docs/screenshots/shot-5-vocabulary.png" alt="A corrected word in a transcript, with Save and Replace all buttons"></td>
</tr>
<tr>
<td><b>Summarize when you want.</b> Send a transcript to Codex or Alli manually, or set summaries to run after every call.</td>
<td><b>Gets names and jargon right.</b> Fix a product name or acronym in your transcript to replace it everywhere and save the spelling for next time.</td>
</tr>
<tr>
<td><img src="docs/screenshots/shot-6-performance.png" alt="A one-hour meeting transcribes in 80 seconds on the Neural Engine of a MacBook Air M4"></td>
<td><img src="docs/screenshots/shot-7-korean.png" alt="A Korean meeting transcript with each speaker named"></td>
</tr>
<tr>
<td><b>Fast and local on your Mac.</b> An hour-long meeting transcribes in about 80 seconds, and nothing leaves your machine.</td>
<td><b>한국어 회의도 화자별로 깔끔하게.</b> 한국어와 영어 모두 누가 말했는지 구분해 지정한 폴더에 바로 저장해요.</td>
</tr>
</table>

- **In person, online and hybrid.** Online and hybrid meetings record your microphone and the Mac's
  sound on separate tracks, and hybrid recordings drop the remote side's echo.
- **Play along.** Click a sentence to hear it, rename speakers, and search every transcript.
- **Upload** audio or video recorded elsewhere.
- **Presentation Mode** hides the menu bar while you record.
- **One shortcut.** <kbd>⌥</kbd><kbd>⇧</kbd><kbd>R</kbd> starts and stops a recording from anywhere.
- English and Korean interface.

## Install

1. Download `Tact-v….dmg` from the [latest release](https://github.com/jayl930/tact/releases/latest),
   open it and drag Tact to Applications.
2. Tact is not notarized yet, so macOS blocks the first launch. Open System Settings › Privacy &
   Security and click **Open Anyway**.
3. The setup window downloads the models. After that, Tact lives in the menu bar.
4. macOS asks for the microphone at the first recording. Online and hybrid meetings also need Tact
   enabled in System Settings › Privacy & Security › Screen & System Audio Recording.

Tact needs macOS 15 or later on Apple Silicon. The transcription model takes about 2.3 GB of disk
(0.5 GB for the smaller one), and the Neural Engine encoder 1.8 GB more. Updates arrive through
[Sparkle](https://sparkle-project.org).

## Privacy

- Recordings, transcripts and voice prints stay on your Mac. Tact has no account and no server.
- Tact goes online only to download its models from
  [Hugging Face](https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF) and to check
  for updates.
- Summary plugins are off until you turn one on. A plugin sends the transcript text, never the audio,
  to the service you set up: Codex, Alli or your own API.
- Teaching Tact a voice keeps a voice print, not the audio.

## For developers

Tact transcribes with Cohere Transcribe 2 through
[transcribe2kr.cpp](https://github.com/jayl930/transcribe2kr.cpp) (ggml, Metal, with the encoder on the
Apple Neural Engine) and names speakers with [FluidAudio](https://github.com/FluidInference/FluidAudio).
Attendee names and saved words are passed to the model as hints.

### How it works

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

### Building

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
