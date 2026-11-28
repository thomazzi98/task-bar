# Changelog

All notable changes to TaskBar are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.3.0] - 2026-11-28

### Added

- **Meetings** tab and meeting assistant (macOS 26). A recording captures the microphone ("Me") and the
  Mac's audio output ("Them") and transcribes both on this Mac with the system speech model, in
  Brazilian Portuguese or US English. Audio is never written to disk.
- **The meeting panel**, a second floating window for use during a call: the assistant's answer with
  history, **Answer**, **Say next**, **Screen** and **Catch up** buttons, a question field, a live
  transcript strip, a compact mode, and text size and opacity settings. It appears whenever a recording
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
- **Short answers, and a say in their shape.** The assistant now gives the answer itself in one or two
  natural sentences, in the language of the call, with no preamble, and adds a detail only when the
  answer would be wrong without it. A preset's new **Answer style** (and a field in **Setup…**), sent as
  its own `<answer_style>` element, overrides that: "three short bullets", "more formal". Recaps, action
  items, the follow-up email and the summary keep their own shapes. The first words still show up in
  about a second; thinking cannot be switched off on the 5.5 models, and the flags tried (see
  `ClaudeSessionArguments`) did not make them faster.
- **English terms inside Portuguese.** The recogniser listens for one language per source and writes the
  English terms developers say mid-sentence as Portuguese words that sound like them. Contextual strings
  for `SpeechAnalyzer` changed nothing in the transcript on macOS 26.7 (eight test sentences, made-up
  names, both languages), so none are sent. The assistant is told to read such terms as the technical
  term the topic calls for, using the glossary, and the summary writes them in their English form. On
  six mangled sentences Claude Haiku 5.5 resolved 25 of 31 terms against 20 without that instruction,
  and Claude Sonnet 5.5 25 of 31. A second recogniser in English was measured and not built: it fixed
  one term of the misses.
- **Continue in a new meeting.** A finished meeting prepares the next one with "(continued)" in the
  title, the same preset, language, other party and models, and a removable chip; **Setup…** has a
  **Continues from** menu. The earlier summary and transcript are copied into the new meeting's
  `context/` (`previous-summary.md`, `previous-transcript.md`, and `earlier-summary.md` one level
  further back), the opening message carries the earlier summary, and both pages show the link. The
  earlier meeting is never written to.
- **Leaving a wait**: **Cancel** while a recording is getting ready, and **Skip summary** while the
  summary is being written, which saves the meeting as it is.
- **Summary** when a recording stops: decisions, action items with owners and dates, open questions,
  risks and next steps, written in the meeting's language or the one chosen in Settings. **Summarize
  now** covers an interrupted meeting; **Regenerate summary** rewrites one.
- **Meeting folders** in `~/TaskBar Meetings/` (configurable): `transcript.md`, `summary.md`,
  `assistant.md`, screenshots and attached files, with a `CLAUDE.md` and an `Open in Claude Code.command`
  launcher. **Open in Claude Code** continues the meeting's session; **Delete** moves the folder to the
  Trash and removes the Claude session.
- **After a meeting**: history with search, a detail view with Summary, Transcript and Q&A, questions
  asked afterwards through the same session, action items added to Tasks as one parent task with
  children, and the summary saved as a note. Search (⌘F) now covers meetings.
- **Presets** with instructions, an answer style, a glossary, your name and role, a default language, the
  other party's name, a live model, files and an opt-in web search, plus per-meeting setup of the other
  party, context, answer style and files.
- **Starting a recording**: ⌃⌥M and Return, the Meetings tab, the menu bar icon's right-click menu, a
  **Record** button beside **Join**, or a shortcut of your own. `taskbar://meeting` opens the Ready card
  and never starts a recording.
- **Shortcuts**: ⌃⌥M always; ⌃⌥A, ⌃⌥W, ⌃⌥S, ⌃⌥Z and ⌃⌥Q (Answer, What do I say, Screen, Catch me up,
  Ask) registered only while a recording runs; no default for start or stop, pause or resume, and moving
  the panel. Settings › Shortcuts groups them as "Always on" and "Only while recording".
- **Screen sharing awareness**: the panel says which display it is on and when a share would include it,
  can move to another display, and has a check that captures the display with and without the panel.
  The app does not claim the panel is hidden from a share, because macOS no longer lets an app do that.
  Screen Recording is requested only for **Screen** and that check.
- **Preflight and sound check** on the Ready card (microphone, the Mac's audio, speech model, Claude
  Code), a one-time hint to use headphones with speakers, and an echo filter that keeps the other side's
  words out of "Me".
- The menu bar icon becomes a waveform while recording, with a green dot for a summary you have not
  seen and an optional timer. A recording strip replaces the next-event strip on every tab. Sleep pauses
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
  `--ask-at` steps can ask, switch the model, pause and resume.

### Changed

- Navigation is a labelled side rail on the left, with search, pin and Settings at its bottom, instead of
  the icon row. The popover is 480 pt wide: the 60 pt rail and the 420 pt content column. ⌘1…⌘9 follow
  the rail's order.
- **Ask** lives in System, as a second segment beside Overview, not as a tab of its own.
  `taskbar://tab/ask` still opens it, and Settings › System can hide it.
- Shortcut settings moved into their own section, Settings › Shortcuts.
- "No work while the popover is closed" now has one exception, a meeting being recorded. A real
  recording with the live microphone and system audio measured 4.6% of one core and 41 MB.
- The GitHub Actions workflow is paused by default, because hosted macOS runners are billed. Run it by
  hand from the Actions tab, or set the repository variable `CI_ENABLED` to `true` for runs on every
  push and pull request.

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
