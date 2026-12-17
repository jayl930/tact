# Changelog

The notes of a version are also what people see when Tact offers the update.

## Unreleased

- Tact is now licensed under the Apache License 2.0 (previously MIT). Settings › About shows the new license.
- Replace words is now the Glossary (단어장): a list of words spelled your way. Correct a word in a transcript and a line under the paragraph offers Save "word" and Replace all (N), which fixes the same word, and spellings that sound close, elsewhere in that transcript (hover it to see where). Undo takes back those words only, and keeps a speaker named in the meantime. Saved words are favoured while transcribing (2B model), what they were heard as is replaced in new transcripts, and a summary's plugin gets them as [Glossary] (in the standard prompt of new Codex and Alli plugins). Rewriting a sentence asks nothing. Earlier Replace words rules become glossary words.
- The recommended model can run part of its work on the Neural Engine, so transcribing is faster and the Mac stays much cooler. It is one more download (1.8 GB) in Settings › Transcription model, which goes on by itself if Tact is quit halfway; macOS then needs about a minute to prepare it, and again after an update. Until it is ready, meetings are transcribed as before. A switch beside it goes back to the GPU.
- Transcription is about 10% faster on Apple silicon, with the same transcripts: the engine takes the newest Metal speed-ups of transcribe2.cpp.
- A saved meeting's people can be changed from the popover with the same small people button as a new meeting; the change is kept with the meeting, since people join and leave recurring meetings.
- In the people picker, whoever is picked glides to the front in the order they were picked, so they are easy to find and unpick.
- New plugin: Codex. It summarizes with the Codex you are already signed in to on this Mac, so it needs no API key.
- New plugin: Alli. It summarizes with an app of your Alli project: enter the server address, an API key and the account's email, then pick the app.
- A recording with no speech offers no summary and is never summarized by itself: there is nothing to send.
- When a summary fails, Try again sits on its own line above Open plugin settings and Show the last summary, which ran into each other in a narrow window.
- A Codex plugin whose chosen Codex is gone offers Find by itself, and its location row fits the narrowest window.

- The menu bar popover grows and shrinks smoothly from the top when the people picker opens or closes, instead of its top jumping down and back.
- A tile's dots go round like a circle: after the last option the dot slides off the right and comes back in from the left, instead of running back to the start.
- The Record button is the wave icon alone.
- The popover opens with a short drop and grow from under the menu bar instead of popping in, and hangs just below the menu bar like the system's menus. The people picker fades while the tiles slide over it, and after Stop the popover settles in one motion. The saved-recording line and the silent-mic warning come and go smoothly too.
- The timing word at the bottom of the popover no longer slides sideways when clicked right after the pointer arrives.
- Fixed a crash when VoiceOver or another accessibility app read the popover during a recording.
- The popover's tiles show a small icon (people, globe, folder) instead of a label above the value. The tooltip still names each tile.
- Teach voices is one page: recordings and "From an audio file…" on the left, and one row per voice on the right with listen, its clear parts picked for you (up to six, about 45 seconds) and Learn. Open a row to change the parts, click a name to change who it is, or learn every voice that still needs it at once with Learn all. A voice already learned from a transcript shows Learned when you come back to it.
- Recording with Bluetooth earphones as the microphone no longer switches them between music and call mode about every second, which cut the call's sound with beeps and left the microphone track nearly empty. After a change the microphone carries on with the same engine, and changes that keep coming are left to the watchdog.
- Starting an online recording logs the real reason when macOS refuses system audio, and asks for Screen & System Audio Recording only when that is the reason.
- A paused recording reads Paused in the transcript list too, and the popover words a recording waiting for the Mac the same way the list does.
- A person's page lists their last five transcripts, with All to see every one in Transcripts.
- Language names in lists, headers and closed pop-ups are in the app's language ("Korean" in the English UI); the menu that picks a language keeps each one's own name.
- A summary that fails sends a notification saying which transcript and why.
- After a recording stops, the popover names it with its length instead of "Saved".
- Renaming a meeting, person, group or plugin no longer flashes "Saved ✓": the new name in place says it.
- Teach voices: the page it leaves disappears at once instead of sliding out behind the new one; a voice's detail has the line under its title like every other page; the "who is this" picker opens only when clicked; the how-it-works lines show until a voice has been taught once; Me comes first in the picker.
- A segmented control never shrinks below its titles, so Keep audio no longer runs into its neighbour in a narrow window.
- The file name example under its label shows on up to two lines.
- File > New is named after what it makes on the page showing: New Meeting, New Person, New Group, Add Folder…, Add Plugin…, New Transcript….
- Text fields on a tile (plugin address, headers, text to send, words to replace, upload name, file name pieces) show a focus ring while typing goes into them.
- A speaker chip's tooltip says how long they spoke, which is why the chips are in that order.
- A meeting's attendee picker is as wide as the page, and the header keeps a Close button while it is open. It stays in place while you pick: the faces above it come back when it closes.
- The file name example and a summary's file go to the next line in a narrow window instead of being cut in the middle.
- Every page sits on the same frame: titles in one band at the same height, lists 280 pt wide, one-column pages start at the left, and text comes in six sizes.
- Every button shows when it is pressed.
- Buttons come in five kinds that look the same on every page, with a ring for keyboard focus. Adding is always a + in the list header or a "+ Add" button, never a dashed outline.
- Segmented choices slide to the one you pick.
- Every menu in the window looks the same, fades in, opens upward when there is no room below, and VoiceOver can reach its items.
- Things move the same way everywhere: pages fade in as you switch, the picked row's highlight slides to the next one, a new detail fades in, Teach voices slides in from the side, and delete questions, new rows and removed rows open and close in place. Menus and the popover fade in and out, and hover always takes the same short moment. With Reduce Motion on, things only fade.
- Change name on a person, group or meeting keeps its field open when pressed with VoiceOver; it used to close at once.
- A deleted person, group, meeting or transcript hands its place to the one below it.
- While a transcript plays, the text only scrolls when the sentence leaves the middle of the view.
- A recording or upload without a meeting or a typed name is called after its day and time of day, like "12월 11일 오전 회의", instead of "Meeting" or the audio file's name.
- Start and end times show everywhere a transcript is listed: list rows read "11:05~11:40 · 35 min", the transcript's header and the Markdown file's first line show the same range, so two meetings of one morning are easy to tell apart. The length stays the time recorded, without pauses.
- File names are made of pieces you pick: date, weekday, start, end, start~end, meeting name, language, mode and number of attendees, plus your own words. Each meeting has its own on the Meetings page; Settings › Recording has the one for recordings without a meeting. A preview shows the name it will give. Times are written 1105, since a file name can't hold ":". The standard name stays "date meeting name".
- Transcripts: the filter is a button beside the search, and its chips take a line only while a filter is set. The speakers above the text stay on one line, with "+2" for the rest, so a speaker's menu no longer covers a second row.
- Transcripts: deleting one asks in place, like everywhere else, instead of in a sheet. ⋯ has Copy text and Open Markdown file.
- Player: one plain bar instead of a stripe of speaker colors. The button at its end opens a thin lane for each speaker above it, most talk first with their minutes, the one speaking lit; click a lane to play from there. Tact remembers whether the lanes are open. Past five speakers, the rest share one lane.
- Settings: every control in a row is the same height. Clean up voice is one switch, used for in-person and hybrid meetings. System audio shows "Allowed ✓" once allowed, which opens System Settings. The record shortcut reads as text, not as a button.
- Settings: a downloaded model that isn't in use can be deleted from its ⋯, asked in place, and shows the space it frees, with the Neural Engine part it has. "Recommended" sits beside the size instead of a note under each model.
- Popover: Presentation Mode names itself while on and under the pointer. A saved meeting with nobody in it reads "No attendees" and opens that meeting on the Meetings page, instead of an "Anyone" that did nothing. The meeting name no longer takes the cursor as soon as the popover opens.
- Popover: a tile changed for this recording only shows a small dot after its label, and its tooltip says the meeting keeps its own setting.
- Popover: the first Record asks about the mic in the popover first. Once macOS allows it, recording starts and the popover comes back to show it.
- Keyboard: in the main window ↑ ↓ go through the list, Return changes the name of the one picked, ⌘⌫ asks to delete it, and in a transcript Space plays or pauses and ← → skip 5 seconds. None of these act while you type in a field. ⌘F goes to the search, ⌘N makes a new person, group, meeting or folder for the page, ⌘O opens a file to transcribe, and ⌘1–⌘5 switch pages.
- Menu bar: File has New and Upload File…, View has the five pages, Edit has Search, and a Playback menu plays, pauses and skips.
- Pages use the whole window: rows, lines and their values reach the right edge, under the header's buttons, instead of stopping 640 pt in and leaving the right side empty.
- File name is one row like Mode, Language and Save to: the name it will make, then a menu of four common forms with what each reads. "Make your own…" opens the pieces under the row, with a + Piece menu instead of nine chips always showing. Settings › Recording works the same way.
- Folders, Settings and Upload are a list and a detail, like Transcripts, Meetings and People. Folders: pick a folder to see where it is, the meetings that save to it and its latest transcripts, with Show in Finder and Remove from list at the top. Settings: General, Recording, Replace words, Transcription model and About each have their own page. Upload: recent uploads on the left; the file, its meeting, attendees, language and Save to on the right, as the same rows as a meeting's settings. ↑ ↓ go through the folders and the parts of Settings.
- Pages remember where you were: the picked transcript, meeting, person or group, the People or Groups tab, what you searched for, and how far Teach voices got are all still there when you come back.
- New person, group and meeting start as a row at the top of the list with the name field ready. Return makes it; Esc or an empty name leaves nothing behind, so nothing is added and no count goes up until it has a name. A name someone already has is refused in the row.
- Upload: the last three files transcribed show under the drop area and open their transcripts. Choose a file says what it is for and opens where the last one came from.
- Folders: removing a folder that still has transcripts waiting asks in place under its row, like every other delete, instead of in a sheet. The note about removing no longer shows twice.
- Teach voices: each part shows two lines of text and opens in full while it plays; why a part starts unticked sits under its time, in the warning color.
- People and groups: groups have their own icon in the list, the header and a person's group chips. A group with no members yet, or with room for more, adds people from the same grid of faces as the popover, and it stays open to add several.
- People: a voice sample shows the meeting it came from, its date and its length in minutes. The note under the samples only shows when there are none yet, and the People and Groups switch no longer repeats the counts from the sidebar.
- With no groups yet, "No groups yet" shows once, in the detail, instead of in the narrow list.
- Meetings: attendees show as faces with names, and "+ Add" opens the same People and Groups grid as the popover. Mode, language and save folder are "Recording settings" rows that open a menu, like Settings, instead of tiles that looked like the popover's. The made-up file name syntax and the help sentences are gone; the file name shows as it will be saved.
- Meetings: a search field over the list, a round color dot like Favorites, and rows that read "In person · Korean · 5 people". The drag grip shows only under the pointer.
- With no meetings yet, the page shows one note and the + in its header, not two "New meeting" buttons.
- People, groups and meetings: Change name and Delete sit next to the name, and Delete asks right there.
  Clicking a name no longer starts renaming it.
- Teach voices: pick who a voice is right in the list, from the same grid of people as the popover.
- Transcripts: the sentence being played is highlighted evenly, and play and edit sit on the speaker's line.
- First-run setup lets you choose the app language.
- Upload, meetings and folders: a clear message for a file Tact can't read, a New meeting button when there are none, and Locate… for a folder that moved.
- Popover: before setup it only shows what's missing and the download progress; after Stop it shows the saved recording and how its transcript is coming.
- Plugins, which are off until you turn them on: Settings › Plugins has a Use plugins switch. While it is off, Tact shows nothing about plugins or summaries. Turned on, a Plugins page shows in the sidebar under Folders, where a connection to a service that writes summaries can be added, named and deleted.
- An API connection plugin can be set up: its address, its headers, the text it sends (with values such as the title, attendees and transcript put in), the JSON that text goes into, and where the summary is in the answer. Header values, such as an API key, are kept in the Mac's Keychain. A plugin has to pass a test before it can be switched on: the test sends a made-up sample meeting, never a real one, and has to get a summary back. Changing its address, headers, JSON or keys means testing it again. Tact sends only to https addresses (or to this Mac) and does not follow a redirect to another server.
- Summaries: with a plugin that passed its test and is on, a transcript has two sides, Transcript and Summary. Summary says what will be sent to which server before anything is sent, then Summarize sends it; the summary shows in the app, can be copied and made again, and is saved as its own Markdown file, "<transcript's file name> summary.md", that follows the transcript's title and speaker names. Settings › Plugins picks the plugin and the folder for summaries: beside the transcript, or any folder from Folders. Without such a plugin nothing about summaries shows.
- Automatic summaries: each meeting has a Summary section (shown once a plugin is ready) that says how its recordings are summarized: by hand, right away, or when ready, which waits until the recording has a title, its speakers have names, or both. It also picks the plugin and the folder for that meeting. Settings › Plugins has the same choice for recordings without a meeting; it starts as by hand. While a recording waits, its Summary side lists what is missing, with "Summarize now" and "Turn off automatic summary". Tact asks once per recording, never for recordings made before the rule was set, and a meeting's own plugin that is off is never replaced by another one.
- View lists Plugins with ⌘6 while plugins are on, as the sidebar does.
- Two meetings can't share a name any more, as two people can't: their transcripts would get the same file name. New and renamed meetings say so in place.
- A plugin test that waits can be stopped, with Stop test or Esc.
- Transcripts: titles and people match as you type, without a beat of delay; the text inside transcripts follows a moment later. The search has a × to clear it, Esc empties it before leaving the field, and "No matching transcripts" shows in the list instead of the empty detail.
- Esc answers "Cancel" to every delete question asked in place.
- ⋯ menus open aligned to the right edge of their button instead of running into the window's edge.
- Make again ticks the plugin that wrote the summary shown.
- VoiceOver no longer reads the logo's file name or "selected" for the test's check mark.
- Pages fade in without rising, so the header stays put when you switch tabs.
- The sidebar highlight slides only to a row nearby; picking one far away moves it at once.
- A picked row's title turns bold at once instead of fading between two weights, which split its words for a moment.
- Changing a name: the field is 32 pt and the name stays exactly where it was. A name another meeting or person has keeps the field open with what you typed.
- People: Teach voices is a 28 pt button like the others; voice samples are 36 pt rows.
- Meetings: a new meeting is named at the end of the list, where it will be, and the picked meeting stops standing out meanwhile.
- Groups: the number of people sits beside the group's name.
- Summaries: a failed summary says the last one is kept, with "Show the last summary".
- Settings › About links Tact's source code and its MIT license.
- Edit no longer shows macOS's Start Dictation.
- Summaries: while one is made, the time so far shows under the bar and its transcript's row reads "Summarizing". The plugin menu shows each plugin's server beside its name and ends with Plugin settings….
- Transcript rows are 48 pt, like every two-line row.
- Popover: the level bars move with what the mic and system audio actually hear, and stay low and still in silence, so a muted mic shows at a glance.
- A meeting's Summary settings that follow Settings say so in the value, "Same as Settings · Alli", matching the ticked row.
- A plugin whose server answers with an error shows what the server said under "Show the answer", like the other failures.

## 1.0.0

The first release.

- A menu bar recorder with a window for your transcripts, meetings, people and folders.
- Cohere Transcribe 2 turns speech into text on your Mac. Nothing is uploaded.
- Saved meetings keep their people, language and folder, so recording is one click.
- Hybrid meetings: your microphone and what the Mac plays are recorded on separate tracks.
- Teach Tact a voice once and it names that person in later transcripts.
- Listen to a recording along with its transcript, correct the text, and search every transcript.
- Presentation Mode hides the menu bar while you record.
- In English and Korean.
- Needs macOS 15 and Apple Silicon. The models are downloaded once (0.5 or 2.3 GB).
