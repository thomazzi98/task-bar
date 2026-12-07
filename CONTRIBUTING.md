# Contributing to TaskBar

Thanks for taking the time. Bug reports, ideas and pull requests are all welcome.

## Getting started

```sh
git clone https://github.com/thomazzi98/task-bar.git
cd task-bar
make test    # should pass in a few seconds
make run     # builds dist/TaskBar.app and launches it
```

You need macOS 14 or later and the Swift 6.2 toolchain. There is no Xcode project and no dependency
to fetch. The Meetings feature needs macOS 26 to run, so work on it there; see
[Working on meetings](#working-on-meetings). Screen recording needs macOS 15; see
[Working on screen recording](#working-on-screen-recording). Due dates, dictation in the fields,
Whisper and the second-device view each have a section below, and
[the checks by area](#the-checks-by-area) lists the commands that exercise them.

To experiment without touching your own tasks and notes, run against a scratch folder:

```sh
TASKBAR_DATA_DIR=/tmp/taskbar-playground dist/TaskBar.app/Contents/MacOS/TaskBar
```

## What a good change looks like

TaskBar has two goals that every change is weighed against: **stay light** and **stay simple to use**.

- **Logic goes in `TaskBarCore`, with tests.** The core module has no UI and no AppKit, which is what
  keeps it testable. If you find yourself wanting to test something in the app target, the logic
  probably belongs in the core.
- **No work while the popover is closed.** Prefer events (file-system notifications, hooks,
  observers) to timers. If something must be sampled, sample it only while it is on screen, and say
  in the pull request what it costs. `top -pid $(pgrep -x TaskBar)` is enough to check. The standing
  exceptions are a meeting being recorded and a screen recording: each starts when the user starts it,
  ends when they stop it, and its keys and its menu bar icon exist only for that time. What runs inside
  them and is optional (the Whisper server, the second-device listener, automatic answers) starts when
  the person turns it on or when they start using it, and ends with it. A new exception needs the same
  reasoning. Something macOS can hold for you, such as a notification, is better than a timer.
- **No new dependencies.** System frameworks only. If a feature seems to need a library, open an
  issue first so we can talk about it.
- **No new permissions at launch.** A permission is requested when the user first uses the feature
  that needs it, with a clear reason.
- **Builds without warnings.** `make check` compiles with warnings treated as errors, under Swift 6
  strict concurrency, then runs the tests and verifies the assembled bundle. Run it before opening
  a pull request: the hosted workflow is paused by default, so nothing checks it for you.
- **Comments explain why, not what.** Especially for anything that works around platform behaviour.

## Checking UI changes

`make screenshots` renders every screen with sample data, in light and dark, into `docs/screenshots`.
It is the quickest way to review a layout change, and the README uses those images, so commit them
when a screen changes.

Three things to know about them. They come from sample data and never from your real screen. The
sample dates are relative to today, so a render changes the dates in every picture that shows one;
commit the pictures whose layout changed and leave the others as they were. And a scene that scrolls
(`scroll: .offset(n)` in `SnapshotRenderer`, used by the Settings scenes) shows what its name says only
while that number still lands on its section: when a section above grows, look at the picture and move
the number.

## The checks by area

The app binary runs the same code as the interface, so most of what is hard to unit test has a command
(`TaskBar --help` lists every option). The unit tests (about 2,450 in 235 suites, a few seconds) cover
the pure rules; these cover what needs the app around them:

| Area | Command | Needs |
| --- | --- | --- |
| Due dates and reminders | `--task-reminders [--file <tasks.json>] [--now <YYYY-MM-DDTHH:mm>] [--all-day-at <HH:mm>] [--quiet]` prints what a tasks file would schedule and what is skipped; it reads and never writes. `--center` and `--check-center` also read what the system holds and schedule one reminder, read it back and remove it | Nothing, except the bundled app for the last two. Use a copy of a tasks file, or `TASKBAR_DATA_DIR` |
| Dictation in the fields | `--dictation-fields` dictates into the real fields with real mouse and key events and a scripted recogniser, and prints PASS or FAIL for each of its 107 checks; it exits 1 on any FAIL | The bundled app. Asks for no permission |
| Dictation beside a meeting or a recording | `--dictation-overlap [--seconds <n>] [--no-dictation] [--voice <file>]`, run again with `--no-dictation` to compare | The bundled app and the microphone |
| Whisper | `--whisper-check [--file <audio>] [--restart-race] [--verify-server <program>] [--verify-model <file>]`, `--whisper-download-check --from <url> --to <folder>`, `--whisper-dictation-check --file <audio> --apple "…" --expect "…"`, and `--whisper` on `--meeting-transcribe` and `--meeting-simulate` | `whisper-server` and a model (or `TASKBAR_WHISPER_SERVER` and `TASKBAR_WHISPER_MODEL`), except the download check, which needs neither. The dictation check needs the bundled app |
| Automatic answers | `--meeting-simulate --me <audio> --them <audio> --auto-answer` lists each question, what was decided and the time to the first word | The real `claude`, which spends tokens |
| The second-device view | `--meeting-remote-serve [--seconds <n>] [--browser-check <folder>] [--stalled-readers <n>] [--flood <n>]` serves a scripted meeting and prints the link | The bundled app. Nothing is sent to Claude |
| Pause, resize, dark screen, countdown, start together, player | `--screen-record --pause …`, `--resize-pattern-steps`, `--simulate-dark`, `--simulate-lock`, and `--screen-flow --pause-at`, `--countdown`, `--start-together`, `--player-at`, `--slow-finish` | The bundled app and Screen Recording |

## Working on meetings

Meetings need macOS 26 (`SpeechAnalyzer`). The commands that capture real audio or the screen
(`--mic-check`, `--system-audio-check`, `--meeting-record`, `--screen-capture-check`, `--share-check`)
must run through the bundled app, so macOS asks for permission on behalf of TaskBar and not of the
terminal:

```sh
open -W -n dist/TaskBar.app --stdout /tmp/out.txt --stderr /tmp/err.txt --args --mic-check --seconds 5
```

Run `scripts/setup-signing.sh` once, or macOS asks for those permissions again after every build.
`--meeting-ask` and `--meeting-simulate` start the real `claude` and spend your Claude Code tokens;
the tests never do, they use fake executables.

Two of the commands are how the assistant's prompt is tuned, because the wording is judged on real
output and not on the wording. `--meeting-ask <folder> --transcript t.txt --action answer` asks once
(`--model claude-haiku-5-5` is the default, the model live answers use; add `--instructions`,
`--answer-style`, `--glossary` or `--context-file` to send the opening context first, and
`--dry-run --show-prompt` to print the system prompt and messages instead of running them).
`--meeting-simulate --me me.wav --them them.wav --language pt-BR --ask-at 17:question=…` runs a whole
meeting from audio files in real time, with the real session: `--model` is the live model,
`--summary-model` the summary's, and `--continue <meeting folder>` starts it as the continuation of an
earlier one. The summary is a job on the saved meeting, as in the app; the command waits for it only to
print it. `--then-me other.wav [--then-them …]` runs two meetings through the app's own view model
instead, starting the second from the Done state while the first summary is still being written, which
is the check for anything that touches the phase machine (`MeetingPhase`). `--meeting-transcribe
--accurate` asks the recogniser for its slower mode, the only way to reach it, and
`--transcribe-confidence <file> --locale <bcp47>` prints the confidence it reports, which is how the
wrong-language threshold in `LanguageSuspicion` was chosen: run a file in the right and the wrong
language and compare. `say -v Luciana -o x.aiff "…"` followed by `afconvert -f WAVE -d LEI16@16000 -c 1` makes
test audio without recording anything. Delete what these leave behind: the meeting folders, and the
Claude session folders they create under `~/.claude/projects`.

The examples of how the recogniser writes English terms in `MeetingPrompt` (`transcriptLanguageNote`)
are what it really wrote, and the comment there has the measurements. Judge a change to them on real
output, three runs each at least: one run of the same prompt differed by several terms (a list of 25
went 17, 12 and 17 right before the examples were widened and 22, 22 and 18 after).
`--meeting-transcribe --trace` prints, once a second, how many turns the assistant would be sent and
how many segments the echo filter still holds back, which is the check for what reaches the assistant
while the other side is silent (`ThemSettling`).

macOS calls a process tap back only while some process is playing, so on a quiet Mac the Mac's audio
source delivers nothing, and that is normal and not a fault. Anyone testing audio will trip over it:
play something, or use the sound check, which keeps a silent sound playing for this reason. The
measurement is in `SystemAudioWatch`. The other side's status therefore counts audio that arrived and
not the clock (`OtherSideStatus`), and `--meeting-transcribe --them` with a file source is the way to
exercise that side without a call.

Model names and what to expect from them live in `MeetingModelCatalogue` (a snapshot, since the CLI
cannot list models). Two models serve a meeting: `MeetingModelChoice.liveDefault` answers during the
call and `.summaryDefault` writes the summary and answers afterwards, in the same Claude session.
When the assistant's prompt or flags change, measure first token on a warm process before and after
(a few `--meeting-ask --action answer` runs are only a rough guide, since each starts a process).
Compare like with like: **Answer** takes about 3.4 s to its first word on Haiku 5.5, because the model
reasons before it writes, while **Say next** and a typed question take 0.6 to 0.8 s. Thinking cannot be turned off on the 5.5 models in CLI 2.1.332: the CLI's `--thinking disabled`
made no difference to the first word on Haiku 5.5, and `ClaudeSessionArguments` records what was tried.

A few rules the meeting panel follows, and a change should keep:

- It never takes keyboard focus unless the person asks, and nothing in it is shown over a call by
  itself. Notices the person must see go in the panel (`MeetingsViewModel.panelNotices`), which the
  compact strip shows the first of; what only matters when the panel is hidden uses the menu bar icon.
- No wording says the panel is hidden, invisible or private, and the share glyph stays grey.
- Anything that can fail on a first run says what to do and does not block Start, except the
  microphone. Permissions are asked for on a button, never in the middle of a call.
- One name for each action (`MeetingAction.title`) and for Stop (`MeetingLabels.stop`).
- The transcript has lines only for what was heard, so it cannot show that a source stopped. Anything
  that stops one (a pause, the microphone switched off) is told to the assistant with the next request
  (`RecordingGap`), and every request carries the meeting time, so that "the last five minutes" counts
  from the moment of asking.
- What a meeting's folder holds is not the app's to judge worth keeping: a meeting whose `recordings/`
  folder holds any file is never discarded as "too short" (`MeetingRecordingsHeld`).
- Pure rules belong in `TaskBarCore` with a test: the panel's sizes (`PanelPlacement`), the other side's
  status (`OtherSideStatus`), the draft's title (`DraftTitle`), what a recording becomes
  (`RecordingVerdict`), the search of a meeting's text (`MeetingTextSearch`), when the echo filter may
  release your words (`ThemSettling`), what the assistant is told about a gap (`RecordingGap`).

## Working on screen recording

Screen recording needs macOS 15 (`SCStreamConfiguration.captureMicrophone`), so its app-side types are
gated with `@available(macOS 15.0, *)`. It does not need macOS 26: the Meetings tab shows its controls
from macOS 15, above the note that meetings are not available. The commands that capture
(`--screen-targets`, `--screen-record`, `--screen-flow`) must run through the bundled app, as above:

```sh
open -W -n dist/TaskBar.app --stdout /tmp/out.txt --stderr /tmp/err.txt --args --screen-record --pattern --seconds 10
```

Run from the bare binary, macOS attributes the request to the terminal and refuses it. An unknown flag
launches the app instead of failing, so a command that never returns is usually a typo.
`--screen-pick`, `--screen-inspect`, `--screen-recover` and `--screen-mix-check` capture nothing.

**A recording of a real screen is private.** Do not attach one to a bug report, and do not look at
frames of your own desktop to check a change. `--screen-record --pattern` records a small moving window
that TaskBar draws itself, with a flash and a quiet click once a second, reads the file back, and prints
the offset between picture and sound at the start and at the end: pictures and sync are checked on
that. Without `--out` the file goes to a temporary folder and is deleted afterwards; delete what `--out`
and `--keep` leave behind. `--screen-flow` drives the app's own view model the way the interface
does (start with a given target in place of the picker, press the stop icon, count the menu bar items
before, during and after) and is the check for anything that touches the phases, the stop icon or the
meeting link. Every run of a recording on its own first gives up two starts and checks that nothing is
left; `--sleep` stops it the way a sleeping Mac does; `--screen-flow --meeting <audio-file>` does it
during a simulated meeting, and with `--hung-recorder` checks that the meeting's Stop waits only about
five seconds for a recording that cannot finish.

Rules a change to screen recording should keep:

- **Nothing on screen while it records.** The picker is the only thing TaskBar draws, and it is gone
  before the recording starts. The one sign is the stop icon, a monochrome template symbol that exists
  only while a recording runs or is being finished (`ScreenRecordingStatusItem`,
  `ScreenRecordingPhase.stopSymbol`). Never red, never a coloured dot: a red mark draws eyes during a
  screen share. If the menu bar has no room for the stop icon, TaskBar's own icon wears a monochrome
  mark for as long as the recording runs (`ScreenRecordingPhase.needsMarkOnMainIcon`): a recording is
  never left without a sign.
- **Every way in goes to the picker.** No shortcut, menu item, button or URL records without the person
  choosing in the picker, which is what makes `taskbar://record-screen` safe to offer. That link is
  also ignored while a meeting is being prepared or recorded (`URLCommand.isIgnored(whileMeeting:)`),
  because anything can open a link and a link must not raise an overlay over a call. Giving up a start
  is the one control that does not go to the picker, and it records nothing.
- **Nothing polls while idle.** What runs during a recording (the mixer's tick, the two-second check
  that the window or display is still there, the ten-second disk check) is the recording's and is
  measured; none of it exists outside one. The microphone's gap watch and the leveler ride on the
  mixer's tick and have no timer of their own, and the App Nap activity (`RecordingActivity`) is held
  only from a successful start to every way out of the recording (`RecordingActivity.liveCount` shows
  that none is left behind). `--screen-flow --idle <seconds>` prints the idle cost, which was 0.04% of
  one core over five seconds with no timer wake-ups. If you add work, say what it costs.
- **What was recorded is never lost.** The partial file is written beside the destination and finished
  by recovery at the next launch. Recovery's decisions are a pure function of facts that were read
  (`ScreenRecordingRecovery`); a failed read is never a reason to delete, and the file a recording is
  writing is never touched. `--screen-record --kill-after <seconds>` followed by
  `--screen-recover <folder>` is the check, `--recover-during <seconds>` runs recovery over a recording
  that is being written and shows that it leaves it alone, `--stop-during-start <seconds>` checks that
  a stop during a slow start leaves nothing recording, and `--tune-finish-limit <seconds>` that a file
  that cannot be closed in time is left for the next launch. What is in a meeting's folder is the
  person's too: a meeting whose `recordings/` folder holds any file is kept, and the list and the
  actions on it (Open, Show in Finder, Copy, Delete) only ever take real recording files directly
  inside that folder, never a link (`ScreenRecordingLibrary.isRecordingFile`), because `meeting.json`
  can be edited by anyone.
- **The microphone is raised only while the Mac is quiet.** With speakers the microphone also hears the
  call, and any gain that raises the voice raises that echo by the same amount, so `MicrophoneLeveler`
  learns only where the Mac's audio is quiet, never attenuates, stops at 12 dB and drops to no boost
  within about 30 ms of the Mac becoming active. A change to it is judged on both: a voice raised, and
  the echo not. `--play-voice <file>` plays a file from TaskBar's own process, whose sound the recording
  keeps out of the Mac's audio, so only the microphone hears it, and `--tune-no-leveler` is the
  comparison; the figures in the README (about +8 dB on a quiet voice, the echo unchanged within 1 dB)
  are from a played file, and no real voice has been measured yet.
- **Do not share capture sources with the meeting.** The screen recorder has its own stream, audio and
  microphone; the two must run together without knowing about each other.
- **The words are honest.** The picker says what sound a window recording carries, the settings say
  what Sharp and Compact cost, and a result says when the microphone was refused or a window had no
  picture. Nothing promises more than was measured.
- **Pure rules belong in `TaskBarCore` with a test:** the selection and what to draw
  (`CaptureSelection`), the phases (`ScreenRecordingPhase`, `RecordingLifecycle`), the mixer
  (`AudioMixer`) and what levels the microphone in it (`MicrophoneLeveler`), the microphone's gaps
  (`MicrophoneGapWatch`), sizes, bitrates and keyframes (`ScreenRecordingSize`), file names and recovery
  (`ScreenRecordingFiles`, `ScreenRecordingRecovery`), the outcome and its sentences
  (`ScreenRecordingOutcome`), free space (`RecordingDiskGuard`), and the list (`ScreenRecordingLibrary`).

When the encoder, the bitrate or the mixer changes, measure before and after: `--screen-record --pattern
--seconds 60` prints megabytes a minute, TaskBar's CPU and memory and the audio and video offset, and
`--pattern-size <w>x<h>` makes the test window bigger for a heavier load. `--fps 15|30|60` sets the
frame rate: at 15, a moving test window wrote about 35% fewer bytes and cost TaskBar 12 to 15% less
CPU than at 30. Keyframes are the trap: offline, a page of code went from 3.4 to 1.2 MB a minute at a
keyframe every 30 s instead of every ten, but live on one Mac the saving did not appear, because
ScreenCaptureKit kept sending full-rate frames for what was on screen. So `--pattern-still` and
`--pattern-frozen` draw a screen that barely changes and a screen that does not, and
`--screen-inspect` prints the keyframes, the longest gap and whether jumps to five places decode: check
the file and not only the settings. `TASKBAR_RECORDINGS_DIR` points the recordings folder somewhere
else, like `TASKBAR_MEETINGS_DIR` does for meetings.

Pausing, the countdown, resizing, the dark screen, starting with a meeting and the player have checks
of their own, and the rules above hold for them too. `--screen-record --pause 5-10,20-` pauses over
those stretches (a last one with no end stays paused) and says how long the file should be, and with
`--pattern` whether every flash is where the cuts put it, whether a keyframe starts each resume and
whether sound and picture still line up. `--resize-pattern-steps` resizes the test window and shows where
it sits in the picture; `--simulate-dark` and `--simulate-lock` post the system's notifications inside the
process, because nothing here can put a real display to sleep during a recording. `--screen-flow` takes
`--pause-at`, `--countdown`, `--meeting … --start-together`, `--player-at` and `--meeting … --slow-finish`
for the interface paths (the phase and the icon after a pause, the countdown window in the window list,
the picker closed without a choice, the player's keys, a recording that finishes after its meeting was
saved).

- **A pause is time that is not in the file.** The capture keeps running while paused and what it
  delivers is dropped, so there is no frozen stretch to cut out afterwards. Where in the file a moment
  goes is answered in one place (`RecordingPauses`), for the pictures, both audio sources and the mixer
  alike, and it reads no clock. The count and the length the result says are made from the same spans
  `meeting.json` keeps (`RecordedPause`): a pause the recording ended in is not in them, because the file
  has no cut there. The pause key is held only from the start of a recording to its end.
- **A countdown records nothing and takes nothing.** Its window never takes the keyboard (Esc is taken as a
  hot key for those seconds and given back), and it is off the display before the recorder is asked to
  start, so the file holds only what came after. A recording that starts with a meeting never counts down.
- **A meeting and its recording pause separately,** and each says so where it is paused. Pausing both with
  one gesture is on the roadmap; do not make one control do both without saying what it does to each.
- **Say only what is known about a dark screen.** The notice comes from what the system said (display
  sleep and wake, lock and unlock) and claims no more than "may": nobody has looked at what the file holds
  for that stretch.
- **A transcript line maps to a moment of the video by a pure function** (`RecordingVideoTimeline`), and a
  line before the video, inside a pause or after its end has no moment and no play control. The player
  never starts playing by itself while a meeting records or prepares: the meeting listens to the Mac's
  audio, and a video played aloud could be written into its transcript as the other side.

## Working on due dates and reminders

`--task-reminders` (above) prints what a tasks file would schedule, by the same code the app runs. Rules
a change should keep:

- **Nothing polls and nothing keeps a timer.** A reminder is a `UNCalendarNotificationTrigger` that macOS
  holds and delivers, with TaskBar running or not. `TaskReminderScheduler` only reconciles: at launch,
  after a change to the tasks or the settings, when a meeting starts or ends, when a reminder is
  delivered and when the popover is shown. What to add and what to remove is a pure function
  (`TaskReminders.plan`) of the tasks and of what the system holds.
- **A due date is a wall-clock day, with an optional time, and no time zone** (`TaskDue`). Days are
  counted on the calendar and never as 86,400 seconds, so a day with a clock change, midnight and the
  start of the week cannot make "Tomorrow" say "Today". Test with a fixed calendar and zone.
- **Permission is asked from a date the person picks in Tasks, and nowhere else.** Not at launch, and not
  for a date that arrives with a task made elsewhere (a meeting's action items); that task's page says
  there is no reminder yet. A refused permission leaves dates working and says so in plain words.
- **Never reorder the person's list.** A date is shown, not sorted by; a "Due" group or sort and a badge
  are on the roadmap, and each needs a place in the existing controls.
- **A reminder says only what is true when it is read:** the task's title and "Due at 15:00" or "Due today",
  never "now", because macOS delivers late when the Mac was asleep at that minute. Tasks take 48 of the
  64 pending notifications macOS keeps, and the calendar's reminders keep the rest.
- **The file stays readable by the version before.** `due` is an optional key, a value that is not a date
  reads as no date, and an older version ignores the key and drops it when it saves.

## Working on dictation and Tidy up

`--dictation-fields` drives the real fields (a quick-add field, a title, a field of several lines, the
notes editor) with real mouse and key events and a scripted recogniser. Run it after any change to
`VoiceInput`, `TextAssistant` or a field that gets the microphone, and add a check when you fix a race: it
is how the rules below are held. Rules:

- **One dictation at a time, and it stops exactly once.** A dictation is told apart from the next by the
  number it began with, not by its field, and after every wait it leaves if the number moved. An engine is
  asked to stop once and never while it starts; a second click, <kbd>Esc</kbd>, <kbd>Return</kbd> or
  <kbd>⌘</kbd><kbd>D</kbd> while the last words are being delivered does nothing.
- **What the person typed is theirs.** Typing takes over from a dictation; a rewrite (Tidy up, or
  Whisper's) is applied only over the text it was made from, and an undo only while the field still holds
  what the rewrite wrote (`RewriteRules`, `DictationRefinement`). A button that acts on a field waits for
  the last words of a dictation in progress.
- **Not every field offers it, on purpose.** Search, addresses, folder names, a model's name and the
  glossary do not, and neither does the live panel's question field, whose microphone is in the call. A
  new field gets `voiceInput`, a stable unique `targetID` and, if its text is saved on Return or on
  leaving it, `commitsDictation`.
- **While a meeting records, a field's dictation is heard by it** (the microphone is the meeting's "Me"),
  and the field says so (`DictationHelp`). `--dictation-overlap` is the measure of what a second engine
  does to the meeting's microphone and to a screen recording: compare it with `--no-dictation`.
- **Polish styles keep the language.** Each tells the model never to translate, because Claude Haiku turned
  unaccented Portuguese into Spanish. Judge a change to a style on real output (`--polish <note|prompt|title|context>`).

## Working on Whisper

Whisper is an optional second pass, run by a program the person installs, so TaskBar stays free of
dependencies. Build whisper.cpp from source in a scratch folder (or `brew install whisper-cpp`), download
the model there and point the app at both with `TASKBAR_WHISPER_SERVER` and `TASKBAR_WHISPER_MODEL`;
commit no model and no build. Rules:

- **Nothing leaves this Mac but the model download, which is a click.** The server is bound to
  `127.0.0.1` on a port TaskBar picks, audio goes to it from memory, and it is never given `--convert`
  (which makes it write uploads to temporary files), so "the meeting never writes audio" stays true
  (`WhisperServerProtocol.arguments`). Check what a new option of the server writes before using it.
- **It runs only while it is needed, and cannot outlive the app.** When it should be up is a pure function
  of what happened and the time (`WhisperServerLifetime`): while a meeting records, five minutes into a
  pause, a minute after a dictation ends whether or not anything was sent. It runs under a supervisor on a
  pipe, so a crash of the app stops it, and a stop that it ignores becomes a kill after two seconds
  (`whisper-check --die-after-start` and `--restart-race` are the checks).
- **Apple is live and Whisper is a rewrite.** Nothing waits for it: the assistant is sent the best text
  there is, and a line it was sent before its rewrite is corrected later when the words changed. The
  journal is append-only, so a rewrite is a `revision` line beside the original, and a guard
  (`RefinementGuard`) keeps Apple's text over Whisper's silence-subtitles, loops and lengths no speech
  has. Change its thresholds only with `--meeting-transcribe --whisper`, which prints the length ratio of
  every segment, on audio of your own.
- **Verify what the person chooses.** A downloaded model must be the model's size within 2%, as long as
  the server said, and start with the whisper.cpp marker; a chosen server is run once with `--help` and
  must answer like `whisper-server`. `--whisper-download-check` and `--verify-server` / `--verify-model`
  prove it with files of your own.
- **Measure before and after,** on real speech when you can: the figures in the README (64% of English
  terms with Apple, 90 to 92% with Whisper on real podcast speech, 27% to 88% on synthetic speech) are
  from a handful of clips on one Mac. Whisper on a real person's voice inside the app, and the Homebrew
  bottle, have not been tried.

## Working on automatic answers and the second-device view

Both are off until the person turns them on, and each says plainly what it costs or exposes.

- **Automatic answers are a state machine** (`AutoAnswerTrigger`): given a look at the meeting and the
  meeting time it says to fire, to wait until a moment, or why not, and it reads no clock, so every case
  is tested with a scripted transcript. What counts as a question worth answering is `AutoAnswerCue`; a
  question is told apart by its turn and when it ended, not by its words, because a second recogniser can
  rewrite them. It relies on the recogniser writing a question mark, which is its known limit.
  `--meeting-simulate --auto-answer` runs it against audio files with the real assistant.
- **The listener says "plain HTTP on your local network", never "secure" or "private".** It is offered only
  on a private address of Wi-Fi or Ethernet, never on loopback or every interface, and says why when there
  is none. Everything it accepts and answers is decided by pure types in `TaskBarCore/Meetings/Remote`
  (`RemoteRouter`, `RemoteRequestParser`, `RemoteConnectionBook`) and tested with hostile requests; the
  server only moves bytes. Keep it `GET` only, within the head limits, behind the 128-bit token, to four
  readers, with the byte budget on what a late reader is sent, and with the page putting text on screen
  only as text.
- **Say what it sends.** The answers and the questions they answer, which can be words someone said;
  never the transcript as such, screenshots or files, and never the tool's own error text.
- **Close for real.** A reader that stops reading must leave the count at once and be cut within about two
  seconds; `--meeting-remote-serve --stalled-readers <n>` and `--flood <n>` are the check. It stops when the
  meeting ends, when it is turned off, when the Mac sleeps and when the network moves, and the Meetings tab
  and the menu bar icon's menu say it is on while the panel is hidden.
- **Read-only.** Letting the second device press **Answer** is on the roadmap and needs its own, second
  opt-in. A real phone on Wi-Fi has not been tried; `--meeting-remote-serve --browser-check` loads the page
  in a web view of the app's own process.

## Reporting a bug

Please include your macOS version and, when relevant, the output of the matching self-test command:

```sh
TaskBar=/Applications/TaskBar.app/Contents/MacOS/TaskBar
$TaskBar --agents          # problems with the Agents tab
$TaskBar --system          # problems with the System tab or Docker
$TaskBar --calendar        # problems with the Calendar tab
$TaskBar --meeting-doctor  # problems with Meetings: speech models, permissions, devices
$TaskBar --screen-inspect recording.mp4  # a recording that does not play: tracks, layout, whether it decodes
$TaskBar --whisper-check   # problems with Whisper: finds the server and the model, starts it, stops it
$TaskBar --task-reminders  # a reminder that did not come: what the due dates would schedule, and what is skipped
```

These print project names, conversation titles and the names of your audio devices (and, for
`--task-reminders`, the titles of your tasks), so read the output before posting it. `--screen-inspect` prints facts about a file (tracks, sizes, durations, whether every
picture decodes) and nothing of what is in the pictures, but do not attach the recording itself unless
it is of a test window. For a recording that ended early or came out without sound, say what the
notice under it said, and whether the microphone or the Mac's audio was on.

## Commit messages

Short imperative subject line ("Add drag-to-reorder for subtasks"), then a body explaining the reason
for the change when it is not obvious.

By contributing you agree that your work is released under the [MIT License](LICENSE).
