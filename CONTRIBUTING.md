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
[Working on screen recording](#working-on-screen-recording).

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
  ends when they stop it, and its keys and its menu bar icon exist only for that time. A new exception
  needs the same reasoning.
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

## Reporting a bug

Please include your macOS version and, when relevant, the output of the matching self-test command:

```sh
TaskBar=/Applications/TaskBar.app/Contents/MacOS/TaskBar
$TaskBar --agents          # problems with the Agents tab
$TaskBar --system          # problems with the System tab or Docker
$TaskBar --calendar        # problems with the Calendar tab
$TaskBar --meeting-doctor  # problems with Meetings: speech models, permissions, devices
$TaskBar --screen-inspect recording.mp4  # a recording that does not play: tracks, layout, whether it decodes
```

These print project names, conversation titles and the names of your audio devices, so read the output
before posting it. `--screen-inspect` prints facts about a file (tracks, sizes, durations, whether every
picture decodes) and nothing of what is in the pictures, but do not attach the recording itself unless
it is of a test window. For a recording that ended early or came out without sound, say what the
notice under it said, and whether the microphone or the Mac's audio was on.

## Commit messages

Short imperative subject line ("Add drag-to-reorder for subtasks"), then a body explaining the reason
for the change when it is not obvious.

By contributing you agree that your work is released under the [MIT License](LICENSE).
