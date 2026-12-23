# Contributing

## Layout

- `App/` is a thin app target: status item, popover, main window and wiring. No business logic.
- `Engine/` is the XPC helper (`Kryptic.Tact.Engine`). It is stateless: a job carries file paths and
  voice prints, the helper returns a result. It never opens the database and quits when idle.
- `Packages/TactKit/` holds all logic in one package:
  - `TactEngineKit`: job and result types, `Transcriber`/`Diarizer` protocols, the pure pipeline, the
    XPC contract and client.
  - `TactCore`: GRDB library, queue policy, recording state machine, Markdown rendering, retention.
  - `TactAudio`: microphone and system audio capture, track writers. Must not import `TactCore`.
  - `DesignSystem`: colors, metrics, motion and small shared views.
- `Gallery/` is the motion gallery: a small app that shows every timing and every moving part of
  `DesignSystem` at any speed, with Reduce Motion on or off. It uses `DesignSystem` only and is never
  part of a release.

## Conventions

- Swift 6 language mode with strict concurrency.
- UI-facing services are `@MainActor @Observable` and injected through the SwiftUI environment. Views
  read them directly instead of going through per-view view models; `PopoverModel` only holds what the
  popover is about to record.
- Audio callbacks never touch the main actor or Swift concurrency: copy the buffer and hand it to the
  writer's serial queue.
- The database is the source of truth. Markdown files are rendered exports.
- No force unwraps. Prefer `if let x` / `guard let x`, with `return` on its own line in a guard.
- Unknown speakers are "Speaker N".
- Keep it lean: no speculative options.
- Lint with `swiftlint` (configured in `.swiftlint.yml`).

## Building and testing

```sh
brew install xcodegen cmake
scripts/build-engine.sh                       # Vendor/ and Engine/Resources/, both ignored
xcodegen generate                             # Tact.xcodeproj is generated, never committed
xcodebuild -scheme Tact build
xcodebuild -scheme MotionGallery build        # the motion gallery; run that scheme in Xcode to look at motion
swift test --package-path Packages/TactKit    # unit tests, no microphone or model needed
```

## QA harness

`scripts/qa` runs a separate copy of the app (bundle id `Kryptic.Tact.QA`) against a scratch home
folder, so it never touches your own library:

```sh
scripts/qa/qa.sh app /tmp/tactqa                                              # build TactQA.app
scripts/qa/qa.sh home /tmp/tactqa "$HOME/Library/Application Support/Tact"   # link installed models
scripts/qa/manifest.py /tmp/tactqa/out /tmp/tactqa/set.json clips/*.wav
scripts/qa/qa.sh run /tmp/tactqa /tmp/tactqa/set.json /tmp/tactqa/result.json
scripts/qa/score.py cer /tmp/tactqa/result.json refs.json                     # or: speakers … truth.json
```

`make_joined.py` builds files with known speaker turns from a public set such as Zeroth-Korean.

## Releasing

Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` and add the version's notes to
`CHANGELOG.md` (Sparkle shows them in the update prompt). Then:

```sh
scripts/make-signing-cert.sh   # once per Mac: the "Tact Signing" certificate; back up the folder it prints
scripts/release.sh             # build/release: the disk image and appcast.xml, signed for updates
scripts/release.sh --dry-run   # the same, ad hoc and without the update signature
```

The script uploads nothing. Publish both files as assets of release `v<version>`; the app reads
`appcast.xml` from the latest release. Every release must be signed with the same certificate so macOS
keeps the microphone and screen recording permissions across updates. With a Developer ID certificate in
the keychain the image is also notarized.
