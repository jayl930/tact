<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" alt="Tact icon">
</p>

<h1 align="center">Tact</h1>

<p align="center"><b>Your meetings, by speaker, on your Mac.</b></p>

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

A macOS menu bar app that records in-person, online, and hybrid meetings in Korean and English, and
turns them into speaker-labeled transcripts. Keep them in Tact, or save them as Markdown files in a
folder you choose. Runs locally on your Mac with no account, server, or audio uploads.
[Privacy](#privacy)

## Features

<table>
<tr>
<td width="50%"><img src="docs/screenshots/shot-2-presets.png" alt="A saved meeting in the popover, with its attendees picker open"></td>
<td width="50%"><img src="docs/screenshots/shot-3-speakers.png" alt="A transcript with an unnamed speaker clicked, and a list of people to say who it is"></td>
</tr>
<tr>
<td><b>Meeting presets.</b> Attendees, language, and where to save stay set for recurring calls.</td>
<td><b>Speaker recognition.</b> Label a voice once and Tact identifies that speaker in future meetings.</td>
</tr>
<tr>
<td><img src="docs/screenshots/shot-4-summaries.png" alt="A meeting summary made by Codex, in the main window"></td>
<td><img src="docs/screenshots/shot-5-vocabulary.png" alt="A corrected word in a transcript, with Save and Replace all buttons"></td>
</tr>
<tr>
<td><b>Summaries.</b> Send transcripts to Codex, Claude Code, or Alli manually, or run them automatically after each call.</td>
<td><b>Custom vocabulary.</b> Fix a name or acronym once to replace it across the transcript and save it for future recordings.</td>
</tr>
<tr>
<td><img src="docs/screenshots/shot-6-performance.png" alt="A one-hour meeting transcribes in 80 seconds on the Neural Engine of a MacBook Air M4"></td>
<td><img src="docs/screenshots/shot-7-korean.png" alt="A Korean meeting transcript with each speaker named"></td>
</tr>
<tr>
<td><b>Local transcription.</b> Transcribes an hour-long meeting in about 80 seconds on Apple Silicon.</td>
<td><b>한국어 지원.</b> 한국어와 영어 회의 모두 화자를 구분해 대화를 기록으로 정리해요.</td>
</tr>
</table>

- **In-person, online, and hybrid.** Online and hybrid meetings record your microphone and system
  audio on separate tracks; hybrid mode removes echo from the remote side. Automatic, the default,
  tells in-person from online by what the Mac plays.
- **Playback and search.** Click any sentence to jump to its audio, show and play only what one
  person said, and search across transcripts.
- **Import.** Transcribe audio or video files recorded elsewhere.
- **Presentation Mode.** Hides the menu bar while recording.
- **Global shortcut.** <kbd>⌥</kbd><kbd>⇧</kbd><kbd>R</kbd> starts and stops recording.
- English and Korean UI.

## Install

1. Download `Tact-v….dmg` from the [latest release](https://github.com/jayl930/tact/releases/latest)
   and drag Tact to Applications.
2. Tact is not notarized yet, so macOS blocks the first launch. Open System Settings › Privacy &
   Security and click **Open Anyway**.
3. First launch downloads the models, then Tact runs from the menu bar.
4. macOS prompts for microphone access on your first recording. Online and hybrid meetings also
   require enabling Tact under System Settings › Privacy & Security › Screen & System Audio
   Recording.

Requires macOS 15 or later on Apple Silicon. The transcription model uses about 2.0 GB of disk space
for the Neural Engine version, 2.3 GB for the GPU version, or 0.5 GB for the smaller Nano model.
Updates are delivered via [Sparkle](https://sparkle-project.org).

## Privacy

- Recordings, transcripts, and voice prints stay on your Mac. No account or server is used.
- Network access is only used to download models from
  [Hugging Face](https://huggingface.co/Jayl930/cohere-transcribe-2.0-transcribe2kr-GGUF) and check
  for updates.
- No summary plugin is set up by default. One you add sends transcript text (never audio) to the
  provider you choose (Codex, Claude Code, Alli, an AI model API, or your own API). With Ollama,
  summaries are made on your Mac and nothing is sent.
- Voice recognition stores a voice print, not the original audio.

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
| `Gallery/` | Motion gallery: a small app that plays every timing and moving part, slowed down. Never released |
| `Packages/TactKit/Sources/TactEngineKit` | Job and result types, engine protocols, pure pipeline, XPC client |
| `Packages/TactKit/Sources/TactCore` | Library (GRDB), queue policy, recording state machine, Markdown, retention |
| `Packages/TactKit/Sources/TactAudio` | Microphone and system audio capture, track writers, playback |
| `Packages/TactKit/Sources/DesignSystem` | Colors, motion (timings, transitions, moving parts) and small shared views |
| `scripts/` | Engine build, release packaging, QA harness |

### Building

```sh
brew install xcodegen cmake
scripts/build-engine.sh   # transcribe2kr.cpp xcframework and Silero VAD model, pinned commit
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
