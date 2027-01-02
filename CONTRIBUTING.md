# Contributing

## Layout

- `App/` is a thin app target: status item, popover, main window and wiring. No business logic.
- `Engine/` is the XPC helper (`Kryptic.Tact.Engine`). It is stateless: a job carries file paths and
  voice prints, the helper returns a result. It never opens the database and quits when idle.
  Live text is the one thing that lasts: a session per recording, fed through `LiveTap` and cut into
  pieces by `LivePieceCutter`. `LiveRule` says when it is made; `liveTextOff` in the defaults stops all
  of it, and `capturesLiveText` lets its panel into screenshots. Who says a line comes with it or after
  it, and `LiveNames` in `TactCore` makes the label of it: a name, "Me" or a number that stays theirs.
  Everything that uses the speech model takes a turn in `EngineTurns`: a dictation before captions before a
  part of a transcript, and nothing less urgent begins while a more urgent piece is queued. Nothing of live
  text may ever block or fail the recording or a transcription.
- Voice typing is in `App/Sources/Typing/`: `KeyWatcher` hears the key, `TextPaster` puts the text in, and
  `TypingPanelController` shows the pill. `VoiceTypingController` ties them together, as `TypingFlow` in
  `TactCore` tells it to, and `DictationEngine` gives each dictation its own session of the helper. Its
  settings are in `TypingSettings`. Nothing it hears, and none of the text, is ever saved to disk or written
  to the log. While nobody dictates it is told of modifier keys only, never of what is typed.
  `KeyWatcher` listens on a thread of its own, so a busy main thread never holds up the Mac's keyboard, and
  what a key means is decided by `KeyWatch` in `TactCore`. It has no event tap while System Settings is in
  front: taking the permission away from a tap that keeps events can freeze the keyboard.
- `Packages/TactKit/` holds all logic in one package:
  - `TactEngineKit`: job and result types, `Transcriber`/`Diarizer` protocols, the pure pipeline, the
    XPC contract and client.
  - `TactCore`: GRDB library, queue policy, recording state machine, Markdown rendering, retention.
  - `TactAudio`: microphone and system audio capture, track writers, playback. Must not import `TactCore`.
    `TactAudioObjC` is the one call of it that is made in Objective-C, to catch its exception.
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
- A recording is looked up with `Library.row(_:)`, which reads nothing, or `Library.recording(_:)` when its
  transcript or summary is needed. Never search `library.recordings` for an id.
- A change that can't be saved is kept and saved later, never dropped: the end of a recording and a
  finished transcript by `ProcessingQueue`, a summary by `Summarizer`.
- A wait for something outside Tact that may never answer, like a server, a command-line tool or macOS's
  capture service, ends with a sign of that thing, not with a guess at how long it takes: an answer that
  is still being written is never cut off by a clock.
- No force unwraps. Prefer `if let x` / `guard let x`, with `return` on its own line in a guard.
- Unknown speakers are "Speaker N".
- Keep it lean: no speculative options.
- Lint with `swiftlint` (configured in `.swiftlint.yml`).

## Motion

Every movement is played by its name in `Motion` (`Packages/TactKit/Sources/DesignSystem/Motion`). A name
holds the timing, the curve and what happens with Reduce Motion, so screen code never writes those out.
SwiftLint stops it if it does (the `motion_` rules in `.swiftlint.yml`).

- **Timings** are the rows of one table, `Motion.Timing` in `MotionTiming.swift`: a name, seconds and a
  curve. `Motion.swap`, `Motion.fold` and the rest play them. A name that gives `Animation?` is a
  movement, something that slides, grows or moves: with Reduce Motion it gives none, and what would have
  moved is in its new place at once. A fade or a color is not a movement and always plays. A time that
  is waited out and not played, like how long "Saved" stays, is a row of `Motion.Wait`.
- **Transitions** have names too: `arrival` (the new one fades in, the old one is gone at once) and
  `rowArrival` (the same for a list's rows), `reveal` (something opens in place) and `revealIn` (the
  same, gone at once when it closes), `dissolve` (fades in and out where it is), `trade` (takes the
  place of what a card holds while the card folds: it fades in a moment later, when the other is nearly
  gone), `dropdown`, `menu`, `chipArrival` and `pillPart` (what is in voice typing's pill). `.identity` is
  the only transition written out in screen code.
- **Parts** that move by themselves: `tracksHover`, `PressStyle` and `pressed`, `Highlight` with
  `selectionHost`, `fadesIn`, `PageArrival`, `SlidingText`, `FadingText`, `GrowingBox`, `Spinner`,
  `symbolSwap`, `numberRoll` and `Drawer`, the live text's panel with its tab. One part stops
  movement: a view that is swapped for another and can change as it goes is marked `stillOnceReplaced`,
  or it stays over the new one until its own animation has ended.
- **Hover** has three forms, because an animation only reaches what is inside the view it is put on.
  `tracksHover` is for a view that draws its own hover. `reportsHover(to:)` is for a state that is drawn
  outside the view, like the outline of the box a button sits in. `hoverTint` eases a text's colour and
  nothing else, for a text that must not be animated itself. A state that lights something for another
  reason too, like a chip while its menu is open, is animated where it is drawn, with `Motion.hovering`.
- Code that waits for a movement outside SwiftUI takes the length from `Motion` as well (`foldSeconds`,
  `cycleSeconds`, `menuOutSeconds`), never a number of its own.

To add a movement, add a case to `Motion.Timing` with its line in `spec` (the compiler asks for it) and
a name in `Motion.swift` that says what it is for, add it to `everyTimingPlaysAsItAlwaysDid` in the
tests, and give it a stage in the gallery. To change how something moves, change its row: every place
that plays it follows.

To look at motion, run the `MotionGallery` scheme: every timing and part, from full speed down to a
tenth, with Reduce Motion on or off. The app itself takes the same two as environment values when it is
launched, which is how a build is compared frame by frame: `TACT_MOTION_SPEED=0.25` plays every movement
at a quarter of its speed, and `TACT_REDUCE_MOTION=1` plays the run as with the Mac's Reduce Motion on.

## Building and testing

```sh
brew install xcodegen cmake
scripts/build-engine.sh                       # Vendor/ and Engine/Resources/, both ignored
xcodegen generate                             # Tact.xcodeproj is generated, never committed
xcodebuild -scheme Tact build
xcodebuild -scheme MotionGallery build        # the motion gallery; run that scheme in Xcode to look at motion
swift test --package-path Packages/TactKit    # unit tests, no microphone or model needed
```

Tests run side by side, and on a busy machine one can stand still for twenty seconds. So a test never
expects that something took less than some time, and never sleeps to put two things in order: it waits
for the thing itself, and gets the waits of the code under test handed in (`RecordingSession.Waits`, the
`patience` of `TypingMicrophone`). That something doesn't wait is shown with a wait that never ends,
under `.timeLimit`.

CI builds with an older Swift than a current Xcode, and on macOS 15 too, so a change is only known to
build once CI has built it.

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
