<div align="center">

# TaskBar

**A featherweight macOS menu bar companion for people who live in their terminal.**

Nested tasks · notes you can dictate · a live view of your Claude Code agents · a meeting assistant that transcribes on your Mac · a screen recorder with nothing on screen · your calendar · your Mac's vitals.
One popover that opens when you hover the menu bar. No Dock icon, no account, no API key.

![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Dependencies: none](https://img.shields.io/badge/dependencies-none-2ea44f)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/banner-dark.png">
  <img src="docs/screenshots/banner-light.png" alt="Three TaskBar popovers with the labelled side rail, whose destinations include Meetings: a task with notes and subtasks, Claude Code token usage, and the system monitor" width="100%">
</picture>

</div>

## Why

Small things pile up while you work: a task you must not forget, a link, an idea for a prompt, an agent
that has been waiting ten minutes for you to approve a command. TaskBar keeps all of that one glance
away, and gets out of the way the moment you look elsewhere.

It is built to be **light enough to forget it is running**: a 15 MB native app with zero third-party
dependencies that does no work at all while its popover is closed. The exceptions are a meeting and a
screen recording you choose to start (see [Light by design](#light-by-design)).

## Features

### Tasks that nest as deep as you need

- Type a task, press <kbd>Return</kbd>. Check it off when it is done.
- Click a task to step inside it: a roomy notes pad on top, subtasks below.
  Every subtask opens the same way, to any depth, with a breadcrumb to find your way back.
- Priorities, `#tags` typed straight into the title, drag to reorder, and a collapsed list of completed work.

### Notes and prompt drafts — type them or say them

<img align="right" width="300" alt="A prompt draft in the editor" src="docs/screenshots/prompt-light.png">

- Notes are separate from tasks: no checkbox, no hierarchy, just a place to think.
- **Dictate** with the microphone button. Speech is transcribed **on your Mac** by Apple's speech
  model; audio never leaves the machine.
- **Tidy up** fixes transcription mistakes, removes filler and organizes the text into clean Markdown.
  You review the rewrite and choose to apply or discard it, and one click restores the original.
- Mark a note as a **Prompt** and the same button becomes **Refine prompt**: it turns a rambling,
  spoken idea into a clear, structured prompt ready to paste into Claude Code or any other AI tool.
- Markdown preview with clickable links and checkboxes you can tick.

<br clear="right">

### Your Claude Code agents at a glance

<img align="right" width="300" alt="The Claude Code agents list" src="docs/screenshots/agents-light.png">

- Every Claude Code session on your Mac, with its project, what it is doing, and its last messages.
- A status you can trust: **Working**, **Needs approval**, **Needs your answer**, **Finished** or **Idle**.
- The menu bar icon shows an **amber dot** the moment an agent is blocked on you, and a green one
  when a turn finishes that you have not seen yet.
- Click an agent for the recent conversation, then **Focus window** to jump to the exact terminal
  tab or editor window it runs in.

<br clear="right">

### A meeting assistant that listens on your Mac

<img align="right" width="300" alt="The meeting panel during a call: the assistant's latest answer, four quick actions, the live transcript and a question field" src="docs/screenshots/meeting-panel-light.png">

- **Records a call and transcribes it on your Mac.** Your microphone is **Me**. The Mac's audio output
  is **Them**: everyone on the other side, not told apart. Brazilian Portuguese and US English,
  transcribed on-device by Apple's speech model. The meeting itself never writes audio to disk (a
  [screen recording](#screen-recording) is separate, and does save its sound). Needs macOS 26.
- **A small floating panel** to glance at during the call: the latest answer on top, the last lines of
  the transcript under it, a question field at the bottom. It does not take keyboard focus unless you
  click the field or press its key. Resize it, move it, or shrink it to a two-row strip that still has
  the keys and the whole answer.
- **One key for what you need mid-call.** **Answer** replies to the newest open question from the other
  side, **Say next** gives you one sentence to say, **Screen** sends a screenshot of the display you are
  working on and answers about it, **Catch up** recaps what you missed. Or type any question. Answers
  are made to be read in a glance and said out loud: the answer first, in one or two short sentences,
  natural, in the language of the call, with no preamble and at most one supporting point. A preset's
  **Answer style** changes that (bullets, more formal, longer). **Say next** and a typed question show
  their first words in 0.6 to 0.8 s. **Answer** takes about 3.4 s, because the model reasons before it
  writes (see [the settings that matter](#the-settings-that-matter)).
- **Your own Claude Code does the thinking.** The assistant is your `claude` CLI, kept running for the
  meeting through your login, so there is no key to paste. It can only read the files in the meeting
  folder (and search the web, only for a preset that allows it). It cannot run commands or write files.
  Without Claude Code a meeting is still recorded and transcribed. Live answers use a fast model
  (Claude Haiku 5.5 by default) and the summary and later questions a stronger one (Claude Sonnet
  5.5); each is a setting, and a meeting or a preset can pick another model for live answers.

<br clear="right">

<img align="right" width="300" alt="A saved meeting: its summary with the decisions and action items, and the Open in Claude Code button" src="docs/screenshots/meeting-detail-light.png">

- **A summary when you stop**: what was decided, who owes what and by when, open questions, risks and
  next steps, in the language you choose, and as long as the meeting calls for.
- **Saved as plain files** in `~/TaskBar Meetings/`: the transcript, the summary, your questions and
  the answers, the screenshots you sent, the files you attached and any
  [screen recording](#screen-recording) made during the meeting. **Open in Claude Code** continues
  the meeting's conversation in Terminal, where Claude still knows the whole call. **Continue in a new
  meeting** starts the next call with this one's summary and transcript as background.
- **Action items become tasks** (one parent task, your own items ticked) and the summary can become a
  note. A history with search; a meeting cut short by a crash keeps what was said and offers to
  summarize it.
- **Presets** for kinds of meeting ("Client call", "1:1"): your instructions, how answers should look,
  a glossary, who you are, the other side's name, files to start from, and whether the assistant may
  search the web.
- **Never out of sight while it records**: a strip on every tab, a waveform in the menu bar instead of
  the checklist, and a reminder to tell people you are transcribing.

<br clear="right">

### Record your screen, with nothing on screen

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/screen-recording-strip-dark.png">
  <img align="right" width="300" alt="The strip at the top of a tab while the screen is recorded: Recording screen, Built-in Retina Display, 2:14 and a Stop button" src="docs/screenshots/screen-recording-strip-light.png">
</picture>

- **A display, a window or an area you drag**, with the Mac's audio and your microphone, chosen on a
  full-screen overlay modelled on macOS's own screenshot tool. A shortcut
  (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>R</kbd>), the menu bar icon's right-click menu, the Meetings tab or
  `taskbar://record-screen` all open it, and nothing records until you have chosen. Needs macOS 15.
- **Nothing on screen while it records.** The only sign is a second, small menu bar icon next to
  TaskBar's. It is monochrome and never red, because a red mark draws eyes during a screen share, and
  a click on it stops the recording. If the menu bar has no room for it (a crowded bar, the notch),
  TaskBar's own icon carries a small monochrome record mark for as long as the recording runs.
- **One regular `.mp4`** with the Mac's audio and your microphone mixed into a single track, written so
  that a crash or a power cut keeps what was recorded and TaskBar finishes the file at its next launch.
  A quiet voice is raised, but only while the Mac's audio is quiet, so the echo of a call from your
  speakers is never raised with it (see [Good to know](#good-to-know)).
- **On its own or with a meeting.** Started during a meeting, the recording belongs to it, is kept in its
  folder and stops with it, and the meeting's transcript says where the video begins. Everything it
  costs is measured in [Light by design](#light-by-design).

<br clear="right">

### Calendar, system, containers

- **Calendar** — today and the coming week, with a **Join** button for Meet, Zoom and Teams links, a
  **Record** button beside it once a meeting is on or about to start, and a "next up" strip while a
  meeting is near. Reads the calendars already on your Mac, so Google Calendar works without OAuth
  setup.
- **System** — CPU (with per-core bars), memory pressure, disk, battery and network; open apps and
  top processes with one-click quit; Docker containers with start, stop, restart and clickable ports.
  - **Devices** — battery of connected keyboards, mice, trackpads and headphones (Apple devices,
    AirPods, and Bluetooth LE devices such as Logitech keyboards through the standard battery service).
  - **Drives** — every mounted volume, USB sticks included, with free space; click to open it in
    Finder, one click to eject.
  - **Ports** — every listening TCP port with its process and PID, the service it most likely is
    (Vite, Node, PostgreSQL, Redis, MongoDB…), an **Open** button for web servers and a stop button
    that asks first. Doubles as a quick check of which local databases are up.

### Ask about your Mac

- **Ask** (in System, beside Overview) — ask a question in plain language, such as "Why is my CPU so
  high?" or "What's using my memory?". Claude answers from a live snapshot of this Mac (processes,
  usage, ports, containers) and can propose actions, such as quitting a process or stopping a
  container. Each one appears as a button and runs only after you confirm it. The conversation stays
  in memory and is gone on New chat or when TaskBar quits.

### Links, clipboard, Git and usage

<img align="right" width="300" alt="The Git dashboard" src="docs/screenshots/git-light.png">

- **Links** — folders of bookmarks with a color and an icon. Paste a link to add it; one click opens it.
- **Clipboard** — history of what you copied, searchable, with pins. One click copies an item again.
  Items that password managers mark as secret are never recorded, and the history can be turned off.
- **Git** — the repositories of your Claude Code sessions plus any you add: branch, ahead/behind,
  pending changes, recent commits, branches and, with the GitHub CLI (`gh`), open pull requests.
- **Usage** (in Agents) — Claude Code tokens, estimated cost at API list prices, cache hit rate, and
  the breakdown by model, project and session for today, 7 days, 30 days or all time.

<br clear="right">

## Light by design

Measured on an Apple silicon MacBook running macOS 26, release build:

| State | CPU | Memory footprint |
| --- | --- | --- |
| Popover closed | **0.0%** | **about 30 MB** |
| Popover open, any tab | 1% or less | 25 to 31 MB |
| Recording a meeting, popover closed (live microphone and system audio) | 5 to 6% of one core | 42 MB |
| Recording the screen, popover closed (built-in 3024×1964 display, 30 fps, sharp H.264, both sounds) | 6 to 8% of one core | 46 to 74 MB |

The meeting row is TaskBar's own process on real recordings with both sides talking the whole time
(4.6% and 6.1% of one core measured, 42 MB at the peak). A meeting also uses two more processes, and
only while it is recording: the system's speech recognition service (about 4% of one core and 31 MB)
and the `claude` process kept warm for the assistant (124 to 157 MB, near 0% CPU while it waits). So a
call costs roughly a tenth of one core and about 200 MB across the three, and all of it stops when you
stop recording.

The screen row is TaskBar's own process recording the whole built-in display, with the Mac's audio and
the microphone mixed in. Capturing and compositing the screen also cost the system's own processes,
which TaskBar cannot lower: `replayd` took about 6 to 7% of one core. The other cost is disk, which
[Good to know](#good-to-know) puts in megabytes a minute. With no recording nothing of it exists: the
app sat at 0.04% of one core over five seconds, with no timer wake-ups, and the stop icon is not in the
menu bar. These are one Mac and one display, a measurement and not a promise for yours.

Two more measurements, each narrower than the rows above. At 15 frames a second, on a moving test
window of TaskBar's own and not the whole display, a recording wrote about 35% fewer bytes than at 30,
and TaskBar's CPU was 12 to 15% lower. Recording a meeting and the screen together for 28 seconds with
speech playing, the transcript was identical with and without the screen recording, TaskBar's process
went from 5.3% to 6.2% of one core, and the recorder wrote every picture and lost no audio. That is one
short run and not a measure of an hour-long call, and its extra 0.9 points are far under the screen
row's 6 to 8%, so the runs are not to be added up. The microphone leveler adds work to the same
four-times-a-second pass and has no timer of its own; its cost was not measured separately.

How it stays there:

- **Nothing is sampled while the popover is closed**, with two exceptions: a meeting and a screen
  recording that you are making (next two bullets). Agent status arrives through file-system events
  and Claude Code hooks, not polling. CPU, memory, processes and containers are only read while you
  are looking at them; the same goes for devices, drives, ports, Git and token usage. Two light timers
  run while closed: a coalesced pointer check, four times a second, that backs up hover detection
  until the menu bar's own tracking has fired once, and, while clipboard history is on, a check of the
  pasteboard's change counter twice a second (the contents are read only when it moves).
- **The first exception is a meeting you start.** Capturing and transcribing a call cannot wait for a
  window to be open, so TaskBar works while you record, with the popover closed. It starts when you
  start a recording and stops when you stop it; the row above was measured on real recordings. Fed from
  audio files instead of live capture, the same meeting used 1 to 2% of one core.
- **The second is a screen recording you start.** It works from the moment the file opens until it is
  final: four times a second it writes the sound that has arrived (raising a quiet microphone and
  checking that it is still sending), every two seconds it checks that the window or display is still
  there, and every ten that the disk has room. While it runs the app also holds an activity with
  macOS, so that the system cannot put it into App Nap and slow the recorder down; the activity does
  not keep the display or the Mac awake. Once, about a third of a second after the stop icon appears,
  and once more if it was not on a screen then, TaskBar looks at where the icon landed. Nothing of that
  exists outside a recording, and the picker, which is only on screen while you choose, does not poll
  either.
- **Transcripts are read from the tail.** Session logs reach tens of megabytes; TaskBar reads the last
  few hundred kilobytes and re-reads only when a file changes. Scanning four sessions with 28 MB of
  logs takes about 12 ms.
- **No per-frame work in the interface.** Live gauges redraw once per sample, and the one looping
  animation runs in the window server through Core Animation rather than in the app. A screen
  recording does handle every frame it writes, which is what its row above measures.
- **No dependencies.** Only system frameworks, including a small Unix-socket HTTP client for the
  Docker API instead of a networking library.

## Install

Requirements: macOS 14 or later and the Swift 6.2 toolchain (Xcode 26 or its command line tools).
On-device dictation with the newest speech model and the on-device "Tidy up" need macOS 26.
**Meetings need macOS 26** too, because they use its `SpeechAnalyzer`. **Screen recording needs macOS
15**, because ScreenCaptureKit records the microphone only from there. On macOS 15 to 25 the Meetings
tab is shown for the screen recorder, with its controls above a note that meetings need macOS 26; on
macOS 14 the tab is not shown, there is no screen recording, and everything else works. The assistant
needs Claude Code installed and signed in.

```sh
git clone https://github.com/thomazzi98/task-bar.git
cd task-bar
make install        # runs the tests, builds TaskBar.app and copies it to /Applications
```

Prefer to try it first? `make run` builds into `dist/` and launches it from there.

Because you build it yourself, macOS does not quarantine the app. It is signed ad hoc; see
[Signing](#signing) if you want privacy permissions (microphone, system audio, screen recording) to
survive rebuilds.

## Using it

### Opening and closing

| Action | Result |
| --- | --- |
| Rest the pointer on the menu bar icon | Opens without taking keyboard focus |
| Click the icon, or press <kbd>⌃</kbd><kbd>⌥</kbd><kbd>T</kbd> anywhere | Opens ready for typing |
| Move the pointer away | Closes, if you only looked |
| Click inside, or start typing | Stays open until <kbd>Esc</kbd>, a click on the icon, or a click elsewhere |
| Click the pin | Stays open until you close it |

That last rule matters when writing: once you are typing a note the popover never disappears just
because the pointer wandered off.

A labelled rail on the left holds the destinations in four groups: Tasks and Notes; Links and
Clipboard; Agents and Meetings; Git, Calendar and System. Search, pin and Settings sit at its bottom.
**Settings › Tabs** hides the ones you do not use. Ask is a second segment inside System, beside
Overview.

### Keyboard

| Shortcut | Action |
| --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>T</kbd> | Show or hide TaskBar (global, configurable) |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>V</kbd> | New note by voice: opens a note and starts dictating (global, configurable; while a meeting records it shows a notice instead, because both need the microphone) |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> | Show or hide the meeting panel (global, configurable). Never starts or stops a recording |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>R</kbd> | Open the screen recording picker, stop the screen recording that runs, or give up one that is still starting (global, configurable, macOS 15). It starts nothing by itself: recording begins when you choose in the picker. See [Screen recording](#screen-recording) |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>A</kbd> <kbd>W</kbd> <kbd>S</kbd> <kbd>Z</kbd> <kbd>Q</kbd> <kbd>C</kbd> | **Only while a meeting is recording:** Answer, Say next, Screen, Catch up, Question (focus the panel's field) and Copy the last answer (global, configurable). See [Meetings](#meetings) |
| <kbd>⌘</kbd><kbd>1</kbd> … <kbd>⌘</kbd><kbd>9</kbd> | Switch tab, in the order of the rail |
| <kbd>⌘</kbd><kbd>N</kbd> | New task or note. On Meetings, the title of the next meeting |
| <kbd>⌘</kbd><kbd>F</kbd> | Search every task, subtask, note and meeting |
| <kbd>⌘</kbd><kbd>P</kbd> | Pin or unpin |
| <kbd>⌘</kbd><kbd>,</kbd> | Settings |
| <kbd>Esc</kbd> | Step back one level, then close |

Global shortcuts use the system hot-key API, so they need no Accessibility permission. Settings ›
Shortcuts lists them in two groups, "Always on" (which holds **Record or stop the screen**) and "Only
while recording".

### Dictation and "Tidy up"

Dictation always runs on-device. "Tidy up" is optional and uses whichever model is available:

| Engine | Needs | Notes |
| --- | --- | --- |
| **Apple Intelligence** | macOS 26 with Apple Intelligence turned on | On-device, free, offline. Used first when available. |
| **Claude, through Claude Code** | Claude Code installed and signed in | Runs `claude -p` with a small model. Uses your existing login, so there is no key to paste. No tools, no hooks, no saved session. |

If neither is available the button explains why, and everything else keeps working.
**TaskBar never requires an API key.**

### Meetings

Meetings need macOS 26. The first recording asks for the microphone, and the first time TaskBar listens
to the Mac's audio, for system audio (see [Privacy and data](#privacy-and-data)). Nothing else is
required: a title, a preset and the other side's name are all optional. With no Claude Code the
recording and the transcript work, and the assistant's buttons stay off and say why.

#### Starting

A recording starts from any of these, with a title you can change first (the calendar event's, or
"Meeting · Fri 27 Nov 14:30"):

| Where | How |
| --- | --- |
| The meeting panel | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> opens the **Ready** card; <kbd>Return</kbd> starts. With **Start recording when the panel opens** on in Settings, the shortcut starts at once. |
| The Meetings tab | The start card at the top: title, preset, language, live model, **Start recording**. <kbd>⌘</kbd><kbd>N</kbd> focuses the title. **Setup…** adds the earlier meeting to continue, the other party, some context, an answer style and files. |
| The menu bar icon | Right-click it, then **Start Recording**. |
| The calendar | **Record**, beside **Join**: in the next-event strip from five minutes before an event, and on events that are on now. The event's title names the meeting. |
| A shortcut of your own | **Start or stop recording** in Settings › Shortcuts. It has no default key. |

`taskbar://meeting` opens the Ready card and nothing more: no URL starts a recording.

The Ready card lists what a recording needs, and shows the list only when something wants attention:
the microphone, this Mac's audio, Screen Recording (for the **Screen** key), the speech model for the
language and Claude Code, which it asks whether it is signed in. Only the microphone is amber, because
only it stops a recording; the other rows are grey information ("Will ask when you start", "Not found:
answers are off, recording still works"). **Allow**, on the Screen row, asks for Screen Recording now,
so the key does not put a system prompt over a call later. **Sound check** plays a short sound to
confirm TaskBar can hear the Mac's audio. The Meetings tab's start card shows the microphone row too
when it is off, with its button. The microphone row's tooltip says that TaskBar listens to your
microphone even when the call app has you muted, and that **Don't transcribe my microphone** is what
stops the transcript.

macOS delivers system audio to an app only while something is playing, so on a quiet Mac nothing
arrives at all, and that is normal: a recording started before the call simply waits ("Waiting for the
other side…") and picks the call up when it plays. The sound check works on a quiet Mac and with the
output muted, because the capture is taken before the volume.

The first time the Meetings tab or the Ready card is seen, TaskBar starts downloading the speech model
for the language, once per language, which is one request. Three things are done without being asked:
that download; asking the Claude CLI whether it is signed in (`claude auth status --json`) whenever the
start card or the Ready card appears; and looking through the meetings folder once, when the app starts,
for a meeting a crash left half way. A recording that is getting ready says which step it is on ("Asking for the microphone…",
"Downloading the Portuguese speech model… 42%", "Starting…"), and **Cancel** stops it at once, so the
microphone is not held open, and removes the meeting that never started. The title comes from the
calendar event that is on or starts within five minutes, or "Meeting · Fri 27 Nov 14:30" made at the
moment of starting, however the recording was started.

#### During a call

The panel is where you read the answers. It appears whenever a recording starts, wherever you started
it (the Ready card, the Meetings tab, the menu bar, the calendar or a shortcut), and already while it
gets ready when that takes more than a second, with the step it is on and **Cancel**. It does not take
keyboard focus: only the idle Ready card does. Hide it with <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> or `×`, and bring it back with
the same keys or the **Panel** button on the recording strip. It floats above other windows on every
Space, and its buttons work without taking focus from the app you are in. Once you have hidden it
during a call, TaskBar does not bring it back by itself, so that nothing appears over a shared screen:
instead, when an answer arrives (or fails) while the panel is away, the menu bar icon gets a small blue
dot until the panel is shown again.

<p><img width="520" alt="The compact strip: the keys with their names, both meters, the language switch and the window buttons on top, the current answer across the whole width under them" src="docs/screenshots/meeting-panel-compact-light.png"></p>

- **Answer**, **Say next**, **Screen** and **Catch up** each carry the letter of their key. **Catch up**
  recaps the last five minutes, counted back from the moment you ask and not from the last line, so
  after a silence it still means now; **Catch up on the whole meeting** is in the `…` menu. **Answer**
  takes the newest open question or request from the other side and never an older one while a newer
  is open (if you have already answered it, it says so), and its card quotes the end of what they said,
  which is where the question is, and not the beginning. **Say next** gives one option. Pressing a key
  twice with nothing new said does not restart the answer. Every request carries the meeting time, and
  the assistant is told when your microphone stopped being transcribed or the meeting was paused, which
  the transcript cannot show by itself. Type anything else in the question field; the camera button beside
  it, or <kbd>⌥</kbd><kbd>Return</kbd>, sends the question with a screenshot of your screen. A new
  request replaces one still running, and the earlier answer stays in the history, marked as
  interrupted. `‹ 3 of 4 ›` steps through the answers; **Copy** copies one.
- **The compact strip** has two rows. The top one has the keys, both meters (a microphone and a speaker
  beside them), the **PT | EN** switch, the share glyph, the `…` menu, expand and hide. Under it the
  current answer runs across the whole width at your text size, three lines that grow to six when the
  answer needs them, with copy and previous and next. Anything but an Answer starts with its name
  ("Catch up · …"), the question it answered is its tooltip, and a chevron shows when there is still
  more; a click opens the full panel. Before the first answer it says what it is
  waiting for. **Question** (or its key) opens a one-line field inside the strip, which closes again
  after <kbd>Return</kbd> or <kbd>Esc</kbd> and leaves the strip the size it was. The strip is wider
  than the full panel because that row does not fit in 400 points.
- The transcript strip shows the last lines, each finished one on up to two lines. Words still being
  recognised end in "…", and a question from the other side gets a bar and a dot on **Answer**. A new
  answer closes the whole transcript if you had it open. Click the strip for the whole
  transcript.
- The `…` menu pauses, has **Don't transcribe my microphone** (the call still hears you; the panel
  says **Not transcribing me** in amber, or shows a slashed microphone where the strip is narrow),
  asks a **Question…**, recaps the whole meeting, moves
  the panel to another display, switches the **Live model** (the assistant restarts on the same
  conversation, and a question asked meanwhile waits for it), sets the text size, and has **Stop and
  summarize** (**Stop and save** when you turned the summary off), with no second click. `×` closes the
  panel and the recording goes on. While a [screen recording](#screen-recording) runs, the tooltips of
  **Not transcribing me** and of the microphone meter add that a running screen recording still records
  the microphone if its switch is on, since the two have switches of their own. While the meeting is
  paused and the screen is still being recorded, the panel says "The meeting is paused. The screen
  recording is still running." and the strip's mark says that pausing the meeting does not pause it.
- **PT | EN** changes the language of the call, and shows the new one only once the recogniser has it.
  The assistant is told on its next request, so **Say next** follows at once. If the English model has
  heard 20 seconds of speech and is unsure of almost all of it, the panel asks "This may not be English.
  Switch to Portuguese?" once.
- **Notices** say what is wrong and how to fix it: "Waiting for the other side…" in grey for as long as
  no audio has come from this Mac, then, if your microphone has spoken and a minute of this Mac's audio
  has arrived with nothing in it (which is what a capture macOS blocked looks like), an amber line with
  **Sound check** and **Open Privacy Settings**; "Mac audio: …" or "Microphone: …" with **Try again** or
  **Restart microphone**, which restart that side without stopping the meeting; a Claude that is not
  signed in with **Copy command** and **Retry**; "Claude is getting ready…" on a request made in the
  first seconds, and "Claude's usage limit is close." on the card.
- Once only, the panel says that on a single display sharing the whole screen can show it, and, on the
  first recording, that the key letters go with <kbd>⌃</kbd><kbd>⌥</kbd>.
- **Screen** sends the display that holds the window you are working in, without TaskBar's own
  windows. It needs Screen Recording, which you allow beforehand from the Ready card: during a call it
  never shows the system prompt, and without the permission its card says to turn it on after the
  meeting and reopen TaskBar.
- The menu bar icon becomes a waveform (with a slash while paused), never red. **Settings › Meetings**
  can add the timer next to it. While a meeting records, TaskBar's own notifications stay quiet: no
  agent banner, and calendar reminders arrive in Notification Center without a banner or a sound. A
  Mac going to sleep pauses the recording. After a sleep of up to ten minutes it resumes on wake; after
  a longer one it stays paused and says so ("Paused while your Mac slept (8 h).", with **Resume** and
  Stop, and the blue dot on the menu bar icon), so a lid closed at the end of a call does not start
  recording your next morning. A screen recording made during the meeting does not resume on wake:
  it stops when the Mac sleeps, and the panel says "The screen recording stopped when the Mac slept."
  until you dismiss it, since banners are held back during a meeting. Quitting TaskBar during a
  recording asks whether to stop and save it first.

| Shortcut | Action | Exists |
| --- | --- | --- |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>M</kbd> | Show or hide the panel. Never starts or stops a recording | Always |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>A</kbd> | **Answer** the newest open question or point made | Only while recording or paused |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>W</kbd> | **Say next**: a sentence to say now | Only while recording or paused |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>S</kbd> | **Screen**: send a screenshot and answer | Only while recording or paused |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Z</kbd> | **Catch up** on the last five minutes | Only while recording or paused |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Q</kbd> | **Question**: focus the panel's field | Only while recording or paused |
| <kbd>⌃</kbd><kbd>⌥</kbd><kbd>C</kbd> | **Copy the last answer** (a toast only if the panel is showing) | Only while recording or paused |
| none by default | Previous answer, Next answer, Transcribe my microphone on or off | Only while recording or paused, once you set a key |
| none by default | Start or stop recording, pause or resume, move the panel to the other display | Always, once you set a key |

The action keys are registered when a recording starts and released when it stops, so the rest of
the time other apps keep those key combinations. If macOS refuses one, its row in Settings says "In
use". With the panel focused:

| Key | Action |
| --- | --- |
| <kbd>Return</kbd> | Send the question and give focus back to the app you were in |
| <kbd>⌥</kbd><kbd>Return</kbd> | Send it with a screenshot of your screen |
| <kbd>Esc</kbd> | Give focus back without sending (on the Ready card, close it) |
| <kbd>⌘</kbd><kbd>[</kbd> <kbd>⌘</kbd><kbd>]</kbd> | Previous or next answer |
| <kbd>⌘</kbd><kbd>.</kbd> | Stop the answer being written |
| <kbd>⌘</kbd><kbd>C</kbd> | Copy the answer, when no text is selected |

#### After the call

**Stop** asks for a second click ("Stop and summarize", or "Stop and save" when you turned off
**Summarize when I stop**). The meeting is saved at once and the panel shows its closing card, which
can be closed whenever you like (hiding the panel with its shortcut or <kbd>Esc</kbd> closes it too, so
the shortcut always leads back to the Ready card), and **Start** works again straight away. The summary is a job on the
saved meeting, in a process of its own, so starting the next recording does not disturb it: the closing
card, the meeting's row and its page show "Writing the summary…" with the seconds so far and **Skip
summary**, which stops it and keeps the meeting as saved. It is written by the **Summary and
follow-up** model, in the same Claude session the live model answered in, so it knows the whole call;
**Summarize now** writes one later. It is asked to follow the length of the meeting, about one line of
summary per two minutes of conversation, and to put a single dash under a heading that would only
repeat another. On a 5-minute test meeting that took it from 903 to 672 words and from 15.3 to 11.8 s,
with every decision and action item kept (one run each). The meeting's date is given to it with the
weekday, so "next Friday" can be resolved. A recording is discarded only when it also came to nothing:
under 20 seconds, fewer than five words, no answers, no screenshots and nothing in its `recordings/`
folder. A meeting whose `recordings/` folder holds any file, finished or not, is kept, and the toast
says "Kept, because it holds a screen recording". A short test recording that was heard ("is it
hearing me?") is kept, and not summarized. The menu bar icon gets a green dot when the summary is
ready, until you have looked at the tab.

Open a meeting in the Meetings tab for **Summary**, **Transcript** and **Q&A**, and an "Ask about this
meeting…" field that goes through the same Claude session, so it knows the whole call; three chips
above it (**Draft the follow-up email**, **What did I commit to?**, **What is still open?**) send those
requests in one click, and every answer in **Q&A** has **Copy**. The action items are a list of their own, with the owner, the due date in your
region's format and the moment of the call, which a click opens in the transcript; so does any `[12:34]`
in the summary or an answer. **Add to Tasks** is at their heading. Search, in the tab and in ⌘F, finds
words in the summaries and transcripts and shows the line that matched; opening a match in a
transcript goes to that moment, and <kbd>Return</kbd> opens the first result.

The page's header has, left to right: **Open in Claude Code**, which runs the folder's `Open in Claude
Code.command` (it resumes the meeting's session in the system's default terminal, or starts a fresh one
in the same folder if the session is gone); a copy button, which copies the summary; the arrow, which
continues in a new meeting (see below); a trash button, which deletes the meeting in two clicks (it
moves the folder, with any screen recordings in it, to the Trash and removes its Claude session); and the
`…` menu. Edit the title in place to rename the meeting. The menu has:

- **Copy resume command** and **Show in Finder**, which do the job of the launcher by hand, in any
  terminal.
- **Copy transcript**.
- **Add action items to Tasks…**, which shows the list with your own items ticked and adds one task for
  the meeting with the chosen items under it, and **Save summary as note**. Both then become **Show in
  Tasks** and **Show note**.
- **Rename the other side…**, which changes the name in the document and in `transcript.md`, made again
  from the journal, and offers **Regenerate summary**, which tells the assistant the new name. It waits
  while a summary is being written ("Wait for the summary to finish, then rename.").
- **Regenerate summary**, or **Summarize now** for a meeting that has none.

While the meeting is open in a terminal, **Summarize now**, **Regenerate summary** and **Ask about this
meeting…** stop with "This meeting is open in Claude Code. Close it there first, then try again.": two
processes writing one conversation would corrupt it. Claude Code removes old sessions from its own
folder after its retention period (thirty days by default), so TaskBar keeps a copy of the meeting's
session in the meeting's folder (`.taskbar/claude-session/`) and puts it back before resuming, from
the app and from the launcher, unless Claude Code still has it. A meeting made before the launcher could
do that has the old one: the buttons in the app restore the copy all the same, and **Open in Claude
Code** writes the launcher again before it opens it. A folder that was moved resumes as it always did.

Links in a summary or an answer open only when they are `http` or `https`: what the assistant writes is
derived from what other people said and showed, and a `file:` link or another app's URL scheme does
nothing.

A meeting cut short by a crash or a power cut stays in the history as "Interrupted at 23:10" with
everything said until then, and **Summarize now** writes its summary. TaskBar looks for such meetings
once, when it starts: it puts them first in the tab and puts the green dot on the menu bar icon. Opening Claude Code in the
meetings folder itself (`~/TaskBar Meetings`) works across meetings: `INDEX.md` and `CLAUDE.md` there
say where to look.

#### Continuing a meeting

For "we talked about this today, tomorrow we continue": **Continue in a new meeting** on a finished
meeting prepares the next one with the title "*earlier title* (continued)" and the same preset,
language, other side and models, and shows the start card with a chip, "Continues: *earlier title*",
that you can remove. **Setup…** has a **Continues from** menu of the recent meetings (None by default),
so any of them can be continued without starting from its page.

When that meeting starts, the earlier `summary.md` and `transcript.md` are copied into its `context/`
folder as `previous-summary.md` and `previous-transcript.md`. If the earlier meeting was itself a
continuation, its `previous-summary.md` comes along as `earlier-summary.md`; transcripts are never
chained further back than one meeting. The assistant is told the earlier summary up front, reads the
transcript only when it needs to, and treats both as background: what is said in the new meeting wins
when they disagree. The earlier meeting is never changed. The new one records the link, and the two
pages show it as "Continued from *title*" and "Continued in *title*".

#### Presets

A preset is standing instructions for a kind of meeting: **Instructions** (who you are, what the
meeting is for, what you want from the assistant), an **Answer style**, a **Glossary** of names and
terms, your name and role, a default language, the other side's name, a **Live model**, **Files**, and
**Allow web search** (off unless you turn it on).

**Answer style** is optional. Without it the assistant leads with the answer, in one or two short
sentences you can say out loud, and adds one supporting point (a number, a name or a caveat) only when
the answer would be wrong without it. Write what
you want instead ("always three short bullets", "more formal and a bit longer", "the number first,
then the reason") and that wins. It reaches the assistant as its own element, apart from your
instructions, and **Setup…** has a field for a one-off style. Requests that ask for another shape (a
recap, action items, a follow-up email, the summary) keep it. Make them in **Settings › Meetings › Manage presets…** or from the preset menu on the
start card, and pick one per meeting. They are stored in `meeting-presets.json` next to your tasks.

Files you attach, to a preset or to one meeting with **Setup…**, are copied into the meeting's
`context/` folder. Small text files go to the assistant in full; it reads larger ones when it needs
them. The **Other side** field replaces "Them" in the transcript with that name, and the assistant is
told who it is.

#### Languages and the transcript

Brazilian Portuguese and US English, chosen per meeting with **PT | EN** (the Ready card remembers the
last one). **Settings › Meetings › Recaps and summaries in** sets the language of what the assistant
writes for you to read, and of the summary. What it suggests you say is always in the language of the
call.

Your microphone is **Me** and the Mac's output is **Them**, which is everyone on the other side, not
told apart. In a room with other people, **Me** includes them. With loudspeakers the microphone also
hears the other side; an echo filter keeps those words out of **Me**, and TaskBar shows a one-time hint
to use headphones, which give a cleaner transcript. What you say reaches **Say next** and **Answer**
about five seconds after you finish, even while the other side stays silent: the filter waits that long
to be sure your words are not their echo (an earlier build held them until the other side spoke again,
28 s in one test). While the other side has words still being recognised your words are held back as
before, so the echo stays out. A screen recording's microphone is not filtered but levelled, which is
a different job (see [Good to know](#good-to-know)). The recogniser runs in its fast mode, which shows
words about a second after they are said; its more accurate mode can take ten seconds or more in
Portuguese, so it is only reachable from a developer command (`--accurate` on
`--meeting-transcribe`).

**A wrong language.** A Portuguese call recorded with the English model produces English-looking
nonsense, and the recogniser's own confidence tells it apart. Measured with `--transcribe-confidence`
on four files made by macOS's voices (two Portuguese, two English, 14 to 23 seconds, technical
content): Portuguese read in English scored a mean confidence of 0.16 and 0.26, the same audio read in
Portuguese 0.89 and 0.96; English read in Portuguese scored 0.76 and 0.80, in English 0.90 and 0.96.
The first pair is far apart and the second is not (a hard recording of the right language can score
that low), so only the English model is watched: after 20 seconds of speech under 0.5 the panel offers
to switch to Portuguese. The reverse is not detected. These are synthetic voices on one Mac, so the
threshold sits well below anything the right language scored, and a real call may behave differently.

**English terms inside Portuguese.** The recogniser listens for one language per source, so in a
Portuguese meeting the English terms developers say mid-sentence come out as the Portuguese words they
sound like ("puro recuido em point" for "pull request do endpoint"). On eight test sentences, made with
macOS's Portuguese voice reading dense English terms (two of them with an English voice for the terms),
the recogniser wrote 15 of the 58 terms right. Giving it the terms did not help. The Speech framework's
`AnalysisContext` takes contextual strings and the analyzer keeps them, but the transcript came out the
same with and without a list of developer terms, and also with made-up names, in Portuguese and in
English, on macOS 26.7. So nothing is sent to it. What helps is the assistant: its instructions say
that these meetings are technical conversations with English terms in the middle of sentences, that the
recogniser writes them wrong, and that it should read each odd phrase as the term the topic calls for,
using the glossary, and answer with the real term. They also carry real examples of how the recogniser
writes such terms ("viatura e flag" for feature flag, "caixa" for cache, "voo dema" for roadmap, "paô"
for payload, "e-book" for webhook) and a list of terms to expect (deploy, rollback, hotfix, pull
request, backlog, endpoint, webhook, Kubernetes and others), and they ask it to keep the English term
in what it suggests you say ("faz o deploy", "dá rollback") instead of translating it.

Two measurements, on different sentences, so the numbers are not comparable with each other. The
first, before the examples and the list: on six sentences as the recogniser really wrote them, with
Claude Haiku 5.5, it resolved 25 of the 31 terms its questions depended on (20 without the
instructions about English terms) and said when it was unsure; Claude Sonnet 5.5 resolved the same 25.
The second, after them, with the real Claude CLI and Haiku 5.5 on 25 mangled terms: about 15 understood
before and about 21 after, three runs each. "hotfix" and "backend" were still missed. It still misses
what the recogniser mangled beyond recognition (it took "on-call" for a name and "payload" for
"payout"), so put the names and terms that matter in a preset's **Glossary**. These are handfuls of
sentences on one Mac, a rough measure and not a benchmark. Running a second recogniser in English on
the same audio, and giving the assistant both readings, fixed one term of the six sentences' misses
(TypeScript) and nothing else, because the English recogniser writes little of the Portuguese, so it
is not built.

#### The settings that matter

All in **Settings › Meetings**, except the shortcuts:

| Setting | Default | What it does |
| --- | --- | --- |
| Recaps and summaries in | Meeting language | The language of the assistant's recaps and explanations and of the summary. What you say aloud always follows the call's language |
| Live model | Claude Haiku 5.5 | The model for answers during a meeting. Faster models answer sooner. A meeting or a preset can pick another, and the panel's `…` menu switches it mid-call |
| Summary and follow-up model | Claude Sonnet 5.5 | The model for the summary and for questions asked after the meeting |
| Summarize when I stop | On | Writes the summary at Stop |
| Start recording when the panel opens | Off | Makes the panel's shortcut start a recording |
| Save meetings in | `~/TaskBar Meetings` | Transcripts, summaries, answers and screenshots are saved there, and so are screen recordings made during a meeting. The meeting itself never writes audio. Meetings already saved stay in the old folder and stop appearing here |
| Keep the panel on | Automatic | Which display a new meeting's panel opens on |
| Panel text size | M | The size of the answer in the panel and in the compact strip |
| Show the timer in the menu bar | Off | Adds the elapsed time to the icon |

Both model settings and the per-meeting picker offer the same list: the three **Latest** aliases
(Opus, Sonnet, Haiku, which the Claude CLI maps to whatever is current), the **Fable**, **Opus**,
**Sonnet** and **Haiku** families by version, **Claude Code default** (no `--model` at all, so Claude
Code uses what it is set to), and **Other…** for any model name you type. The list is a snapshot of
what the CLI accepts, since the CLI cannot list the models of an account. On a warm
process Haiku 5.5 answered a plain question in a median 0.9 s from the request to the last word and
Sonnet 5.5 in 1.7 s, with the first word at 0.6 and 0.8 s (eight runs each on one Mac, with the
default answer style, Claude CLI 2.1.332). **Answer** is slower to its first word: about 3.4 s on
Haiku 5.5, because the model reasons before it writes, where **Say next** and a typed question take
0.6 to 0.8 s. Switching the reasoning off through the CLI (`--thinking disabled`) made no difference
on Haiku 5.5 (three runs each), so nothing was changed. The summary is written at medium effort: on a
4.5-minute meeting that took 28 s to the first word and about 3,500 tokens, against 45 s and about
9,600 at the CLI's default.

### Screen sharing: what others can see

TaskBar does not hide the meeting panel from screen sharing, and nothing in the app says it does. macOS
no longer lets an app keep a window out of a capture: the panel asks for it, but Apple documents that
setting (`NSWindow.SharingType.none`) as "a legacy constant that macOS no longer uses". The panel is an
ordinary window, so what a share shows depends on what you share and on how the app that shares
captures it:

| You share | The panel is |
| --- | --- |
| A single window | not captured |
| Another display | not captured |
| The display the panel is on | **depends on how the sharing app captures** |
| Mirrored displays | on every one of them |

For the display the panel is on, the answer is not the same everywhere. On macOS 26.7 the app's own
share check did not capture the panel in a full-display capture through the system's own capture API,
while a control window did appear in it. Another app may capture differently, so do not count on that.
Sharing a window, or a display the panel is not on, is the sure way. Run the check below on your own
Mac rather than taking this table on trust. What TaskBar does about it:

- **It says where the panel is.** The icon in the panel's header, on the compact strip too, is grey
  and its tooltip reads "On *Built-in Display*" when you have several displays, "Can be visible if you
  share your whole screen" on one display, or "Displays are mirrored". The first recording on a single
  display also says it once, in a line you can dismiss.
- **It can move.** **Move to other display** is in the panel's `…` menu, in the menu bar icon's
  right-click menu, and on a shortcut you can set. It keeps the panel's relative position. **Keep the
  panel on** in Settings picks Automatic (the built-in display when there are several), a display by
  name, or where you left it.
- **It can check.** Click the header icon, then **Check what a full-screen share shows**. TaskBar
  captures the panel's display twice, with and without the panel, and reports whether the panel was in
  the capture, with a thumbnail that outlines it. It uses the system's own capture API and needs Screen
  Recording. The capture is not saved or sent anywhere.

Two things are in a full-screen share whatever you do: TaskBar's menu bar icon, which shows a waveform
while it records, and macOS's own microphone indicator (and, while a [screen recording](#screen-recording)
runs, its small stop icon, or the record mark on TaskBar's own icon when the stop icon had no room).
To keep the panel out of a share, share one window, or a display it is not on.

### Screen recording

Screen recording needs macOS 15 and works with or without meetings. The first time, macOS asks whether
TaskBar may record the screen. TaskBar shows no picker that time: it says to turn Screen Recording on in
System Settings › Privacy & Security and to reopen TaskBar, which macOS asks for once the permission is
given, and the next try opens the picker. The microphone is asked for the first time a recording is
made with it on; if it is refused the recording goes on without your voice and says so afterwards.

#### Starting a recording

Any of these opens the picker, and none records anything until you have chosen in it, which is why a
link can be one of them:

| Where | How |
| --- | --- |
| A shortcut | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>R</kbd> from any app. Change or clear it in Settings › Shortcuts (**Record or stop the screen**) |
| The menu bar icon | Right-click it, then **Record Screen…** |
| The Meetings tab | The **Record the screen** card, then **Record screen…** |
| The meeting panel | Its `…` menu, then **Record the Screen…** |
| A link | `taskbar://record-screen`. It does nothing while a meeting is being prepared, recorded or paused |

Opening the picker closes the popover, pinned or not, so that the picker opens over a quiet screen.
Pressing the shortcut again while the picker is open closes it. A second recording cannot start while
one runs or is being finished.

A link is the one way in that anything can use, which is why it is ignored during a meeting: a web
page or an app cannot put the picker over a call. The shortcut, the menus and the controls are for
that.

A start can be given up. While a recording is starting, which can wait on a permission prompt, the
shortcut, **Cancel Screen Recording** in the right-click menu and in the meeting panel's `…` menu, and
the **Cancel** button beside "Starting the recording…" on the Meetings tab each give it up. A cancelled
start leaves no file and no message.

#### Choosing

<p><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/screen-picker-region-selected-dark.png">
  <img width="640" alt="The picker over a made-up desktop, in Region mode: a rectangle with eight handles and its size, 348 × 144 pt, and the control bar with Display, Window and Region, the microphone and Mac audio switches, Record and close, a help line and the note that the recording will be saved with the meeting in progress" src="docs/screenshots/screen-picker-region-selected-light.png">
</picture></p>

The picker dims every display lightly and puts a small bar above the Dock on the display the pointer is
on. It takes the mouse and the keyboard without making TaskBar the frontmost app, so the windows you
are choosing among stay as they are. It opens in the mode you used last, with the last region already
drawn when that display is still there, and with the microphone and Mac audio switches as you left
them (both on the first time; both are remembered across launches). A one-line help under the buttons
says what a click does in the mode you are in.

| Mode | What is selected | What is recorded, with the sounds that are on |
| --- | --- | --- |
| **Display** | The display under the pointer | That whole display, and everything the Mac plays except TaskBar's own sounds |
| **Window** | The window under the pointer, outlined whole even where another window covers it. TaskBar's own windows, anything that is not an ordinary window (the menu bar, the Dock, overlays), windows an app keeps out of captures and windows under 40 points a side are not offered | That window, followed wherever it moves, and **only the sound of the app that owns it** |
| **Region** | A rectangle you drag on one display. It stays after you let go, with eight handles: drag a handle to resize, inside to move, outside to draw a new one. Its size shows beside it in points | That rectangle of the display, and everything the Mac plays except TaskBar's own sounds. Nothing starts when you let go, so you can adjust it first |

| Key | Does |
| --- | --- |
| <kbd>Esc</kbd> | Cancels, always |
| <kbd>Return</kbd> | Records what is selected (**Record** does the same, and says why when it cannot) |
| <kbd>1</kbd> <kbd>2</kbd> <kbd>3</kbd> | Display, Window, Region |
| <kbd>Tab</kbd> | The next mode; <kbd>⇧</kbd><kbd>Tab</kbd> the previous one |
| <kbd>M</kbd> <kbd>S</kbd> | The microphone and the Mac's audio, on or off. In Window mode the second is that app's sound |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | Move the region by a point; with <kbd>⇧</kbd>, by ten |

In Display and Window mode a click records; in Region mode <kbd>Return</kbd> or **Record** does. The
size beside a region is in points, and a Retina display records twice as many pixels. A rectangle
under about 48 points a side is not a region and is dropped, and a region never crosses two displays.
The picker closes by itself, recording nothing, if the displays change, you switch Space or another app
becomes active.

#### While it records

Nothing of TaskBar's is on screen. The picker is gone and nothing replaces it. The only sign is a
second, small icon in the menu bar next to TaskBar's: a circle with a stop square in it, which the menu
bar draws in its own colour, never red and never a coloured dot, because a red mark draws eyes during a
screen share. A click on it stops the recording, and its tooltip says so ("Stop the screen
recording"). It is a separate icon on purpose. TaskBar's own icon keeps opening the popover and showing
the meeting's waveform, and a click on it has to keep doing that; the stop icon does one thing. It is
in the menu bar only while a recording runs or its file is being finished.

If the menu bar has no room for the stop icon (a crowded bar, the notch), the system keeps it out of
sight, and a recording must not be invisible. About a third of a second after the icon is made,
TaskBar looks whether it is on a screen, and once more if it was not. If it still is not, TaskBar's
own icon carries a small circle with a dot beside its symbol for as long as the recording runs: also
monochrome, also never red. It is not a button. A click on TaskBar's icon opens the popover as always,
and you stop the recording with the shortcut, the right-click menu or **Stop** on the strip.

macOS draws its own screen recording indicator in the menu bar whenever any app records the screen.
TaskBar cannot hide it and does not try; the stop icon (or, when it has no room, the mark above) is all
it adds. When you open the popover, the
strip at the top of every tab says what is recorded, for how long, with **Stop**. During a meeting the
meeting's strip stays, with a small grey mark that says the screen is being recorded too. While the
meeting is paused the mark says that pausing the meeting does not pause the recording.

#### Stopping

Any of these stops it:

- A click on the stop icon, or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>R</kbd> again. While the recording is
  still starting, the shortcut and the menu items below cancel the start instead, and nothing is kept.
- **Stop Screen Recording, 2:14** in the menu bar icon's right-click menu (the time is worked out when
  the menu opens; nothing ticks for it), **Stop Screen Recording** in the meeting panel's `…` menu, or
  **Stop** on the strip and on the Meetings tab.
- The Stop in macOS's own recording control in the menu bar. TaskBar counts that as the recording
  ending from outside: the file is saved, a banner says "Recording stopped from the macOS menu bar.",
  and Finder is not opened.
- The end of the meeting it belongs to (see below).
- The Mac going to sleep. It stops and saves, and nothing restarts on wake. It says so ("The Mac went
  to sleep, so the recording stopped. What was recorded is saved.") in a banner, or in the panel
  during a meeting ("The screen recording stopped when the Mac slept."), and does not open Finder.
- Quitting TaskBar. It asks nothing: it finishes the file first and gives up waiting after eight
  seconds, and a file not finished by then is finished at the next launch.

While the file is finished the icon changes to a disabled circle with three dots and the strip shows a
small progress bar, then both go away. A recording made on its own is then shown in Finder (a setting,
on by default). One made during a meeting is not, so nothing pops up over a call. A short recording is
finished in about a tenth of a second. Finishing converts the crash-safe file into the final one
without re-encoding, which takes as long as the disk needs to copy it, and that was not measured on an
hour-long recording. A Stop does not wait for ever: it gives ScreenCaptureKit 20 seconds to stop and
the file 60 to close, and a file that could not be closed in time is left on the disk, finished at
the next launch, and the card says "Will be finished when TaskBar next starts". A meeting's Stop waits
much less for its recording (see below).

A recording also ends by itself, with what was recorded saved, when its window is closed or its display
is disconnected (TaskBar looks every two seconds), when the disk is nearly full, or when
ScreenCaptureKit reports an error. TaskBar then says so once with a banner, which is held back while a
meeting is live (the reason is written next to the recording in the meeting instead), and the list
shows the reason under that recording's row the next time you open it.

A recording that ended as asked can still be missing something, and the banner and the row say what:

- A microphone that stopped sending sound partway: "Your microphone stopped sending sound for about
  20 seconds during the recording, so your voice is missing there." The time is the total, rounded the
  way a person would say it (to five seconds, then to minutes), and it is said once the stops add up
  to five seconds or more (a pause of under three seconds is a late buffer and does not count).
- A voice that stayed very quiet: "Your voice was very quiet in this recording even after boosting it.
  Check Input volume in System Settings > Sound." It needs at least three seconds of speech that
  wanted more than the most the leveler may add (12 dB) and still ended well below where it aims
  (under about -32 dBFS), so someone who did not speak never gets it.
- For a window, "No sound from this app reached the recording." A window carries only its app's sound,
  and you chose that app, so silence from it is worth saying. A display or a region that carried no
  sound from the Mac says nothing, because that is a quiet Mac.

#### The file

A recording is one regular `.mp4`: H.264 (or HEVC if you chose it), the index at the front, and, when
any sound is on, **one** AAC track in which the Mac's audio and your microphone are already mixed.
Browsers and chat apps play only the first track, which is why there is one. With both sounds off
there is no audio track. The sound lands about 10 ms after the picture, with no drift over a 60 s
test. The mixed track is kept a little under full scale (97%), so that decoding the AAC does not clip
a loud moment.

It is named like `2026-11-28 1430 Safari.mp4`: when it started, then the display's name, the app's name
or `Region`, with a number added when the name is taken. A recording made on its own goes to
`~/Movies/TaskBar Recordings` (Settings can change that); one made during a meeting goes to that
meeting's folder.

While it records, the video is written as a QuickTime movie in small pieces, `<name>.recording.mov`,
beside where the `.mp4` will be, and it becomes the `.mp4` only when the recording stops. A crash or a
power cut keeps what was recorded up to about a second or two before. TaskBar finishes the file at its
next launch, in the recordings folder and in the folders of meetings, and tells you once. Recovery only
finishes files that are TaskBar's own partial recordings; anything else in the folder is left alone,
and so is the file a recording is writing right now.

#### With a meeting

The two can run together, in any order, and their audio captures are separate.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/meeting-detail-screen-recording-dark.png">
  <img align="right" width="300" alt="A saved meeting with two screen recordings above its summary, each with Open and Show in Finder; the second says the display was disconnected and that what was recorded is saved" src="docs/screenshots/meeting-detail-screen-recording-light.png">
</picture>

- **A recording that starts while a meeting is being recorded belongs to it.** The picker says so ("This
  recording will be saved with the meeting in progress"). The file goes to the `recordings/` folder in
  the meeting's folder, the meeting's page lists it with where it begins ("from 5:12"), its length and
  size and **Open** and **Show in Finder**, `meeting.json` records it, and **it stops when the meeting
  stops**: Stop asks the recording to finish, waits at most about five seconds for it (a short one takes
  a fraction of a second), then saves the meeting. A recording that finishes later is not lost: it is
  in the meeting's `recordings/` folder and the meeting's page and the list find it there, but
  `meeting.json` and the transcript never learn of it, so it has no "from" time and no transcript line.
  Stopping the recording by itself never stops the meeting.
- **The transcript says where the video begins.** `meeting.json` keeps `offsetSeconds` for each
  recording: where its first frame falls on the transcript's clock, which is not the difference of two
  dates, because the meeting's clock stops while the Mac sleeps. `transcript.md` gets a line at that
  moment, such as `_[5:12] Screen recording: recordings/<name>.mp4, 13:28_` (the file and its length),
  and the meeting's row says "from 5:12". A time in the transcript minus that offset is the moment in
  the video. Opening the video at a transcript line is not built (see the [Roadmap](#roadmap)).
- **A recording that was already running when a meeting starts stays on its own.** It is saved in the
  recordings folder and is not stopped by the meeting.
- **A meeting with a screen recording is never thrown away** as "nothing was said": while its
  `recordings/` folder holds any file, in any state, the meeting is kept. Deleting a meeting moves its
  recordings to the Trash with it, and says so.
- **The assistant cannot watch the video.** It is told that the meeting folder may hold videos it can
  neither see nor hear, and to say so in a few words when a request depends on one. In a meeting made
  from now on, the folder's `.claude/settings.json` also denies reading `recordings/`, and `CLAUDE.md`
  lists the folder and how to find a moment in a video. Earlier meetings keep the files they have.
- **Quitting** during both asks the meeting's question first, then finishes the recording.

<br clear="right">

#### The Screen recordings list

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/screen-recordings-dark.png">
  <img align="right" width="300" alt="The Screen recordings list: recordings by day with their length and size, one that belongs to a meeting, and amber notes under one that ended because its window was closed and one recorded without the microphone" src="docs/screenshots/screen-recordings-light.png">
</picture>

On the Meetings tab, **Screen recordings** under the **Record the screen** card lists the recordings,
newest first and by day: the ones in the current recordings folder and the ones saved with meetings,
which say **In meeting** and open it. Its header says so: files in a folder you used before are not
listed. The menu bar icon's right-click menu has **Screen Recordings** too: with the Meetings tab on it
opens the popover on this list, and with the tab off, where the list is not reachable, it opens the
recordings folder in Finder. <kbd>Esc</kbd> or the back bar returns. Each row has the name, the
time, the length and the size, and **Open**, **Show in Finder**, **Copy** (the file itself, to paste
into a chat or a mail) and **Delete**, which moves it to the Trash after a second click. A recording
that ended by itself, or came out without a sound you asked for, says why in amber under its row.

In a meeting's folder only real recording files, directly inside `recordings/`, are listed and acted
on: `meeting.json` can be edited by anyone, so a path that leads elsewhere, a symbolic link or a file of
another kind is ignored, and Open, Show in Finder, Copy and Delete check the file again just before
they act, since the rows are as old as the last read of the folder.

The list is read when the screen opens and when a recording ends while it is open; nothing watches the
folder, and lengths are read only for the rows on screen. On macOS 15 to 25 the card and the list are
on the Meetings tab above the note that meetings need macOS 26.

<br clear="right">

#### The recording settings

All in **Settings › Screen recording**, except the shortcut, which is in Settings › Shortcuts:

| Setting | Default | What it does |
| --- | --- | --- |
| Save recordings in | `~/Movies/TaskBar Recordings` | Where a recording made on its own is saved. A recording made during a meeting is saved in that meeting's folder instead |
| Detail | Sharp | **Sharp** keeps the display's own pixels, up to 3840 on the long side, so small text stays crisp. **Compact** keeps one pixel per point, about a quarter of the pixels on a Retina display and about a third of the file |
| Format | H.264 | **H.264** is the safest choice for other players and chat apps. **HEVC** makes files about two thirds the size, for players that have it |
| Frame rate | 30 | 15, 30 or 60. **15** makes smaller files and takes less work, for slides and calls (measured in [Light by design](#light-by-design)). The picture budget falls to about 65% and not to half, because each picture then carries more of a slide or a page of code by itself |
| Show the pointer | On | Draws the mouse pointer in the recording |
| Show TaskBar's own windows in recordings | Off | The popover and the meeting panel are left out of display and region recordings unless this is on |
| Show the file in Finder when a recording ends | On | Not for a recording made during a meeting: that one is listed in the meeting |

#### Good to know

- **Cost, measured** on a built-in 3024×1964 display at 30 fps, sharp H.264, both sounds on, macOS 26.7:
  about 6 to 8% of one core in TaskBar and 46 to 74 MB of memory, plus about 6 to 7% of one core in the
  system's `replayd`. At 15 frames a second the same kind of recording is smaller and lighter, measured
  on a moving test window only (see [Light by design](#light-by-design)). With no recording nothing
  runs.
- **Size, measured** on the same display: a mostly still screen is about 5 MB a minute (0.3 to 0.85 GB
  an hour is typical), and heavy motion over the whole display reached about 34 MB a minute (about 2 GB
  an hour at worst). Compact makes about a third of the size and HEVC about two thirds. A recording
  will not start with less than 2 GB free, and one that runs stops and saves itself when free space
  falls below 1 GB plus the size of the file so far, because finishing it writes a second copy before
  the first is removed. Free space is counted the way Finder shows it, with what macOS can free for you
  (caches, local snapshots) included, so a nearly full disk does not stop a long recording while Finder
  shows room.
- **Keyframes.** A keyframe is a place a viewer can jump to, and on a screen full of text it costs more
  than all the pictures between two of them. A video now has one at most 30 seconds of picture apart,
  and still one at least every ten seconds' worth of frames, so under motion it is every ten seconds,
  as before. Written offline with the recorder's own settings, a page of code with a clock and a
  blinking cursor went from 3.4 to 1.2 MB a minute. Live on this Mac that saving could not be
  reproduced, because ScreenCaptureKit kept sending full-rate frames for what was on screen: expect a
  file that is smaller on a truly still screen and unchanged with motion, and no particular number. The
  sizes above are from before this change, and live they did not move.
- **Sound.** A window recording carries only the sound of the app that owns the window, which is a
  ScreenCaptureKit rule. A display or region recording carries everything the Mac plays except
  TaskBar's own sounds.
- **Speakers or headphones.** With speakers, the microphone also hears what the Mac plays, so the file
  has the Mac's sound twice, the second a little later, as an echo. Headphones avoid it, and
  TaskBar cannot remove it.
- **A quiet voice is raised, and the echo is not.** The built-in microphone at its default input volume
  records speech well under the level of a call. TaskBar raises your voice by up to 12 dB toward about
  -22 dBFS, and only while the Mac's audio is quiet, which is when what the microphone hears can only be
  you. A plain gain, or an automatic gain control, would raise the speaker echo of a call by the same
  amount, so this one learns your level only in the quiet stretches, applies it only while the Mac
  stays quiet, and drops to no boost within about 30 ms of the Mac's audio becoming active. A voice
  that is already loud is left alone, nothing is ever made quieter, and it is always on, with no
  setting. The other side of that: while the Mac is playing, your voice is not raised, so you are
  quieter when you talk over the call than in a pause, and the room's noise between your words is
  raised along with your voice (a noisy room gets less boost, and the noise is held at or below -48
  dBFS). Measured with a played file standing in for a voice: about +8 dB on a quiet voice, and the
  call's echo unchanged within 1 dB. No real voice has been measured yet, so that is the result of a
  file and not of a person.
- **A window that is resized** while it is recorded keeps the size chosen at the start: the picture is
  scaled to fit, with black where the shape differs. A window that is minimized or hidden for the whole
  recording gives a file with sound and no picture, and TaskBar says so.
- **What is in the picture.** TaskBar's own windows are left out of display and region recordings
  unless you turn that on. The menu bar icons are part of the menu bar, so in a display recording
  TaskBar's icon and the stop icon are in the picture.
- **macOS has its say.** Its own recording indicator is shown whenever any app records the screen, and
  macOS may ask again, about once a month, whether TaskBar may keep recording the screen.
- **The picker is a window.** While you choose it is an ordinary overlay on every display, and, as with
  the meeting panel, whether a call that shares your screen shows it depends on the sharing app. Choose
  before you share, or share one window.
- **A screen that was off or locked** is not noticed: TaskBar says nothing if the display was asleep or
  locked for part of a recording. A notice for it is on the [Roadmap](#roadmap).
- **No pause, no countdown, one recording at a time**, and nothing of a recording is sent anywhere (see
  [Privacy and data](#privacy-and-data)).

### Tell people

TaskBar transcribes everyone on the call, not only you. Tell the other people before you start
recording, and check what your company's policy and your local law require; some places ask for every
participant's consent. The Ready card and the Meetings tab carry the reminder "Let people know you are
transcribing."

A screen recording is more than a transcript: with the sound on, it keeps the picture of what is on your
screen, the Mac's sound (the other people's voices, on a call) and yours, in a video file you can
share. The same advice applies, and the same policy and law. TaskBar shows no reminder for it and
nothing on screen while it runs, so telling people is up to you.

### Claude Code hooks

Without any setup TaskBar already lists your sessions and knows whether each is busy or idle, by
reading the session registry and transcripts under `~/.claude`.

Hooks make it **instant and precise**: Claude Code tells TaskBar the moment it asks for permission.
Install them with one click in **Settings › Claude Code › Install**, or from a terminal:

```sh
/Applications/TaskBar.app/Contents/MacOS/TaskBar --install-hooks     # --uninstall-hooks reverses it
```

The installer merges into `~/.claude/settings.json`, keeps every hook you already have, and saves a
timestamped backup first. It registers one tiny relay script for these events:

```jsonc
{
  "hooks": {
    "PermissionRequest": [
      { "hooks": [{ "type": "command", "async": true,
                    "command": "\"$HOME/Library/Application Support/TaskBar/hooks/taskbar-hook.sh\"" }] }
    ],
    "PostToolUse": [
      { "hooks": [{ "type": "command", "async": true,
                    "command": "\"$HOME/Library/Application Support/TaskBar/hooks/taskbar-hook.sh\" lite PostToolUse" }] }
    ]
    // …and Notification, Stop, UserPromptSubmit, SessionStart, SessionEnd,
    //    PermissionDenied, PostToolUseFailure. Print them all with --print-hook-settings.
  }
}
```

The [relay script](Sources/TaskBarCore/Claude/HookInstaller.swift) is about thirty lines of POSIX
shell. It writes the event to a spool folder that TaskBar watches. No network, no daemon. Every hook
is `async`, so it never slows Claude Code down, and it exits immediately when TaskBar is not running.
For events with large payloads it forwards only the session ID.

<details>
<summary>How a session's status is decided</summary>

Three signals are merged, because each one alone is incomplete:

| Signal | Strength | Weakness |
| --- | --- | --- |
| Hook events | Instant, and they say exactly which tool is asking | Optional; there is no "permission granted" event |
| Session registry (`~/.claude/sessions`) | Always there; reports busy, idle and waiting | Coarse; an internal format, parsed defensively |
| Transcript tail | Knows which tool call has no result yet | Written with a delay |

`PermissionRequest` flips a session to **Needs approval** immediately. It is cleared by the next hook
event from that session, or as soon as the registry moves on, which catches the case of approving a
command that then runs for minutes. An unanswered `AskUserQuestion` or plan review in the transcript
means **Needs your answer**. A turn that ended after TaskBar last showed you the list is **Finished**.

The whole decision is one pure function,
[`AgentStatusResolver`](Sources/TaskBarCore/Claude/AgentStatus.swift), covered by a table of tests.

</details>

### Calendar

TaskBar reads the calendars macOS already syncs. To see Google Calendar, add your Google account once
in **System Settings › Internet Accounts** and enable Calendars. Events are read-only.

### Automation

Any tool that can open a URL can drive TaskBar: Shortcuts, Raycast, Alfred, a shell script.

| URL | Effect |
| --- | --- |
| `taskbar://toggle`, `taskbar://open`, `taskbar://close` | Show or hide the popover |
| `taskbar://tab/agents` | Open on a tab: `tasks`, `notes`, `links`, `clipboard`, `agents`, `meetings`, `git`, `calendar`, `system`, or `ask` (System's Ask segment) |
| `taskbar://meeting` | Show the meeting panel's Ready card. It never starts a recording |
| `taskbar://record-screen` | Open the screen recording picker (macOS 15). It only opens the picker: nothing is recorded until you choose in it. It does nothing while a screen recording is under way, and nothing while a meeting is being prepared, recorded or paused |
| `taskbar://new-task?title=Call%20the%20bank` | Add a task without opening anything |
| `taskbar://new-note?text=…` | Add a note |
| `taskbar://new-prompt?text=…` | Add a prompt draft |

```sh
open -g "taskbar://new-task?title=Review%20the%20release%20notes"
```

URLs can only show the app or add content. Nothing can be deleted or read through them, and none can
start a recording: the screen recording link opens the picker, where the person chooses what to record,
and it is ignored during a meeting, so that a link cannot put an overlay over a call.

## Privacy and data

Everything stays on your Mac. The exceptions are "Tidy up" with the Claude engine, which sends the
note you asked to rewrite through your own Claude Code login, the Git tab's pull requests, which
the GitHub CLI fetches with your own `gh` login, and the meeting assistant, described below.

**Ask** also goes through your Claude Code login: each question sends a summary of this Mac's state
(process names, CPU and memory use, listening ports, container names, drives) and your recent messages
to Claude. Command-line arguments are never included. The conversation is kept in memory only. The
summary passes to Claude through a temporary file that is deleted as soon as the call ends.

**Meetings** use the audio only to transcribe it. The speech model runs on this Mac, and audio is held
in memory and never written to disk. What it keeps is text: the transcript, the summary, your
questions and the answers, the screenshots you send and the files you attach (a screen recording made
during the meeting is kept with them, and is described below). It lives in
`~/TaskBar Meetings/<date time title>/` (you can pick another folder in Settings), in folders only
your user can open. Text leaves the Mac only for the assistant, through your own Claude
Code login, and only at these moments:

- when a recording starts: the context you prepared, which is the title, the preset's instructions,
  answer style and glossary, your name and role, the other side, the text of small attached files,
  and, for a meeting that continues another, the earlier meeting's summary;
- when you ask something, with a key, a button or the question field: the transcript since the last
  request, the meeting time, a note if your microphone stopped being transcribed or the meeting was
  paused, your question, and a screenshot if you used **Screen**;
- when the summary is written: the transcript.

Between those moments nothing is sent. The assistant can also open the files in the meeting folder, so
anything in them can reach Claude (screen recordings aside, below), and with a preset that allows web
search what it searches for leaves the Mac as well. **Delete**, in a meeting's menu, moves the folder
(screen recordings included) to the Trash and removes the Claude Code session that belongs to it;
Claude Code keeps that session under `~/.claude/projects`, like any other.

```
~/TaskBar Meetings/2026-11-27 1430 Weekly sync/
├── transcript.md                  who said what, with times, and where a screen recording begins
├── summary.md                     written when you stopped
├── assistant.md                   what you asked and what it answered
├── CLAUDE.md                      tells Claude Code what this folder is, recordings/ included
├── Open in Claude Code.command    resumes the meeting's session
├── context/                       files you attached, the preset's text, and the earlier
│                                  meeting's summary and transcript when this one continues it
├── screenshots/                   what you sent with Screen
├── recordings/                    screen recordings made during the meeting, if any
├── meeting.json                   title, language, state, tokens used, each screen recording
├── .claude/settings.json          denies Bash, WebFetch and reading recordings/
└── .taskbar/                      the journal everything above can be rebuilt from
```

**Screen recordings** are made and kept on this Mac, and nothing sends them anywhere: no network is
involved. A recording is a video file with the picture of what you chose and, with the sounds on, the
Mac's audio and your voice. It is saved in `~/Movies/TaskBar Recordings` (Settings can pick another
folder), or in the `recordings/` folder of the meeting it was made during, which only your user can
open. TaskBar makes no thumbnails and never sends a recording. The meeting's assistant is told that
the folder may hold videos it can neither see nor hear, and in a meeting made from now on the folder's
settings also deny reading `recordings/`, which was checked against the Claude CLI (2.1.332): a read
is refused and a search finds nothing there. A meeting made earlier has no such rule. The line in the
transcript that names the file and its length is text, and goes with the transcript. A recording of a
real screen is as private as that screen was.

Your data is human-readable JSON in `~/Library/Application Support/TaskBar/`: `tasks.json`,
`notes.json`, `links.json`, `clipboard.json` (the clipboard history), `git-repos.json` and
`meeting-presets.json`. The files attached to presets are copied to `Meeting Presets/<id>/<file>` in
the same folder, so a preset keeps its files when the originals move; one that has gone missing is
skipped when a meeting starts, with a one-time notice ("Could not add …"). A task looks like this:

```jsonc
// tasks.json
{
  "schemaVersion": 1,
  "tasks": [
    {
      "id": "F826650A-9E20-4412-93E9-1B21A0A597A0",
      "title": "Launch the public beta #release",
      "notes": "## Goal\nPublic beta on **March 3**.",
      "priority": "high",
      "isDone": false,
      "createdAt": "2026-11-18T15:47:26Z",
      "children": [ /* subtasks, same shape */ ]
    }
  ]
}
```

Writes are atomic, and a file that cannot be read is moved aside as `tasks.corrupt-<date>.json`
instead of being overwritten.

Permissions are requested only when you first use the feature that needs them:

| Permission | Asked when you | Used for |
| --- | --- | --- |
| Microphone | Start dictating, start recording a meeting, or make a screen recording with the microphone on | On-device transcription of your voice, and your voice in a screen recording |
| System Audio Recording | Record a meeting or run a **Sound check**, the first time | Hearing the other side of a call, through this Mac's audio output |
| Screen Recording | Open the screen recording picker, press **Allow** on the Ready card, or use the screen-sharing check | Recording the screen, and the Mac's audio with it. Also a screenshot for the assistant, and the check that shows what a full-screen share includes |
| Calendars | Click **Connect Calendar** | Reading upcoming events |
| Automation | Use **Focus window** on a Terminal or iTerm2 session | Selecting the right tab |
| Notifications | Turn on alerts in Settings | Agent and event reminders, and the note that a screen recording ended by itself |
| Bluetooth | Open the System tab | Battery of Bluetooth LE keyboards and mice |

Nothing is requested at launch. Logs contain states and counts only, never the text of your tasks,
notes, prompts or meetings, nor the name of a window or an app you recorded.

## Architecture

Two Swift Package Manager targets, with a strict direction of dependency:

```mermaid
flowchart LR
    subgraph App["TaskBar — the app"]
        direction TB
        Shell["Menu bar shell<br/>NSStatusItem · popover panel · meeting panel · capture picker · stop icon"]
        Views["SwiftUI views"]
        VMs["View models<br/>@Observable, @MainActor"]
        Services["Services<br/>dictation · calendar · hot keys · focus<br/>meeting audio capture and transcription<br/>screen recorder"]
        Shell --> Views --> VMs --> Services
    end
    subgraph Core["TaskBarCore — pure logic, fully tested"]
        direction TB
        Models["Models · persistence"]
        Claude["Claude Code<br/>registry · transcripts · hooks · status<br/>streaming session"]
        Meetings["Meetings<br/>journal · transcript · folder · assistant"]
        Recording["Screen recording<br/>picker rules · phases · audio mixer · microphone leveler · files · recovery"]
        System["System · Docker · agenda · text"]
    end
    VMs --> Core
    Services --> Core
```

```
Sources/
├── TaskBarCore/            No UI, no AppKit. Everything here is unit-tested.
│   ├── Models/             TaskItem, Note, AgentSession
│   ├── Persistence/        JSONFileStore, TaskTree (pure tree operations), AppPaths
│   ├── Claude/             SessionRegistry, TranscriptParser, AgentStatusResolver, AgentScanner,
│   │                       HookEvent, HookInstaller, ClaudeStreamSession, ClaudeSessionArguments
│   ├── Meetings/           MeetingJournal, TranscriptAssembler, EchoFilter, ThemSettling, MeetingStore,
│   │   │                   MeetingFolderWriter, MeetingPreset, MeetingSummary
│   │   ├── Agent/          MeetingAgent, MeetingPrompt, RecordingGap
│   │   ├── Library/        MeetingHistory, MeetingDetail, MeetingExport
│   │   └── UI/             MeetingPhase, PanelPlacement, MeetingPreflight, ShareExposure, ShareCheck
│   ├── Recording/          CaptureSelection (the picker's rules), ScreenCoordinates, ScreenRecordingPhase,
│   │                       RecordingLifecycle, AudioMixer, MicrophoneLeveler, MicrophoneGapWatch,
│   │                       RecordingActivity, ScreenRecordingFiles, ScreenRecordingRecovery,
│   │                       ScreenRecordingLibrary, ScreenRecordingOutcome, ScreenRecordingResult
│   ├── Assistant/          AssistantPrompt, MachineReport, ProposedAction (the Ask screen)
│   ├── System/             SystemMetricsSampler, ProcessInspector, ProcessList
│   ├── Docker/             UnixSocketHTTP, DockerClient
│   ├── Git/, Links/,       GitClient, LinkBoard, ClipboardHistory, UsageScanner
│   │   Clipboard/, Usage/
│   ├── Agenda/             AgendaBuilder, MeetingLinkDetector
│   ├── Text/               TextPolisher, NoteChunker, MarkdownBlocks, ClaudeCLIPolisher
│   └── Support/            PopoverBehavior, DirectoryWatcher, Search, URLCommand
└── TaskBar/
    ├── App/                Entry point, composition root, settings, the self-test commands
    ├── MenuBar/            StatusItemController, PopoverPanel, MeetingPanel, CapturePickerController,
    │                       ScreenRecordingStatusItem (the stop icon)
    ├── ViewModels/         One per tab, plus the dictation and rewrite assistant, and ScreenRecordingViewModel
    ├── Services/           Dictation, calendar, hot keys, window focus, notifications
    │   ├── Meetings/       MeetingRecorder, MeetingSession, audio sources, screen capture
    │   └── Recording/      ScreenRecorder (capture, mixing, writer, finisher), CaptureCatalog
    └── Views/              One folder per tab, plus Ask (a System segment), MeetingPanel/, Recording/, shared components
```

A few decisions worth knowing about:

- **The popover's open/close rules are a pure state machine.**
  [`PopoverBehavior`](Sources/TaskBarCore/Support/PopoverBehavior.swift) knows nothing about AppKit.
  The controller feeds it events (pointer rested on the icon, became key, clicked outside) and
  performs the effects it returns. Hover, pin and focus rules are therefore covered by plain unit tests.
- **A non-activating panel instead of `MenuBarExtra`.** SwiftUI's `MenuBarExtra` cannot open on hover,
  and a regular window would steal focus from the app you are working in. The panel accepts typing
  without activating TaskBar.
- **Work stops outside SwiftUI.** A hidden window stops updating its views, so sampling is switched
  on and off by the composition root from the panel's real visibility, not by view modifiers.
- **The Claude Code integration assumes nothing.** The registry format is undocumented, so parsing is
  tolerant, and every signal is optional: with no hooks, or even no registry, the app degrades instead
  of breaking.
- **A second window for the call.** The popover closes when it loses focus, which is no use during a
  call, so the meeting panel is a second non-activating `NSPanel` with the same key routing. Where it
  sits is decided by [`PanelPlacement`](Sources/TaskBarCore/Meetings/UI/PanelPlacement.swift), a pure
  function over plain descriptions of the displays, and is remembered per display configuration.
- **The journal is the source of truth for a meeting.** Recognised speech is appended to a JSON Lines
  file, one event per line. The transcript, the echo-filtered view and what Claude has been told are
  derived from it and can be rebuilt, so a crash can damage only the line being written and an
  interrupted meeting can still be summarized.
- **One long-lived Claude process per meeting.** [`ClaudeStreamSession`](Sources/TaskBarCore/Claude/ClaudeStreamSession.swift)
  keeps a `claude` process running and talks to it over its `stream-json` protocol, one turn at a time,
  so an answer starts streaming without a cold start. The process gets a short list of read-only tools,
  no hooks, and the meeting's folder as its working directory; its session is an ordinary Claude Code
  session, which is what lets **Open in Claude Code** continue it.
- **Keys exist only while they are useful.** The five action hotkeys are registered when a recording
  starts and released at Stop, so they never take key combinations from other apps otherwise.
- **Degrade, never block.** No system audio means your side only, no Claude means a transcript without
  answers, and a dead assistant never stops the recording.
- **A screen recording has its own capture.** It is one ScreenCaptureKit stream for the picture, the
  Mac's audio and the microphone, on one clock, and it shares nothing with the meeting's audio capture,
  so the two run together without knowing about each other. A pure mixer in `TaskBarCore` places each
  source's buffers on one 48 kHz timeline by their timestamps and drains it four times a second, so the
  track has no holes and a quiet Mac still gets a full-length one.
- **The microphone is raised only while the Mac is quiet.**
  [`MicrophoneLeveler`](Sources/TaskBarCore/Recording/MicrophoneLeveler.swift) works on the
  microphone's lane inside the mixer, with the Mac's lane beside it as a side chain, in blocks of 10 ms
  aligned to the track and with no clock of its own, so mixing in pieces gives the same samples as
  mixing at once. It learns your level only where the Mac's audio is below -50 dBFS, never attenuates,
  and stops at 12 dB, so the speaker echo of a call is never raised with the voice.
- **App Nap is held off while it matters.** A recording has no window, which is the kind of work macOS
  may slow down after a few minutes, so
  [`RecordingActivity`](Sources/TaskBarCore/Recording/RecordingActivity.swift) holds a user-initiated
  activity from a successful start to every way out of the recording. It does not keep the display or
  the Mac awake.
- **A crash-safe file, converted at the end.** `AVAssetWriter` writes a fragmented QuickTime movie,
  because that is what survives a crash, and the file is remuxed to a regular `.mp4` without
  re-encoding when the recording stops. What recovery may delete is a pure function of facts that were
  read ([`ScreenRecordingRecovery`](Sources/TaskBarCore/Recording/ScreenRecordingRecovery.swift)): a
  file it could not read is never a reason to remove it.
- **What the stop icon and the shortcut do is a pure reducer.**
  [`ScreenRecordingPhase`](Sources/TaskBarCore/Recording/ScreenRecordingPhase.swift) decides what one
  press does while choosing, starting, recording and finishing (while starting, it gives the start up),
  and whether TaskBar's own icon needs the record mark, so a shortcut and a click arriving twice change
  nothing. The picker is the same kind of thing:
  [`CaptureSelection`](Sources/TaskBarCore/Recording/CaptureSelection.swift) is fed pointer and key
  events and says what to draw and what was chosen.

## Development

```sh
make test          # unit tests
make check         # what CI checks: warnings as errors, tests, the assembled bundle
make app           # test, build and assemble dist/TaskBar.app
make run           # build (skipping tests) and launch
make screenshots   # re-render docs/screenshots with sample data
make help          # everything else
```

The build is a [single script](scripts/build.sh): `swift build`, assemble the bundle, `codesign`.
There is no Xcode project, though opening `Package.swift` in Xcode works fine.

The GitHub Actions workflow is paused by default, because hosted macOS runners are billed and this
is a personal project. `make check` runs the same steps on your Mac. To run the workflow anyway,
start it by hand from the Actions tab, or set the repository variable `CI_ENABLED` to `true` to
bring back the runs on every push and pull request.

The tests (about 1,700) run in a couple of seconds and include the real hook relay script executed against
a throwaway home directory, the socket client talking to an in-process server, and the streaming Claude
client talking to fake `claude` executables (shell scripts written into a temporary folder). None of
them calls the real `claude`, the network, the microphone or the screen.

**Self-test commands.** The app binary doubles as a diagnostic tool that runs the same code as the UI:

```sh
TaskBar=dist/TaskBar.app/Contents/MacOS/TaskBar
$TaskBar --agents                              # the Claude Code sessions TaskBar sees
$TaskBar --system                              # one reading of CPU, memory, processes, Docker
$TaskBar --calendar                            # calendar access and upcoming events
$TaskBar --ports                               # listening TCP ports, their owners and scope
$TaskBar --drives                              # mounted volumes with free space and flags
$TaskBar --devices                             # connected peripherals and battery levels
$TaskBar --usage 7d                            # Claude Code token usage (today, 7d, 30d, all)
$TaskBar --git /path/to/repo                   # branch, changes, commits, branches, pull requests
echo "rough notes…" | $TaskBar --polish note   # run "Tidy up" from a pipe
$TaskBar --transcribe memo.m4a --locale pt-BR  # the dictation engine on an audio file
$TaskBar --ask "Why is my CPU so high?"        # the Ask assistant once: the snapshot it gets, then its answer
```

The meeting commands run the same code as the Meetings tab. The ones that start `claude` use your Claude
Code login and spend its tokens.

```sh
$TaskBar --meeting-doctor                         # speech models, permissions, devices; prompts for nothing
$TaskBar --meeting-ask <folder> [--question "…"]  # the assistant once, working in a meeting folder
                                                  #   (--action answer|say|recap… asks without a question)
                                                  #   [--instructions "…"] [--answer-style "…"] [--context-file f]
                                                  #   send the opening context first, as the app does (a text file
                                                  #   up to 16,000 bytes whole, other files only named);
                                                  #   --dry-run --show-prompt prints the prompt
$TaskBar --meeting-summarize transcript.md        # a transcript file to a summary on standard output
$TaskBar --meeting-transcribe --me me.m4a [--them them.m4a] [--realtime]   # the recorder on audio files
                                                  #   [--at 8:pause] [--at 8:restart-me=2]  press its buttons, twice at once
                                                  #   [--trace]  once a second, how many turns the assistant would be
                                                  #   sent and how many segments the echo filter still holds back
$TaskBar --meeting-render segments.jsonl          # a journal as transcript.md would show it
$TaskBar --meeting-simulate --me me.m4a [--them them.m4a] [--ask-at 30:answer]   # a whole meeting, in real time
                                                  #   [--model m] [--summary-model m] [--continue <meeting folder>]
```

The screen recording commands run the same code as the picker and the recorder. These four capture
nothing and need no bundle; the ones that record are in the table below them.

```sh
$TaskBar --screen-pick [--auto-cancel <seconds>]  # the real picker on every display; prints what you chose. Records nothing
$TaskBar --screen-inspect file.mp4 [--pattern]    # tracks, durations, layout and size of any video; whether every picture decodes,
                                                  #   its keyframes and the longest gap, and whether jumps to five places decode
$TaskBar --screen-recover <folder>                # finish the *.recording.mov files a crash left in a folder
$TaskBar --screen-mix-check                       # the audio conversion and mixing, and the microphone leveler on
                                                  #   synthetic speech, an echo and keystrokes
```

The commands that capture real audio or the screen need the bundled app, so macOS asks for microphone,
system audio and Screen Recording on behalf of TaskBar and not of the terminal. Run them through
`open -W -n dist/TaskBar.app --stdout … --stderr … --args …`, for example:

```sh
open -W -n dist/TaskBar.app --stdout /tmp/out.txt --stderr /tmp/err.txt --args --mic-check --seconds 5
cat /tmp/out.txt /tmp/err.txt
```

| After `--args` | What it does |
| --- | --- |
| `--mic-check [--seconds <n>]` | Captures the microphone |
| `--system-audio-check [--variant a\|b] [--seconds <n>]` | Captures the Mac's audio and reports what it heard. A refused permission shows up only as silence |
| `--meeting-record --seconds <n> [--language pt-BR\|en-US] [--out <directory>]` | Records a real meeting for that long |
| `--screen-capture-check [--out <file.jpg>]` | Takes the screenshot the assistant would get and prints its size |
| `--share-check` | Captures the display with and without a stand-in panel and prints what the capture contains |
| `--screen-targets [--titles]` | Lists the displays and windows ScreenCaptureKit offers, with their ids, frames and scale |
| `--screen-record (--display <id>\|main \| --window <id> \| --region <x,y,w,h>) [--seconds <n>] [--pattern]` | Records for real and prints the picture size, what each audio source delivered, the file's tracks, whether it is fragmented, megabytes a minute, TaskBar's CPU and memory, and why it ended. `--pattern` records a small moving window of TaskBar's own that flashes once a second while a quiet click plays, then finds both in the file and prints the audio and video offset at the start and at the end. `--fps 15\|30\|60` sets the frame rate. `--pattern-still` draws a page of fine detail that barely changes instead (`--pattern-frozen`, none at all), to see the keyframes at work. `--tune-no-leveler` leaves the microphone as captured, to compare with the leveler, and `--play-voice <file>` plays a file from TaskBar's own process, whose sound the recording keeps out of the Mac's audio, so only the microphone hears it: a stand-in for a voice. `--stop-during-start <s>` stops during a slow start and reports that nothing is left recording, and `--recover-during <s>` runs recovery over the recording's own folder and shows that it leaves the file being written alone |
| `--screen-flow [--pattern] [--seconds <n>] [--sleep] [--meeting <audio-file> [--hung-recorder]]` | The whole feature without a click, driven through the app's own view model: the recording, the stop icon appearing and going, the file, the list, and what sitting idle costs afterwards. Every run of a recording on its own first gives up two starts, as the shortcut does, and checks that nothing is left. `--sleep` stops it the way a sleeping Mac does and checks that it is told as one you did not stop. With `--meeting` it runs a simulated meeting and checks that the recording stops with it and lands in its folder; with `--hung-recorder` the recording's stop takes 14 s, and it checks that the meeting's Stop waits only about 5 s, that the meeting is kept and that the recording is left to finish |

`--help` lists every option of every command. A recording of your real screen is private, so use
`--pattern` to look at pictures. Without `--out`, `--screen-record` writes to a temporary folder and
deletes the file afterwards, and `--screen-flow` deletes what it records.

To see the live-data screens (System, Usage, Git, Links, Clipboard) rendered from your own Mac, run
the app through `open`, so macOS asks for Bluetooth on the app's behalf rather than the terminal's:

```sh
open -W -n dist/TaskBar.app --args --render-live /tmp/taskbar-live
```

**A scratch data folder.** Point the app somewhere else to experiment without touching your data:

```sh
TASKBAR_DATA_DIR=/tmp/taskbar-playground dist/TaskBar.app/Contents/MacOS/TaskBar
```

`TASKBAR_CLAUDE_DIR` (or Claude Code's own `CLAUDE_CONFIG_DIR`) does the same for `~/.claude`. Meetings
are saved in a `Meetings` folder inside the scratch folder, or wherever `TASKBAR_MEETINGS_DIR` points,
unless you chose a folder in Settings. Screen recordings made on their own go to a `Recordings` folder
inside it, or wherever `TASKBAR_RECORDINGS_DIR` points, unless you chose one in Settings.

**Logs.**

```sh
log stream --level debug --predicate 'subsystem == "io.github.thomazzi98.taskbar"'
```

### Signing

macOS ties privacy permissions to the code signature. An ad-hoc signature changes with every build, so
macOS asks for the microphone, system audio, screen recording and calendar again after a rebuild. To
keep them, give every build the same identity. The quickest way needs no Apple account:

```sh
scripts/setup-signing.sh      # once: a self-signed certificate in its own keychain
make app                      # every build from now on is signed with it
```

The script never touches your login keychain and asks for no password. It keeps the certificate in
`~/.taskbar-signing`, and `scripts/setup-signing.sh --remove` undoes everything. The certificate is
self-signed, so it is for running your own builds, not for distributing the app.

If you have a developer identity, use it instead (it also gets the hardened runtime):

```sh
CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)" make app
```

`CODESIGN_IDENTITY=-` forces an ad-hoc signature.

## Roadmap

- Per-app volume mixer. Feasible on macOS 14.2+ with Core Audio process taps, but it means routing
  other apps' audio through TaskBar in real time, so it will ship as an opt-in experiment.
- Whisper as an alternative engine, for dictation and for meetings that mix Portuguese and English:
  the system recogniser listens for one language and writes rarer English terms by ear.
- Dictation and **Tidy up** on every text field in TaskBar (tasks, notes, links, meeting context), not
  only where they are today.
- Due dates and reminders for tasks.
- Screen recording, next steps: pause and resume, a short countdown before it starts, and a window
  recording that follows the window when it is resized (today it keeps the size chosen at the start).
  Also opening the video at a transcript line (the transcript says where each video begins, and
  nothing yet jumps there), one gesture that starts a meeting and a screen recording together, and a
  notice when the screen was off or locked during a recording.
- A phone or second-device view of the assistant's answers.
- Answering automatically when the other side asks a question.
- Telling remote speakers apart. Everyone on the other side is **Them** today.
- Notarized releases and a Homebrew cask.

Ideas and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE) © 2026 Rafael Thomazzi
