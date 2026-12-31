# Changelog

All notable changes to TaskBar are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- **Task board.** The expand button beside the new task field (<kbd>⌘</kbd><kbd>B</kbd>, or **Task Board**
  in the menu bar icon's right-click menu) opens the tasks in a resizable window as three columns: To Do,
  Doing and Done. Drag cards between them, tick or add subtasks on the card, edit status, priority, date,
  subtasks and notes beside the columns, filter by words, and open any task's subtasks as a board of their own.
- A task can now be **in progress**, set from the board or a row's menu; the list marks it "Doing".

## [0.3.0] - 2026-11-28

### Added

- **Meetings** tab and meeting assistant (macOS 26). A recording captures the microphone ("Me") and the
  Mac's audio output ("Them") and transcribes both on this Mac with the system speech model, in
  Brazilian Portuguese or US English. A meeting never writes audio to disk.
- **The meeting panel**, a second floating window for use during a call: the assistant's answer with
  history, **Answer**, **Say next**, **Screen** and **Catch up** buttons, a question field, a live
  transcript strip, a compact two-row strip, and a text size setting. It appears whenever a recording
  starts, wherever it was started from, and never takes keyboard focus unless asked to.
- **The assistant** is the user's own `claude` CLI, kept running for the meeting through their Claude
  Code login. It can read files in the meeting folder (and search the web only when a preset allows
  it) and cannot run commands or write files. A missing or signed-out Claude never stops the recording.
- **Two models.** Live answers use Claude Haiku 5.5 by default and the summary and the questions asked
  after the meeting use Claude Sonnet 5.5, each its own row in Settings › Meetings. On a warm process a
  plain answer took a median 0.9 s against 1.7 s (first word at 0.6 and 0.8 s), eight runs each. The
  summary resumes the same Claude session under its own `--model`, so a meeting still has one session.
  A meeting, a preset and the panel's `…` menu pick the model for live answers; the lists offer the
  Latest aliases, the Fable, Opus, Sonnet and Haiku families, Claude Code's default, and any name typed
  in. The single default earlier builds stored becomes the summary model, and `meeting.json` records
  both (`agent.model` and `agent.summaryModel`).
- **Short answers, and a say in their shape.** The assistant now leads with the answer itself, in one or
  two natural sentences, in the language of the call, with no preamble, and adds one supporting point
  only when the answer would be wrong without it. **Say next** gives one option. **Answer** takes the
  newest open question or request from the other side, never an older one while a newer is open, and its
  card quotes the end of what they said, where the question is, instead of the beginning. A preset's new
  **Answer style** (and a field in **Setup…**), sent as its own `<answer_style>` element, overrides that:
  "three short bullets", "more formal". Recaps, action items, the follow-up email and the summary keep
  their own shapes. **Say next** and a typed question show their first word in 0.6 to 0.8 s, and
  **Answer** in about 3.4 s, because the model reasons first. Thinking cannot be switched off on the 5.5
  models: the flags tried (see `ClaudeSessionArguments`), the CLI's `--thinking disabled` among them
  (three runs each on Haiku 5.5), made no difference, so nothing was changed.
- **English terms inside Portuguese.** The recogniser listens for one language per source and writes the
  English terms developers say mid-sentence as Portuguese words that sound like them. Contextual strings
  for `SpeechAnalyzer` changed nothing in the transcript on macOS 26.7 (eight test sentences, made-up
  names, both languages), so none are sent. The assistant is told to read such terms as the technical
  term the topic calls for, using the glossary, and the summary writes them in their English form. On
  six mangled sentences Claude Haiku 5.5 resolved 25 of 31 terms against 20 without that instruction,
  and Claude Sonnet 5.5 25 of 31. The instructions then gained real examples of how the recogniser
  writes such terms ("viatura e flag" for feature flag, "voo dema" for roadmap, "paô" for payload), a
  list of terms to expect, and the rule that what the user is told to say keeps the English term. A
  separate measurement with the real CLI on 25 mangled terms: about 15 understood before and about 21
  after, three runs each; "hotfix" and "backend" were still missed. A second recogniser in English was
  measured and not built: it fixed one term of the misses.
- **Continue in a new meeting.** A finished meeting prepares the next one with "(continued)" in the
  title, the same preset, language, other side and models, and a removable chip; **Setup…** has a
  **Continues from** menu. The earlier summary and transcript are copied into the new meeting's
  `context/` (`previous-summary.md`, `previous-transcript.md`, and `earlier-summary.md` one level
  further back), the opening message carries the earlier summary, and both pages show the link. The
  earlier meeting is never written to.
- **Leaving a wait**: **Cancel** while a recording is getting ready, and **Skip summary** while the
  summary is being written, which keeps the meeting as it was saved.
- **Summary**, written in the background once a recording stops: decisions, action items with owners and dates, open questions,
  risks and next steps, written in the meeting's language or the one chosen in Settings, and as long as
  the meeting calls for (about one line per two minutes of conversation; on a 5-minute test meeting 903
  words became 672 and 15.3 s became 11.8 s, one run each, with every decision and action item kept).
  The meeting's date carries the weekday, so "next Friday" can be resolved. **Summarize now** covers an
  interrupted meeting; **Regenerate summary** rewrites one.
- **Meeting folders** in `~/TaskBar Meetings/` (configurable): `transcript.md`, `summary.md`,
  `assistant.md`, screenshots, attached files and screen recordings, with a `CLAUDE.md` and an
  `Open in Claude Code.command` launcher. **Open in Claude Code** continues the meeting's session; **Delete** moves the folder to the
  Trash and removes the Claude session.
- **After a meeting**: history with search, a detail view with Summary, Transcript and Q&A, questions
  asked afterwards through the same session, action items added to Tasks as one parent task with
  children, and the summary saved as a note. Search (⌘F) now covers meetings.
- **Presets** with instructions, an answer style, a glossary, your name and role, a default language, the
  other side's name, a live model, files and an opt-in web search, plus per-meeting setup of the other
  party, context, answer style and files.
- **Starting a recording**: ⌃⌥M and Return, the Meetings tab, the menu bar icon's right-click menu, a
  **Record** button beside **Join**, or a shortcut of your own. `taskbar://meeting` opens the Ready card
  and never starts a recording.
- **Shortcuts**: ⌃⌥M always; ⌃⌥A, ⌃⌥W, ⌃⌥S, ⌃⌥Z, ⌃⌥Q and ⌃⌥C (Answer, Say next, Screen, Catch up,
  Question, Copy the last answer) registered only while a recording runs; no default for start or stop,
  pause or resume, moving the panel, previous and next answer, and transcribing the microphone or not.
  Settings › Shortcuts groups them as "Always on" and "Only while recording".
- **Screen sharing awareness**: the panel says which display it is on and when a share would include it,
  can move to another display, and has a check that captures the display with and without the panel.
  The app does not claim the panel is hidden from a share, because macOS no longer lets an app do that.
  Screen Recording is requested only by **Allow** on the Ready card and by that check, never by
  pressing **Screen** during a call.
- **Preflight and sound check** on the Ready card (microphone, the Mac's audio, Screen Recording, speech
  model, Claude Code and whether it is signed in), a one-time hint to use headphones with speakers, and an echo filter that keeps the other side's
  words out of "Me".
- The menu bar icon becomes a waveform while recording, with a green dot for a summary you have not
  seen (or a meeting found interrupted at launch), a blue one for an answer that arrived while the panel
  was away, and an optional timer. A recording strip replaces the next-event strip on every tab. Sleep pauses
  a recording and wake resumes it; quitting during one asks whether to stop and save it.
- **Ask**: ask Claude about this Mac. Answers are based on a live snapshot (CPU, memory, processes,
  ports, containers, devices and drives). Proposed actions (quit, force quit, stop a container, open a
  web address) appear as buttons that run only after confirmation. The conversation is in memory only.
- `scripts/setup-signing.sh` creates a local self-signed identity in its own keychain so macOS keeps
  privacy permissions across rebuilds; `scripts/build.sh` uses it once it exists.
- `make check`: warnings as errors, the tests and the assembled bundle, the same steps as CI.
- Self-test commands `--ask`, `--meeting-ask`, `--meeting-summarize`, `--meeting-doctor`,
  `--meeting-transcribe`, `--meeting-render`, `--meeting-simulate`, `--system-audio-check`,
  `--mic-check`, `--meeting-record`, `--screen-capture-check` and `--share-check`. The ones that capture
  audio or the screen run through `open -W -n TaskBar.app --args ...`. `--meeting-ask` can send the
  opening context first (`--instructions`, `--answer-style`, `--glossary`, `--other-party`,
  `--context-file`) and `--dry-run --show-prompt` prints the system prompt. `--meeting-simulate` takes
  `--model`, `--summary-model`, `--skip-summary-after` and `--continue <meeting folder>`, and its
  `--ask-at` steps can ask, switch the model, pause and resume, and `--then-me` runs two meetings
  through the app's own view model, starting the second the moment the first is stopped. `--accurate`
  on `--meeting-transcribe` asks for the recogniser's slower mode, `--trace` prints, once a second, how
  many turns the assistant would be sent and how many segments the echo filter still holds back, and
  `--transcribe-confidence` prints the mean confidence of a transcription, to compare one file in two
  languages.

#### Usability pass

- **The compact strip can show an answer.** Two rows: the four keys with their names and letters, both
  meters with a microphone and a speaker beside them, **PT | EN**, the share glyph, `…`, expand and
  hide; under them the answer across the full width at the panel text size, up to three lines, with
  copy and previous and next. It is wider than the full panel (the row does not fit in 400 pt), grows
  for a notice or the question field, and typing a question no longer changes the size that is
  remembered. The question field has a camera toggle and ⌥Return sends a screenshot.
- **Nothing to perceive while the panel is hidden, nothing in front of a shared screen**: a blue dot on
  the menu bar icon when an answer arrives while the panel is away. Stop is in the `…` menu, **Mic
  off** says in words that the microphone is not being transcribed, and a key pressed twice with
  nothing new said does not restart the answer. **Answer** quotes the question it took. **Catch up**
  recaps five minutes; the whole meeting is in the menu.
- **Honest first run**: only the microphone is amber on the Ready card; the rest is grey information.
  A Screen row with **Allow**, Claude's sign-in read from `claude auth status`, the speech model
  downloaded the first time the tab or the card is seen, and the step a recording that is getting ready
  is on ("Downloading the Portuguese speech model… 42%"). "Waiting for the other side…" until the
  microphone has spoken and a minute of the Mac's audio has arrived silent, then the amber notice with
  **Sound check**. Notices
  name the source ("Mac audio: …") and offer **Try again** or **Restart microphone**; the not-signed-in
  notice has **Copy command** and **Retry**. A short test recording that was heard is kept.
- **The summary is a background job.** Stop saves the meeting and goes to the closing card, which can
  always be closed; the next recording can start at once. "Writing the summary…" with seconds and
  **Skip summary** appears on the card, the row and the page. Checked with `--meeting-simulate
  --then-me`: the second meeting started from the Done state while the first summary was being
  written, and both ended with a summary of their own.
- **After the call**: search covers summaries and transcripts, with the matching line under the row;
  the action items are a list with owners, dates in your region's format and links to the moment of the
  call (as is any `[12:34]`); chips for the follow-up email, commitments and open questions; **Copy
  resume command** beside **Open in Claude Code**; **Rename the other side…**; a meeting the last run
  left recording is found at launch, shown first and summarizable.
- **A wrong language is noticed.** The recogniser's confidence separates Portuguese read with the
  English model (0.16 and 0.26, against 0.89 and 0.96 in Portuguese) clearly, and English read with the
  Portuguese model (0.76 and 0.80, against 0.90 and 0.96) not. So only the English model is watched,
  and after 20 s of speech under 0.5 the panel offers to switch to Portuguese. Switching shows the new
  language only once the recorder has it, and tells the assistant.
- **Quiet during a call**: no agent notifications, and calendar reminders arrive in Notification Center
  without a banner or a sound, while a meeting is live.

#### Review pass

- **A quiet Mac is not a broken capture.** macOS delivers system audio to an app only while something
  plays, so on a quiet Mac nothing arrives and that is normal. "Nothing is coming from this Mac's audio"
  now needs a minute of Mac audio that was delivered and silent (what a blocked capture does), not a
  minute on the clock, so recording before a call, or talking to someone in the room, no longer raises
  it. The sound check works on a quiet Mac and with the output muted.
- **A second click on Restart microphone or Try again** no longer leaves a recording whose microphone is
  never transcribed and a Stop that waits for ever; the button says "Restarting…" meanwhile, and Stop,
  Pause and a restart give up on a source that does not end within 15 seconds. After restarting the
  Mac's audio, your side is held back for the echo filter again.
- **The summary is written at medium effort**: 28 s to the first word and about 3,500 tokens on a
  4.5-minute meeting, against 45 s and about 9,600 at the CLI's default, with the same six sections.
- **Renaming the other side** says when it could not (while a summary is being written), and the next
  summary or question tells the assistant the new name. A question asked after the meeting no longer
  undoes a rename, or the task a summary was added to, while the answer streamed.
- **Nothing writes over a finished summary**: a session that has ended no longer saves its own copy of
  the meeting, and the Meetings tab only reads the folder, so a summary being written is not touched.
  Meetings recovered or rebuilt after a crash count words the way a recording does, without the echo.
- The blue dot for an unseen answer ends with the meeting, the closing card says the summary is being
  written from the moment of Stop, and reminders are loud again when the app quits during a meeting.
- **The meeting's Claude session is put back** from the copy in its folder when Claude Code has removed
  it, before Summarize now, Regenerate and questions, and by the `Open in Claude Code.command` launcher.
- **The panel after a meeting.** Hiding the closing card (the shortcut, or Esc) closes it, so the
  shortcut leads back to the Ready card instead of to yesterday's meeting.
- **A long sleep no longer resumes the recording by itself.** After more than ten minutes asleep the
  meeting stays paused and says so, with Resume and Stop; a short sleep resumes as before.
- **The compact strip** grows to six lines for a long answer and shows a chevron when there is more,
  names anything that is not an Answer, keeps its width after the closing card, and its toast stays
  inside it. In compact mode the share check and "Other…" open the full panel. A new answer closes the
  open transcript. "Mic off" is "Not transcribing me".
- **Search** opens a transcript match at that moment, Return opens the first result, and searching 300
  meetings takes about 0.25 s where it took 4.7 s; a new keystroke cancels the scan before it. The
  history list and the Q&A screenshots are laid out lazily.
- **Starting**: every way of starting picks the calendar event that is on or starts within five
  minutes, from the calendar as it is now and not as it was when the popover was last open, and shows
  the panel when getting ready takes more than a second.
- Text that carries information is no longer drawn in the faintest colour, and amber text is darker in
  light mode. Every answer in Q&A has Copy; the detail header's copy button copies the summary; deleting
  a preset asks first. "Other party" is "Other side", and the model settings are "Live model" and
  "Summary and follow-up model".
- Failures during a call are one plain line ("No input device was found. Is a microphone
  connected?") and the system's own text goes to the log. The meetings index is written off the main
  thread. `--meeting-ask --context-file` sends what the app sends, and `--meeting-transcribe` takes
  `--at <s>:restart-me[=n]` and `restart-them[=n]`.
- **What you said reaches the assistant in about five seconds.** The echo filter held a "Me" line back
  until "Them" had a final result, so while the other side listened in silence your last words did not
  reach **Say next** or **Answer** until they spoke again (28 s in a test). A line of yours is now
  released about five seconds after it ends (the filter's three seconds and two more for the first
  words of a new phrase to show), and is still held back whenever the other side has unfinished words,
  so the speaker echo stays hidden.
- **The assistant knows what time it is, and what it could not hear.** Every request carries the meeting
  time, so **Catch up** after a silence counts the last five minutes from now and not from the last
  line, and the next request says when your microphone stopped being transcribed or the meeting was
  paused, which a transcript cannot show.
- **The panel says what a screen recording keeps doing.** While one runs, the tooltips of the "Not
  transcribing me" badge and of the microphone meter add that it still records the microphone if its
  switch is on; while the meeting is paused the panel and the strip say the screen recording is still
  running; and the Ready card's microphone row explains that TaskBar listens even when the call app has
  you muted. The Settings caption for the meetings folder says that screen recordings made during a
  meeting are saved there too.

#### Screen recording

- **Screen recording** (macOS 15). Record a display, a window or an area you drag, with the Mac's audio
  and your microphone, on its own or during a meeting. It starts from ⌃⌥R (**Record or stop the screen**
  in Settings › Shortcuts, under "Always on", configurable and clearable), **Record Screen…** in the menu
  bar icon's right-click menu, a **Record the screen** card on the Meetings tab, **Record the Screen…** in
  the meeting panel's `…` menu, and `taskbar://record-screen`. Every one of them only opens the picker,
  so nothing records until the person has chosen in it, and the link does nothing while a recording is
  under way or a meeting is being prepared, recorded or paused. A start can be given up (see below).
- **The picker.** A full-screen overlay on every display, modelled on macOS's screenshot tool, that takes
  the mouse and keyboard without making TaskBar the frontmost app, with a small bar above the Dock:
  **Display | Window | Region**, the microphone and Mac audio switches, **Record** and close. Esc
  cancels, Return records, 1, 2 and 3 pick the mode, Tab cycles it, M and S switch the two sounds, the
  arrow keys move a region by a point (ten with Shift). A region keeps eight handles and its size in
  points until it is recorded, nothing starts when the mouse is released, and one under about 48 points a
  side is dropped. Window mode outlines the window whole even where another covers it and says that the
  recording carries that app's sound. It opens on the mode and region used last, with both switches as
  they were left (on the first time), and closes by itself when the displays or the Space change.
- **Nothing on screen while it records.** The picker is gone and a second menu bar icon appears beside
  TaskBar's: a monochrome `stop.circle` template that the menu bar draws in its own colour, never red
  and never a coloured dot. A click on it stops the recording (its tooltip says so), it shows a disabled
  `ellipsis.circle` while the file is finished, and it is not in the menu bar the rest of the time. It
  is separate because TaskBar's own icon keeps opening the popover and showing the meeting. A strip on
  every tab (and a small mark in the meeting's strip) and the Meetings tab card say what is recorded,
  for how long, with **Stop**; the right-click menu says **Stop Screen Recording, 2:14**. When the menu
  bar has no room for the stop icon (a crowded bar, the notch), TaskBar looks once after it is made
  (and again if it was not on a screen), and if it is out of sight TaskBar's own icon carries a small
  monochrome `record.circle` mark beside its symbol for as long as the recording runs.
- **One regular `.mp4`.** H.264, or HEVC, with the index first and one AAC track in which the Mac's audio
  and the microphone are mixed on one 48 kHz timeline, because browsers and chat apps play only the first
  track. The mixer places each source's buffers by their timestamps and drains four times a second, so a
  quiet Mac still gets a full-length track. Measured with `--screen-record --pattern`, the sound lands
  about 10 ms after the picture with no drift over 60 s. A window recording carries only the sound of
  the app that owns the window (a ScreenCaptureKit rule); a display or region recording carries
  everything the Mac plays except TaskBar's own sounds. A window resized mid-recording keeps the size
  chosen at the start, scaled to fit with black where the shape differs.
- **Crash-safe.** The video is written as a fragmented QuickTime movie, `<name>.recording.mov`, beside
  the destination and converted to the `.mp4` without re-encoding when the recording stops. A crash or
  a power cut keeps what was recorded up to about a second or two before, and TaskBar finishes the file
  at its next launch, in the recordings folder and in the folders of meetings, and says so once.
  Recovery only touches partial recordings of its own: a file it cannot read, or that is not fragmented,
  is left alone, and nothing is deleted unless it is TaskBar's and empty.
- **A quiet voice is raised, and the speaker echo is not.** The microphone is levelled in the mixer: up
  to 12 dB toward about -22 dBFS, and only while the Mac's audio is quiet, which is when what the
  microphone hears can only be the person. It learns from sustained speech in quiet stretches, never
  attenuates, leaves a voice that is already loud alone, gives less in a noisy room, and drops to no
  boost within about 30 ms of the Mac's audio becoming active, so the echo of a call from the speakers
  is never raised with the voice. The mixed track is also kept under 0.97 of full scale, so decoding
  the AAC cannot clip. It is on and has no setting. Measured with a played file standing in for a
  voice: about +8 dB on a quiet voice, the call's echo unchanged within 1 dB; the cost is that the
  room's noise between words is raised too, held at or below -48 dBFS. No real voice has been measured
  yet.
- **What a recording lacks is said.** After a recording, "Your microphone stopped sending sound for about
  N during the recording, so your voice is missing there." (the stops add up to five seconds or more;
  under three seconds is a late buffer), "Your voice was very quiet in this recording even after
  boosting it. Check Input volume in System Settings > Sound." (at least three seconds of speech that
  wanted more than the leveler may add and ended under about -32 dBFS), and, for a window, "No sound
  from this app reached the recording." A display or region with no sound from the Mac says nothing,
  because that is a quiet Mac.
- **Keyframes** are at most 30 s of picture time apart, and at least every ten seconds' worth of
  frames, so with motion they stay every ten seconds. Offline, with the writer's settings on a page of
  code, a still screen went from 3.4 to 1.2 MB a minute. Live on this Mac that saving could not be
  reproduced, because ScreenCaptureKit kept sending full-rate frames for what was on screen. So the
  claim is a smaller file on a truly still screen and an unchanged one with motion, with no number.
- **15 frames a second.** Measured live against 30 on a moving test window: about 35% fewer bytes and
  12 to 15% less CPU in TaskBar.
- **Held out of App Nap while it records.** A recording has no window, so the app holds a user-initiated
  activity from a successful start to every way out of it. It does not keep the display or the Mac
  awake.
- **Free space is read the way Finder shows it**, with what macOS can free for you counted, for the
  check before a start and the one every ten seconds, so a nearly full disk does not stop a long
  recording while Finder shows room.
- **It ends cleanly, and says why.** What was recorded is saved when the window is closed, the display
  is disconnected, the disk is nearly full (no start under 2 GB free; a stop when free space falls below
  1 GB plus the file's size so far, since finishing writes a second copy), macOS's own recording control
  stops it, the Mac goes to sleep (nothing restarts on wake; it says "The Mac went to sleep, so the
  recording stopped. What was recorded is saved." and does not open Finder, and during a meeting the
  panel says "The screen recording stopped when the Mac slept.") or TaskBar quits (the file is finished
  first, for up to eight seconds, without a question). A recording that ended by itself, or without a
  sound that was asked for, says so with a banner, held back while a meeting is live, and with a line
  under its row. A Stop gives ScreenCaptureKit 20 seconds and the file 60 to close, and a file that
  could not be closed in time is finished at the next launch and says so.
- **A start can be given up.** While a recording is starting, which can wait on a permission prompt, the
  shortcut, **Cancel Screen Recording** in the right-click menu and in the meeting panel's `…` menu, and
  a **Cancel** button on the Meetings tab's "Starting the recording…" card all give it up, and so does a
  stop that arrives during the start. A cancelled start leaves no file and no message.
- **With a meeting.** A recording that starts while a meeting is recorded belongs to it: the file goes to
  the meeting's `recordings/` folder, the meeting's page lists it with **Open** and **Show in Finder**,
  `meeting.json` records it (`screenRecordings`), and it stops before the meeting is saved: the meeting's
  Stop waits at most about five seconds for it, and one that finishes later is still listed with the
  meeting, from its folder. Stopping it alone never stops the meeting, and one that was already running
  when the meeting started stays on its own. The two captures share nothing. A meeting whose
  `recordings/` folder holds any file is never discarded as "too short", and deleting it says its
  recordings go to the Trash with it.
- **The transcript says where the video begins.** Each recording keeps `offsetSeconds` in `meeting.json`,
  where its first frame falls on the transcript's clock (not the difference of two dates, because the
  meeting's clock stops while the Mac sleeps). `transcript.md` gets a line at that moment, such as
  `_[5:12] Screen recording: recordings/<name>.mp4, 13:28_`, and the meeting's row says "from 5:12".
- **The assistant is told, and cannot watch.** It is told that the folder may hold videos it can neither
  see nor hear. `CLAUDE.md` lists `recordings/` and how to find a moment in a video, and in meetings made
  from now on `.claude/settings.json` also denies reading `recordings/` (checked against Claude CLI
  2.1.332: a read is refused and a search finds nothing there).
- **Screen recordings** on the Meetings tab: the recordings in the current recordings folder and those
  saved with meetings (those say which and open it), newest first, and a header that says that files in
  a folder used before are not listed. **Open**, **Show in Finder**, **Copy** (the file, to paste into a
  chat) and **Delete** (to the Trash, after a second click). Read when the screen opens; nothing watches
  the folder. Only real recording files directly inside a meeting's `recordings/` folder are listed and
  acted on, never a link or a path that leads elsewhere, and the actions check the file again before
  they run. The right-click menu has **Screen Recordings** too: the list when the Meetings tab is on,
  the recordings folder in Finder when it is off.
- **Settings › Screen recording**: Save recordings in (`~/Movies/TaskBar Recordings`), Detail (Sharp or
  Compact; Sharp keeps the display's own pixels, up to 3840 on the long side), Format (H.264 or HEVC),
  Frame rate (15, 30 or 60; 15 is for slides and calls, and each picture gets 1.3 times the bits, so the
  budget falls to 65% and not to half), Show the pointer, Show TaskBar's own windows in
  recordings (off: the popover and the meeting panel are left out of display and region recordings), and
  Show the file in Finder when a recording ends (on; never for one made during a meeting).
- **Measured** on a built-in 3024×1964 display at 30 fps, sharp H.264, both sounds on, macOS 26.7: about
  6 to 8% of one core in TaskBar and 46 to 74 MB, plus about 6 to 7% in the system's `replayd`; a mostly
  still screen makes about 5 MB a minute and heavy motion over the whole display up to about 34, with
  Compact about a third of that and HEVC about two thirds. With no recording nothing runs: 0.04% of one
  core over five seconds and no timer wake-ups. Recording a meeting and the screen together for 28 s
  with speech playing: the transcript was identical with and without the screen recording, TaskBar's
  process went from 5.3% to 6.2% of one core, and the recorder wrote every picture and lost no audio.
- **Developer commands**: `--screen-targets`, `--screen-record` (with `--pattern`, a test window of
  TaskBar's own, so no real screen is recorded), `--screen-recover`, `--screen-inspect`,
  `--screen-mix-check`, `--screen-pick` and `--screen-flow`, which drives the app's own view model the way
  the interface does and counts the stop icon in the window list. `TASKBAR_RECORDINGS_DIR` moves the
  recordings folder, as `TASKBAR_MEETINGS_DIR` does for meetings. `--screen-record` takes
  `--fps 15|30|60`, `--tune-no-leveler`, `--play-voice <file>` (a file played from TaskBar's own
  process, so only the microphone hears it), `--pattern-still` and `--pattern-frozen`,
  `--stop-during-start` and `--recover-during`. `--screen-flow` takes `--sleep` and, with `--meeting`, `--hung-recorder`, and every
  run of a recording on its own first gives up two starts. `--screen-inspect` prints the keyframes and
  probes five seeks, and `--screen-mix-check` runs the leveler on synthetic speech, an echo and
  keystrokes.

#### Due dates and reminders

- **Due dates** on tasks and subtasks: Today, Tomorrow, Next week (the coming Monday, in every locale),
  any day from a calendar, and an optional time (it starts at 09:00, or at the next full hour when 09:00
  has passed today). They are set on a task's page or in a row's right-click menu (**Due**, **Clear Due
  Date**). A row shows "Today", "Tomorrow 15:00", "Fri" or "3 days ago", in amber when the task is late
  and still open; a done task is never late, and nothing reorders the list. A due date is a wall-clock
  day with no time zone, stored as text (`"due": "2026-12-04T15:00"` in `tasks.json`), and a version from
  before this ignores the key and drops it the next time it saves.
- **Reminders** are macOS notifications scheduled with the system, so there is no timer and no polling,
  and they are delivered with TaskBar closed. A task with a time reminds at that time and one with only
  a day at 09:00 (**Settings › Tasks**: **Remind me of due tasks**, on by default, and **Tasks with only a
  day remind at**). The notification says "Due at 15:00" or "Due today" under the task's title (without
  its `#tags`, cut at 140 characters), and a click opens the task. macOS holds at most 64 pending
  notifications for an app and the calendar's reminders count against them, so tasks take the nearest 48.
  While a meeting is recorded they arrive without a banner or a sound.
- **Permission** is asked the first time a date is picked in Tasks, never at launch and not for a date
  that arrives with a task from a meeting's action items, whose page says "No reminder yet. TaskBar asks
  to send one when you pick the date here." If it is refused, dates still work and the page says that
  reminders are off for TaskBar, with **Open System Settings**. Allowing them later is picked up when the
  popover is next shown. A delivered reminder leaves Notification Center once its task is done, deleted,
  cleared or moved, and turning the Tasks tab off removes its reminders.
- **`taskbar://task/<id>`** shows the popover on a task, as a click on its reminder does. A task that
  does not exist is ignored.
- **Action items** that a summary writes as `(due: 2026-12-04)` are added to Tasks with that due date;
  one worded any other way keeps its words in the title.
- **Developer command**: `--task-reminders [--file] [--now] [--all-day-at] [--quiet] [--center]
  [--check-center]` prints what a tasks file would schedule, with the moment the system works out for each,
  and `--check-center` schedules one reminder for tomorrow, reads it back and removes it. Not tried by a
  person: the permission prompt, a reminder appearing at its time with TaskBar quit, a click on one.

#### Dictation and Tidy up in the text fields

- **The microphone is in most text fields**: a new task or subtask, a task's title, a note's or prompt's
  title, a link's name, **Ask about this Mac**, a meeting's title (on the Ready card, in the setup form
  and on its page), the name of the other side, a question about a finished meeting, the setup's
  **Context** and **Answer style**, and a preset's **Name**, **Instructions**, **Answer style**, **Your
  name**, **Your role** and **Other side**. It and the wand fade in when the field has the keyboard or the
  pointer. Words go in at the caret, typing takes over, and the wand shows only when the field has text.
  <kbd>⌘</kbd><kbd>D</kbd> dictates in the field that has the keyboard, the notes and task-body editor
  included, and <kbd>Return</kbd> or <kbd>Esc</kbd> stops it, <kbd>Return</kbd> only in the field it was
  pressed in. The language is the dictation language in Settings.
- **Tidy up** is on a task's title (the rewrite stays one line) and on a meeting's **Context** and
  **Answer style** and a preset's **Instructions** and **Answer style** (a meeting-context style that keeps
  every fact and sets them out as short lines). A rewrite is applied only over the text it was made from
  ("The text changed. Tidy up again."), the undo arrow is there only while the field still holds what the
  rewrite wrote, and the wand is off, with a tooltip, while another field's rewrite runs.
- **Left out on purpose**: the live panel's question field (the microphone is in the call), search,
  addresses, folder names, a model's name and the glossary, because rewriting a list of terms could break it.
- **A meeting that is recording hears a dictation** and the field says so: "A meeting is recording: what
  you dictate also goes into its transcript as yours." A second microphone engine beside the meeting's did
  not disturb it (99.5% of the audio delivered, no gaps) nor a screen recording (nothing late, nothing
  dropped); one short run on one Mac.
- **The Tidy up styles say that Portuguese stays Portuguese**: Claude Haiku had turned unaccented
  Portuguese into Spanish. The Ready card grows to fit a dictation or Tidy up message under the title.
- **Developer commands**: `--dictation-fields` dictates into the real fields with real mouse and key
  events and a scripted recogniser (107 checks, it needs the bundled app and asks for no permission),
  `--dictation-overlap` runs the meeting's microphone source with a dictation beside it, and `--polish`
  takes `title` and `context` as well as `note` and `prompt`.

#### Whisper, a second pass over finished speech

- **Optional and off by default.** **Settings › Speech › Improve finished text with Whisper** needs two
  things that are not part of TaskBar: `whisper-server` (`brew install whisper-cpp`, or a program you
  choose, which is run once with `--help` to check it) and the model `ggml-large-v3-turbo-q5_0.bin`
  (574 MB), which **Download** fetches into `~/Library/Application Support/TaskBar/Models/` after showing
  the Hugging Face address, with progress and **Cancel**, and keeps only when its size is within 2% of the
  model's, the announced length was met and it starts with the whisper.cpp marker. A switch that was on
  stays on, saying "Switched on, but not available now", when a file goes missing.
- **Apple stays live, Whisper rewrites a few seconds later.** Each finished segment of a meeting is
  rewritten (a median 3.2 s after the speech ended, Apple's 1.5 s included), and a dictation about two
  seconds after you stop unless you edited the field. The assistant is never made to wait: a line it was
  sent before its rewrite is corrected in the next update ("earlier line, as heard better", about 150
  tokens over a 135-second meeting). Guards keep Apple's text when Whisper's is empty, silent, looped, a
  stock subtitle phrase or implausibly short or long, and for a segment the echo filter trimmed. The journal
  keeps both texts (`revision` lines), `meeting.json` counts the rewritten lines (`refinedSegments`,
  `refinedBy`) and a meeting's page says "Improved with Whisper".
- **Everything stays on this Mac.** The server listens on `127.0.0.1` only, audio goes to it from memory
  and is never written to disk (`--convert`, which makes it write uploads to temporary files, is never
  used), and the model download is the only network access, on a click. The server (765 to 804 MB measured)
  and the graphics processor are used only while a meeting records or you dictate: it stops when the
  meeting ends, five minutes after it is paused, or a minute after the last dictation, whether or not
  anything was sent; a server that ignores the request to stop is killed after two seconds, and it runs
  under a supervisor on a pipe, so a crash of the app cannot leave it behind.
- **Measured**: on four clips of a Brazilian tech podcast (135 occurrences of English terms) Apple's
  recogniser wrote 64% right and Whisper cut into sentences 90 to 92% (the reference is Whisper's own text,
  so that is an upper bound); on synthetic Portuguese with English terms, in the app, 27% became 88%.
  `contextualStrings` and a custom language model changed nothing for Apple's recogniser. Not tested:
  real voices in the app, the Homebrew `whisper-cpp` bottle (the same source was built by hand), and the
  **Download** button against the real network (exercised through a local server serving the real file's
  size and marker).
- **Developer commands**: `--whisper-check` (`--restart-race`, `--verify-server`, `--verify-model`),
  `--whisper-download-check --from --to`, `--whisper-dictation-check`, and `--whisper --glossary --expect`
  on `--meeting-transcribe` and `--meeting-simulate`. `TASKBAR_WHISPER_SERVER` and `TASKBAR_WHISPER_MODEL`
  name a server and a model, and `TASKBAR_WHISPER_PAUSE_LINGER` shortens the paused meeting's five minutes.

#### Automatic answers and the second-device view

- **Answer questions automatically** (off by default; **Settings › Meetings**, a preset's switch with an
  **AUTO** chip, and the panel's `…` menu for one meeting). When **Them** finishes a real question and
  stays quiet for about a second, the assistant answers it, with an **Auto** tag on the card, "auto" on the
  **Answer** key, "(automatic)" in `assistant.md` and `"automatic": true` in `.taskbar/turns.jsonl`. It
  skips greetings, "can you hear me?", "né?" and "right?" tags, rhetorical turns and anything under three
  words, and it holds back while an answer is being written or you type in Ask, while paused, after you
  asked something or began answering, within 20 s of the last automatic answer and for the same question
  within a minute. A key press always wins. With synthetic English speech 4 of 4 real questions were
  answered and 2 of 2 social ones skipped, the first word 2.4 to 5.2 s after the question ended. It relies
  on the recogniser writing a question mark: macOS's Portuguese voice got one on a single question, and
  real voices were not tried.
- **Show answers on another device** (the panel's `…` menu): a phone or tablet on the same Wi-Fi opens a
  link or a QR code and reads the current answer streaming in large type, the part to say set apart, a
  pager, text size and dark or light. It is off by default, for one meeting, read-only and **plain HTTP**:
  anyone on the same network with the link can read the answers, and the card says so. It listens on the
  Mac's Wi-Fi or Ethernet address and only when that is a private one (10/8, 172.16/12, 192.168/16), on a
  port the system picks, and advertises nothing. The link carries a 128-bit token compared in constant
  time, new each time it is turned on (**New link** drops everyone); at most four devices read at once;
  only `GET` is answered, within hard limits on the request; the page loads nothing from elsewhere. It
  sends the answers and the questions they answer, which can be words someone said in the meeting, and a
  failure shows one of three fixed sentences. It stops when the meeting ends, when it is turned off, when
  the Mac sleeps and when the network changes, even with the same address. The Meetings tab says "Answers
  can be read on another device · Turn off" and the menu bar icon's menu has **Stop Showing Answers on
  Another Device**. Not tried: a real phone on Wi-Fi, a real move to another network; not prevented:
  devices on the network filling its waiting slots. `--meeting-remote-serve` serves a scripted meeting.

#### Screen recording: pause, countdown, together, player

- **Pause and resume**, from the right-click menu of TaskBar's icon and of the stop icon (a left click
  still stops), the **Pause** button on the Meetings tab and the strip, the panel's `…` menu, and a
  shortcut with no default key (**Pause or resume the screen recording**, held system-wide only while a
  screen recording runs). The time paused is cut out of the file with no gap and no frozen stretch, and
  resuming is instant; the stop icon becomes a still, monochrome `pause.circle`. The capture goes on
  (macOS's own indicator stays on) and what it delivers is dropped but for the newest picture. "Paused 3
  times, 40 s left out." says it afterwards, and `meeting.json` keeps each pause
  (`screenRecordings[].pauses`) and `transcript.md` marks them. With three pauses the file was within 26 ms
  of the expected length, a keyframe started each resume and sound lagged picture by 1 to 14 ms, as without
  pauses.
- **Count down before recording** (**Settings › Screen recording**: Off, 3 s or 5 s): a small number in the
  middle of the chosen display, no keyboard focus, <kbd>Esc</kbd> or the shortcut cancels it, gone before
  the first picture. Not used when a recording starts with a meeting.
- **Also record the screen** on a meeting's Ready card and the Meetings tab's start card, and in a preset
  (a **SCREEN** chip): **Start** opens the picker first; choosing starts both, closing it starts neither
  and the card says so. A recording already running stays on its own.
- **A window that is resized** stays whole in the picture: scaled down as far as it must when it grows,
  and kept at its size, centred, with black around it when it shrinks; the file keeps its starting size.
- **A screen that was off or locked** is noticed from what the system says (display sleep and wake, lock
  and unlock): when it lasted 10 s or more the result says how long, and that macOS sends no new pictures
  then, so that part may show a still picture and some sound may be missing. Only simulated
  (`--simulate-dark`, `--simulate-lock`), never with a real sleep or lock.
- **Play a recording from the transcript.** A line inside a recording shows a play control when the
  pointer is over it, and opens TaskBar's own player at that moment (<kbd>Space</kbd>, <kbd>←</kbd> and
  <kbd>→</kbd> for 5 s and with <kbd>⇧</kbd> 30 s, <kbd>Esc</kbd>, the size it remembers, **Open in the
  default player**). Not before the video, inside a pause, after it, or when its place is unknown. While a
  meeting records the player opens paused ("Paused: a meeting is recording, and playing this aloud would
  be heard by it.").
- **A recording that finishes after its meeting was saved** is added to it (its entry, transcript lines,
  journal markers and play controls). That happens only when making the file takes more than the five
  seconds the meeting waits: about 10 s per GB at worst measured (20 s of recording, 1.5 MB: 0.07 s;
  360 s, 220 MB: 0.89 s; 5.6 GB: 58.8 s; an hour-long recording was not measured).
- **Developer commands**: `--screen-record` takes `--pause`, `--pause-during-start`,
  `--resize-pattern-steps`, `--simulate-dark` and `--simulate-lock`; `--screen-flow` takes `--pause-at`,
  `--pause-for`, `--stop-while-paused`, `--countdown`, `--cancel-countdown-at`, `--start-together`,
  `--player-at`, `--pause-during-start`, `--close-while-paused` and `--slow-finish`.

### Changed

- **Settings › Meetings** lost what the app should decide: Transcription (always the fast mode), Language
  (each meeting chooses, and the Ready card remembers the last one), Start the panel compact and Panel
  opacity (always solid). "Explain in" is "Recaps and summaries in". The old stored values are ignored.
- The five actions have one name everywhere: Answer, Say next, Screen, Catch up and Question.
- A recording under 20 seconds is discarded only when it also came to nothing (fewer than five words,
  no answers or screenshots, nothing in its `recordings/` folder); a heard one is kept without a
  summary.
- The panel's toast and sounds are the person's alone: TaskBar's own banners are not posted while a
  meeting is live.
- Navigation is a labelled side rail on the left, with search, pin and Settings at its bottom, instead of
  the icon row. The popover is 480 pt wide: the 60 pt rail and the 420 pt content column. ⌘1…⌘9 follow
  the rail's order.
- **Ask** lives in System, as a second segment beside Overview, not as a tab of its own.
  `taskbar://tab/ask` still opens it, and Settings › System can hide it.
- Shortcut settings moved into their own section, Settings › Shortcuts.
- "No work while the popover is closed" now has two exceptions, a meeting being recorded and a screen
  recording, each from the moment it is started to the moment it is stopped. A real meeting with the
  live microphone and system audio measured 4.6% of one core and 41 MB. A screen recording also holds
  an App Nap activity while it runs, which does not keep the display or the Mac awake.
- The GitHub Actions workflow is paused by default, because hosted macOS runners are billed. Run it by
  hand from the Actions tab, or set the repository variable `CI_ENABLED` to `true` for runs on every
  push and pull request.
- **The Meetings tab is shown from macOS 15**, because screen recording lives there. On macOS 15 to 25 it
  holds the screen recording card and list above a note that meetings need macOS 26, where it used to be
  hidden; Settings › Tabs says "Needs macOS 15" below that and explains the tab on a Mac in between.
- **Permission texts**: the microphone text now also covers recording your voice in a screen recording,
  and the screen capture text covers recording the screen as well as the assistant's screenshot. Screen
  Recording, which the Mac's audio in a screen recording uses too, is now also asked for when the
  picker is first opened; TaskBar then says to turn it on and reopen the app, and shows no picker.
- Settings › Shortcuts › "Always on" gains **Record or stop the screen** (⌃⌥R).
- While a meeting is live, a screen recording's banner is held back along with the other notifications.
- A meeting folder may now hold a `recordings/` folder, which its `CLAUDE.md` lists and, in meetings
  made from now on, its `.claude/settings.json` denies reading. The meeting itself still never writes
  audio to disk; a screen recording does, because it is a video with sound.
- **"Light by design" has more standing exceptions, each one only while it is used**: the Whisper server
  (only while a meeting records or you dictate, and a minute or five after), the second-device listener
  (only between turning it on and the end of the meeting) and automatic answers (only in a meeting that has
  them on). Task reminders add none: macOS holds them. The measured rows were not taken again for them.
- **Notifications**: the permission is also asked for the first time a task's due date is picked in
  Tasks, and the app's permission list says so. A task reminder is held quiet, like the calendar's, while
  a meeting is recorded.
- **Settings** gains **Tasks** and **Speech** sections, **Answer questions automatically** in Meetings
  and **Count down before recording** in Screen recording; **Settings › Shortcuts › Only while
  recording** also holds **Pause or resume the screen recording**.
- A recording that finishes after its meeting was saved is no longer left out of the meeting's document
  and transcript: it is added to them (see above). A resized window is no longer slid to a corner of
  the picture when it shrinks, and a screen that was off or locked is no longer passed over in silence.
- The README gives the app's size as about 24 MB (a release build for this Mac's architecture); it said
  15 MB.
- The suite has 2,446 tests in 235 suites.

### Fixed

Found while reviewing the work above, before release:

- **Dictation**: a microphone left open after quick clicks, last words dropped on a second stop or on a
  switch to another field, a rewrite applied over text typed after it was asked for, an undo arrow that
  overwrote what had been typed since, a meeting title dictated without focus that was shown and then
  lost, and **Start recording**, **Rename**, Ask and a link's save leaving out the last dictated words.
  A dictation now stops exactly once whatever the clicks and the waits do.
- **Whisper**: a server left running after a dictation that sent nothing, or for as long as a meeting
  stayed paused, and one that ignored the request to stop (now killed after two seconds); a start right
  after a stop that threw a cancellation; every dictation refused after a meeting in which Whisper had
  struggled; a scrap of speech at the end of a stretch that the model answered with a guess, such as a
  term from the prompt, which was appended to the text; and a download that kept any file whose length was
  announced truthfully, an error page included, which now has to be the model's size and start with the
  whisper.cpp marker.
- **The second-device view**: the link was offered on a public or shared address and called "the same
  Wi-Fi", and is now offered only on a private one; a router made with no token matched `/k/`; a long
  meeting's first snapshot could be larger than a reader may have waiting, so the phone looped on
  "Reconnecting…" (now at most about 128 KB); the sockets of a reader that stopped reading stayed open
  until the app quit (now closed within about two seconds); another network that handed out the same
  address did not stop it; the phone could be shown the tool's own error text, and gets one of three
  fixed sentences; and the card said it sent "not the transcript", which understated it.
- **Tasks**: every row was redrawn on each keystroke; a link to a task that does not exist sent the Tasks
  tab back to its root; a reminder said "Due now" when macOS delivered it late; allowing notifications
  later in System Settings scheduled nothing until the next change; and a delivered reminder stayed in
  Notification Center after its task was done.
- **Screen recording**: the pause shortcut was held system-wide all the time; a pause asked for as the
  recorder started was ignored; a recording that ended by itself while paused went on showing "Paused",
  with a Resume, until its file was finished; a last pause was counted in the result but not in the
  meeting's document, so the card and the row disagreed; the screen-off notice claimed what the file
  holds without anyone having looked; and the Ready card had an empty band on macOS 14 and cut off its
  header or footer when a dictation message showed.
- **Automatic answers**: a question that was held back, or already there when the switch was turned on,
  became a new question when Whisper rewrote its words, and was answered. A question is now told apart by
  its turn and when it ended.

## [0.2.0] - 2026-11-19

### Added

- **Links** tab: folders of bookmarks with a color and an icon; paste a link to add it.
- **Clipboard** tab: searchable copy history with pins. Secrets marked by password managers are
  never recorded, and the history can be turned off in Settings.
- **Git** tab: the repositories of your Claude Code sessions plus any you add, with branch,
  ahead/behind, pending changes, recent commits, branches and open pull requests (via `gh`).
- **Usage** view in Agents: Claude Code tokens, estimated cost at API list prices, cache hit rate,
  and the breakdown by model, project, session and day.
- System tab: **Devices** (battery of keyboards, mice and headphones, including Bluetooth LE devices
  through the GATT battery service), **Drives** (mounted volumes, open in Finder, eject) and
  **Ports** (listening TCP ports with their process, a likely service name, Open and Stop).
- Dictation language switch next to the microphone; with no explicit choice, dictation follows the
  first preferred language the speech engine supports.
- Self-test commands `--ports`, `--drives`, `--devices`, `--usage`, `--git` and `--render-live`.

### Changed

- The header fits eight tabs; ⌘1…⌘9 switch between them.

## [0.1.0] - 2026-11-18

First release.

### Added

- Menu bar popover that opens on hover, click or a global shortcut, with a pin and a rule that keeps
  it open while you are typing.
- Hierarchical tasks with notes, subtasks to any depth, priorities, `#tags` and drag-to-reorder.
- Free-standing notes and prompt drafts, with a Markdown preview.
- On-device voice dictation, and "Tidy up" / "Refine prompt" backed by Apple Intelligence or by
  Claude through the Claude Code CLI.
- Claude Code agent monitor: live status, recent conversation, focus-window, and optional hooks for
  instant "needs approval" alerts.
- Calendar tab reading the system calendars, with join buttons for video calls.
- System tab: CPU, memory, disk, battery, network, open apps, top processes and Docker containers.
- Search across tasks and notes, `taskbar://` URL scheme, launch at login.
- Headless self-test commands and a sample-data screenshot renderer.

[0.3.0]: https://github.com/thomazzi98/task-bar/releases/tag/v0.3.0
[0.2.0]: https://github.com/thomazzi98/task-bar/releases/tag/v0.2.0
[0.1.0]: https://github.com/thomazzi98/task-bar/releases/tag/v0.1.0
