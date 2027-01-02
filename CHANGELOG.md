# Changelog

The notes of a version are also what people see when Tact offers the update.

## Unreleased

### Voice typing

- Hold the right ⌥ key in any app, speak and let go: your words are typed at the cursor. It uses your transcription model, on your Mac, and nothing you say is saved.
- Press the key twice to keep talking hands-free, then once more to finish. Esc cancels.
- A small pill at the bottom of the screen moves with your voice, so you see that Tact hears you.
- Without a text field the text is on the clipboard, ready to paste. When it can't be transcribed, Try again uses what you said.
- Turn it on in Settings under Voice typing, where you give Tact the permission to type, pick the key and the language, and can try it. It is off until then. On macOS 27.3 and later the steps for the permission are shown there, because macOS asks for your password.
- Hands-free goes on for as long as you talk, and ends by itself after a minute without speech.
- If the microphone stops while you speak, what you said until then is typed, and the pill says so.
- Text left on the clipboard stays on this Mac, and clipboard managers are told not to store it. If you copy something while your words are being typed, your copy stays.
- Voice typing pauses while System Settings is in front, so that taking its permission away there doesn't freeze the keyboard.
- Voice typing and live captions no longer wait for a long transcription that is running.

### Recording

- Tact asks whether to stop when it still records and the room has gone quiet for ten minutes, or after two hours, unless a meeting is still going on in an app.
- When the Mac slept during a recording, a card says so with Stop, and the time asleep counts as a pause.
- When system audio stops or stays silent, a card and a line under the timer say so until it is back. They show with Ask to record meetings off too.
- ⌥⇧R without the system audio permission says that only your mic is recorded. The first time, the menu bar window opens to tell you, but not in Presentation Mode.
- Pressing Stop while Tact is still starting to record keeps what you said so far.
- With less than 1 GB of free space, a card and a line under the timer say that the recording may stop early.
- A recording that was cut short because Tact quit unexpectedly is under Record the next time you open Tact, with a Transcribe button.
- Record starts within a few seconds even when macOS's system audio service hangs: your mic is recorded right away, and system audio joins once it comes. Stop no longer waits for that service either.
- When the microphone stops or gives no sound, a card and a line under the timer say so, also when Automatic starts without system audio.
- A microphone or system audio that stops during a pause is started again before you resume.
- When a recording can't start or ends by itself, the menu bar window opens and says why. Nothing opens in Presentation Mode.
- If you stop before any sound came in, the card keeps the name, people and settings you picked.
- The name and people you enter after a recording stay with the note even if you don't press ✓. Without an answer, the question goes away after three minutes, and the recording is transcribed when it would have been. In Settings under Recording you can choose 1, 5 or 10 minutes instead.
- With On return, the question is still there when you come back, and what you typed last is kept.
- What the others say right after you press Record is recorded too: system audio no longer waits for your microphone.
- When system audio ends by itself, for example because a display was unplugged, it starts again right away.
- When the disk is full as a recording ends, its length and pauses are kept, and it is saved as soon as there is room.
- The level bars also move with the microphone of a Bluetooth headset.
- After Tact quit unexpectedly, the times of day in a recording that was paused are right.

### Transcription

- On return also starts when the display wakes or you unlock the Mac, not only when the Mac wakes from sleep.
- When a recording can't be transcribed after three tries, a notification says so.
- A recording that can never be transcribed, such as one in an audio format Tact can't read, says so right away instead of after three tries.
- When the disk is full, a finished transcript is kept and saved as soon as there is room, and a notification says so.
- A note says when one side of the conversation is missing because its audio file couldn't be read. Transcribing again never replaces a transcript with one that lacks a side or the speakers you named.
- With the Neural Engine model, transcribing a recording takes about 1.5 GB less memory at its busiest moment.
- A busy Neural Engine no longer makes a transcription fail or start over.
- Stop always keeps the transcript you had, also in the last moment of transcribing again.
- Transcribe says so when it can't be saved, and a damaged library is no longer reported as a full disk.
- When the other side plays through your speakers and you answer right away, talk over them or repeat their words, your words are no longer lost.

### Notes

- Correcting a word in a note updates the search you have open.
- Notes don't play while you record, since the mic would pick it up. Clicking a sentence only moves to it.
- On the page for choosing segments, a voice Tact already knows well says Teach more instead of Learn.
- ⌘Z takes back corrected text, Replace all, changed or split speakers, a renamed note and a removed glossary word.
- The open note stays in a filtered or searched list while you change it, and after a delete the next note in that list opens.
- Files that are only in iCloud no longer hold up Tact. They are updated once they are downloaded.
- The save location menu says when a file was edited outside Tact, and can save a new one.
- When you save a meeting's earlier notes to a folder and quit before Tact is done, the rest are saved the next time you open it.
- A folder on a drive that doesn't respond no longer holds up Tact, and one that is back can be used right away.
- When ⌘Z can't be saved, the note stays as it was and you can undo again.
- A person with many voice samples opens faster.
- Tact stays quick while it saves a long transcript, adds notes to the search index or searches: the list and the open note no longer wait for that.
- Search starts as you type, without a short wait first.
- Looking for a note's file that was moved outside Tact reads only the files that are new or changed since the last look, and a file that came back is found right away.
- Looking through folders with very many files for a note's file is much faster: with 100,000 files it took 7 seconds the first time and 5 after that, and now takes under 2 seconds and 0.1. It never downloads files that are only in iCloud or another cloud service.
- When a drive with a notes folder is connected again, the files Tact couldn't write there are written right away.
- When a folder is chosen again at its new place, it and its notes' files are saved together, and a failure says so instead of leaving half of them.
- Replace all keeps what follows the word: correcting 올가나이즈 to 올거나이즈 no longer turns 올거나이즈님 into 올거나이즈.
- Saving a long transcript with many glossary words, and finding a corrected word elsewhere in it, is much faster.

### Summaries

- An automatic summary that was still being made when you quit Tact is made the next time you open it.
- Your Mac stays awake while a summary is being made. An automatic summary waits for the network, and one that fails because of the connection, a VPN that is off or a locked Keychain is asked for again once that may have changed.
- Transcribing a recording again while its summary is being made gives a summary of the new transcript.
- Switching off or deleting a plugin stops the summaries it was still making, and so does quitting Tact for Codex and Claude Code.
- A plugin that worked stays on when a test fails only because of the connection, a usage limit or the time.
- AI model API is a new plugin: summarize with your own API key for Claude, OpenAI, Gemini, DeepSeek or OpenRouter, or with a server of your own. Choose the service and the model from a list. Each service's key is kept in the Keychain and goes only to that service.
- Ollama is a new plugin, still experimental: a model on this Mac writes the summary and nothing is sent anywhere else. Notes longer than 20 minutes are summarized in parts, and it waits while Tact records or transcribes.
- An Ollama summary makes room the moment you start recording or a transcription starts, and goes on when the Mac is free again.
- While a summary is made in parts, the note says which step it is at.
- A summary that is still being written is no longer stopped by a time limit, however slow the model or long the meeting. Only a model that stops writing is given up.
- A summary that broke off halfway is never saved as if it were whole, and a long Claude Code summary written in more than one go is saved whole.
- A summary that couldn't be saved because the disk was full is kept while Tact is open and saved later, without asking the plugin again.
- Changing a plugin's model while it makes an automatic summary no longer cancels it for good.
- When Tact can't read your key from Keychain, it says so instead of calling the key wrong, and keeps your other keys. API keys are saved once you leave the field, not at every letter.
- Codex and Claude Code summaries start sooner: Tact looks for the program once, not before every summary.

### Live captions

- Live captions open when you start recording. Drag them anywhere on the screen or to another display, and drag an edge to change their size.
- Click the bar beside the captions, or push them past the side of the screen, to fold them into a tab. Click the tab to open them again.
- The captions stay where they are when you switch desktops, and the Dock comes up over them.
- With the Neural Engine model, live captions take about 2 GB less memory while you record. They show about 0.1 seconds later than before.
- When the other side plays through your speakers, their words no longer show for a moment as yours. While you both talk at once, your own line can come up to a second later.
- Live captions begin as soon as the model is ready, go on right away after a problem, and go on with the new model when you change it during a recording.

### Menu bar

- Pressing Esc while you are still composing a Korean, Japanese or Chinese character no longer closes the menu bar window.

### Settings

- Choose your own record shortcut in General. It is ⌥⇧R until you change it.
- Send feedback in About opens a new issue on GitHub.
- Switching to a model that has to be optimized first no longer locks Tact. The current one stays in use until the new one is ready.
- Cancel a model download in Settings. What arrived is removed.
- Model downloads go on by themselves after a short loss of the connection, and keep the Mac awake.
- Locate on the Folders page takes the folder's files along. A folder you add in the intro is where notes are saved from then on.

### Everywhere

- A change that can't be saved says so instead of getting lost, and text you were typing stays.
- Tact opens even when the disk is completely full, and saves what it kept as soon as there is room.
- Clicking a notification about a failed transcription or summary opens that note.
- In the main window too, Esc first ends a Korean syllable you are typing, and only then cancels.
- A Korean syllable you haven't finished typing is kept when you click a button, close a window or quit.
- With macOS's Keyboard navigation on, Space presses the button the keyboard is on.
- In the people search, Return picks the first match that isn't picked yet. Nobody is added to a group twice.

## 1.1.21

### Recording

- You can change the meeting, who is there and its mode, language and folder while you record, on the same cards you start from: swipe to another meeting or to New meeting, type its name, or click the people or a setting. Live captions and Presentation Mode stay as they were at the start.
- A recording that takes only the mic, like one started in In person, keeps its mode until you stop.
- The arrow beside the people hides mode, language and folder, and shows them again. The card stays that way before, during and after a recording.
- When you have picked a saved meeting by the time you stop, or named a new one and added its people, Tact no longer asks which meeting it was.
- Under the people you pick, Other people says how many more came: Auto, None or a number.

### Speakers

- With Auto, people you haven't listed stay apart as Speaker 1, 2 and 3, also in an online meeting with only one person listed. A number or None tells Tact how many voices to expect.

### Notes

- Click a name above the transcript for its menu: change who it is, learn their voice, split combined voices, or show only this person. Everyone else's lines dim while it is open, and when nothing that person said is in sight, the text goes to their nearest line.
- Click the icon or the name left of a line to change who it is, for everything they said or for that segment only.
- Show only this person leaves just their words, and plays only their parts, one after another. The bar shows where they speak. Click × on the name to see everything again, or Show in conversation, next to a line, to see what was said around it.
- Teach voices is now at the top of a note, beside the folder. It lists everyone who spoke: listen to a voice, say whose it is, and learn one voice or all of them. Choose segments lets you pick the parts to learn from.
- Tact learns a person's voice from the clear parts when you name them in a transcript, and takes that back when you pick someone else.
- Teach voices in People is now only for learning from an audio file.
- Transcript and Summary moved up beside the title. The names above the transcript fold away while you read and come back when you scroll up a little.
- The ⋯ menu of a note shows its recording in Finder, to share it or use it again. An online recording has two files: your mic and the Mac's sound.

## 1.1.2

### Recording

- After a new meeting, Tact asks which meeting it was and who was there, on the same card you start from. ✓ transcribes it at once; × keeps it as a new meeting. With Immediately, it waits up to two minutes for an answer. Nothing is asked in Presentation Mode or about a saved meeting.
- ⌥⇧R always records a new meeting, so you can start first and say which one it was afterwards.
- A note that isn't transcribed yet has the same card, to pick the meeting and the people before you transcribe it.

### Speakers

- A person is one speaker, even when Tact heard their voice as two: one name above the transcript, one lane in the player and one in the count.
- With the people of a meeting picked, a voice that says only a few words at a time joins the person it sounds like, unless it may be someone else on the list. Split combined voices, in the speaker's menu, takes them apart again.
- Someone with two voices keeps their name on both when you change the meeting or transcribe again.

### Menu bar

- Click the last recording under Record to open its note. It leaves the menu bar window once the finished note has been open in Tact, or when the next recording starts.

## 1.1.1

### Getting started

- The intro keeps its proportions and grows and shrinks with the window, names every part of the menu bar window, and has a new card about live captions.
- The first setup no longer asks which version of the model to download. Tact picks the best one for your Mac, checks that there is enough free space before it starts, and offers the compact model when there isn't. You can still change it in Settings.

### Menu bar

- The words and icons at the bottom of the menu bar window line up, and On return has a clearer name in Korean: 복귀 후.

## 1.1.0

### Recording

- Live captions: a small tab at the edge of the screen opens what is being said and by whom while you record. They are made on your Mac. Drag the tab up, down or to the other side.
- Automatic is the new usual mode and language: Tact tells an in-person meeting from an online one by what the Mac plays, and Korean from English by what is said. You can still pick one yourself.
- When a meeting starts in Zoom, Google Meet, Teams, Slack and others, a small card asks to record it, and tells you when it is over. Switch it off in Settings, or for one app.
- Each saved meeting is a card in the menu bar window. Swipe, drag or press ← → to go to the next one. Each meeting remembers Presentation Mode and live captions too.

### Notes and transcripts

- Recordings are now listed under Notes, each with its summary and its transcript.
- Play starts at once, long transcripts scroll evenly, and the text follows what is played.
- The lists of people and meetings are easier to search, and the buttons at the top of each page are quieter.
- Summaries with Claude Code, beside Codex, Alli and your own API.

### Getting started

- A new first setup: allow the microphone and system audio while the models download, and read a short intro to each part of Tact. The ? beside Settings opens the intro again.
- Tact is in the Dock too, and a click there opens the window. Hide it in Settings to keep only the menu bar icon.
- Clearer wording in Korean and English, error messages included.
- Smoother motion throughout, and less of it with the Mac's Reduce Motion setting on.

## 1.0.0

The first release.

- A menu bar recorder for in-person, online and hybrid meetings in Korean and English, with a window for your transcripts, meetings, people and folders.
- Cohere Transcribe 2 turns speech into text on your Mac, partly on the Neural Engine: an hour-long meeting takes about 80 seconds. Nothing is uploaded.
- Everything is kept in Tact. Transcripts and summaries can each be saved as Markdown files in a folder too, for a meeting or one at a time.
- Saved meetings keep their attendees, language, folder and file name, so recording is one click.
- Online and hybrid meetings record your microphone and what the Mac plays on separate tracks; hybrid removes the remote side's echo.
- Teach Tact a voice once and it names that person in later transcripts.
- Listen along with a transcript, correct the text, and search every transcript. A corrected word can be replaced across the transcript and kept in the Glossary for later recordings.
- Summaries with Codex, Alli or your own API, by hand or after each meeting. Off until you turn plugins on.
- Transcribe audio or video files recorded elsewhere.
- Presentation Mode hides the menu bar while you record, and ⌥⇧R starts and stops recording.
- A short intro while the models download, and a guide on the website, from Settings and the Help menu.
- In English and Korean.
- Needs macOS 15 and Apple Silicon. The models are downloaded once (about 2.0 GB for the Neural Engine, or 2.3 GB for the GPU).
