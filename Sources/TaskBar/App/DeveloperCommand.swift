import Foundation
import TaskBarCore

/// Headless commands for checking the app's building blocks from a terminal, without the UI.
///
/// They run the same code paths as the app, which makes them handy for bug reports and for
/// verifying a build:
///
///     TaskBar.app/Contents/MacOS/TaskBar --agents
///
/// This type parses the arguments and dispatches; `DeveloperReports` does the work and prints.
@MainActor
enum DeveloperCommand {
    case help
    case agents
    case system
    case calendar
    case printHookScript
    case printHookSettings
    case installHooks
    case uninstallHooks
    case polish(style: PolishStyle, preference: PolisherPreference)
    case transcribe(file: URL, locale: Locale)
    case transcribeConfidence(file: URL, locale: Locale)
    case renderSnapshots(directory: URL)
    case renderLive(directory: URL)
    case ports
    case drives
    case devices
    case tokenUsage(period: UsagePeriod)
    case git(path: String)
    case ask(question: String)
    case meetingAsk(MeetingAskOptions)
    case meetingSummarize(MeetingSummarizeOptions)
    /// The command was recognised but its arguments are unusable. Reported, instead of starting the app.
    case usageError(String)
    case meetingAudio(MeetingAudioCommand)
    case meetingSimulate(MeetingSimulateCommand)
    case screen(ScreenCommand)
    case screenRecording(ScreenRecordingCommand)
    case screenFlow(ScreenFlowCommand)
    case taskReminders(TaskRemindersCommand)
    case meetingRemote(MeetingRemoteCommand)
    case dictation(DictationCommand)
    case whisper(WhisperCommand)

    static let usage = """
    TaskBar — menu bar productivity app. Run without arguments to start the app.

    Self-test commands:
      --agents                         List the Claude Code sessions TaskBar can see.
      --system                         Print one reading of CPU, memory, processes and Docker.
      --calendar                       Show calendar access and the next week's events.
      --install-hooks                  Install the Claude Code hooks (same as the Settings button).
      --uninstall-hooks                Remove the Claude Code hooks.
      --print-hook-script              Print the hook relay script.
      --print-hook-settings            Print the settings.json fragment that registers the hooks.
      --polish <note|prompt|title|context>
                                       Rewrite text from standard input with "Tidy up".
          [--engine auto|apple|claude]
      --transcribe <audio-file>        Transcribe an audio file with the dictation engine.
          [--locale <bcp47>]
      --transcribe-confidence <audio-file> [--locale <bcp47>]
                                       The same with the meeting's options, printing the mean
                                       confidence the recogniser reports. Run it on one file in the
                                       right and the wrong language to compare.
      --render-snapshots <directory>   Render every screen with sample data to PNG files.
      --render-live <directory>        Render the live-data screens from this Mac to PNG files.
                                       Run through `open -W -n TaskBar.app --args ...` so macOS
                                       asks for Bluetooth on behalf of the app, not the terminal.
      --ports                          List the TCP ports that are listening, with their owners.
      --drives                         List the mounted volumes with their space and flags.
      --devices                        List connected peripherals and their battery levels.
      --usage [today|7d|30d|all]      Summarise Claude Code token usage (default 7d).
      --git <path>                     Summarise the Git repository at that path.
      --ask "<question>"               Ask the Mac assistant once: print the snapshot it would get,
                                       then its answer and proposed actions. Never runs an action.
      --meeting-ask <folder>           Ask the meeting assistant once, working in <folder>, and print
          [--question "<text>"]        the answer as it streams. Timings, token use and the command
          [--action answer|say|recap|explain|actions|email]   that continues the conversation in
          [--transcript <file>]        Claude Code go to standard error. --transcript is sent as the
          [--screenshot <image>]       new part of the transcript. --dry-run prints the command line
          [--session <uuid>]           and the message instead of running them.
          [--model <name>|default] [--language pt-BR|en-US] [--dry-run]
          [--instructions "<text>"] [--answer-style "<text>"] [--glossary "<text>"]
          [--other-party "<name>"]
          [--context-file <file>]... [--show-prompt]
                                       --model takes haiku, sonnet, opus, any model name (such as
                                       claude-sonnet-5-5), or default: no --model argument, so Claude
                                       Code uses what it is configured for. The model the CLI
                                       reported is printed. Without it, claude-haiku-5-5, the
                                       default for live answers. --instructions, --answer-style,
                                       --glossary, --other-party and --context-file send the meeting context
                                       first, as the app does when a meeting starts (a text file up to
                                       16,000 bytes is included whole, anything else is only named).
                                       With --dry-run, --show-prompt also prints
                                       the system prompt.
      --meeting-summarize <file>       Summarise a transcript file in a fresh session that works in
          [--language pt-BR|en-US]     the file's folder. The Markdown goes to standard output.
          [--model <name>|default]    (default claude-sonnet-5-5, the summary model)
      --meeting-doctor                 Check what a meeting needs: speech models, permissions, devices.
                                       Prompts for nothing and captures nothing.
      --meeting-transcribe --me <audio-file> [--them <audio-file>] [--language pt-BR|en-US]
          [--them-language <lang>] [--them-offset <seconds>] [--realtime] [--trace] [--accurate]
          [--drop <from>-<to>]... [--at <seconds>:<action>]... [--out <directory>]
                                       Run the meeting recorder on audio files. Prints the transcript;
                                       latencies and load go to standard error. --drop loses a stretch
                                       of both files, as a device restart would. --at acts on the
                                       recording: pause, resume, mute, unmute, language[-me|-them]=<lang>,
                                       restart-me[=n], restart-them[=n] (n presses at once, as a
                                       double click on "Restart microphone" does).
                                       --accurate asks the recogniser for its slower, more accurate mode,
                                       which the app itself never uses.
      --meeting-render <segments.jsonl> [--no-echo-filter]
                                       Render a journal as transcript.md would show it.
      --meeting-simulate --me <audio-file> [--them <audio-file>] [--language pt-BR|en-US]
          [--them-language <lang>] [--ask-at <seconds>:<action>]... [--no-summary]
          [--auto-answer] [--skip-summary-after <seconds>] [--continue <meeting folder>]
          [--then-me <audio-file> [--then-them <audio-file>]]
          [--model <name>|default] [--summary-model <name>|default] [--out <directory>]
                                       Run a whole meeting from audio files, in real time, with the
                                       real session: transcript, the assistant's answers at the given
                                       times (answer, say, recap, explain, actions, question=<text>,
                                       or model=<name>|default to switch the model mid-meeting; pause
                                       and resume press the recording's Pause, not awaiting each),
                                       the summary and its action items. Prints the folder, every
                                       answer with its first-token latency, the summary, the tokens
                                       spent and the command that resumes the conversation. Exits 1
                                       on any problem. Runs the real claude CLI and uses its tokens.
                                       --model answers during the meeting (default claude-haiku-5-5),
                                       --summary-model writes the summary (default claude-sonnet-5-5).
                                       --continue starts the meeting as the continuation of an earlier
                                       one, as "Continue in a new meeting" does: its summary and
                                       transcript are copied into context/ and the assistant is told.
                                       The summary is a job on the saved meeting, as in the app: the
                                       command waits for it only to print it. --then-me runs two
                                       meetings through the app's own view model instead: it stops the
                                       first and starts this one at once, while the first summary is
                                       still being written, and checks that both end with their own.
                                       --auto-answer starts the meeting with "Answer questions
                                       automatically" on, as the setting would: the assistant answers the
                                       questions "Them" asks once they stop talking, and the report lists
                                       each question, what was decided and the time from the end of the
                                       question to the first word of the answer.
      --system-audio-check [--variant a|b] [--seconds <n>]
      --mic-check [--seconds <n>]
      --meeting-record --seconds <n> [--language pt-BR|en-US] [--out <directory>]
                                       Capture real audio (system audio, microphone, both). They need
                                       the bundled app: run through `open -W -n TaskBar.app --stdout
                                       out.txt --stderr err.txt --args ...` so macOS asks on behalf
                                       of TaskBar, not of the terminal.
      --screen-capture-check [--out <file.jpg>]
                                       Report whether Screen Recording is allowed, take the screenshot
                                       the assistant would get (the display with the frontmost window,
                                       TaskBar's own windows left out) and print its size and bytes.
                                       --out keeps the JPEG. Needs the bundled app, like the commands
                                       above, and Screen Recording.
      --share-check                    Show a stand-in panel for a moment, capture its display with and
                                       without it, and print what the capture contains: the numbers
                                       and the verdict behind the panel's screen-sharing check, and
                                       a control run. Needs the bundled app and Screen Recording.
      --screen-pick [--auto-cancel <seconds>]
                                       Show the screen recorder's picker on every display and print
                                       what was chosen (target, name, sounds) or "cancelled". Nothing
                                       is recorded. Click, drag and press keys to try it; --auto-cancel
                                       closes it by itself, which checks that it appears and goes.
      --screen-targets [--titles]      List the displays and windows ScreenCaptureKit offers, with
                                       their ids, frames and scale. Needs the bundled app.
      --screen-record (--display <id>|main | --window <id> | --region <x,y,w,h> [--on <display id>])
          [--seconds <n>] [--fps 15|30|60] [--codec h264|hevc] [--compact] [--no-mic] [--no-audio]
          [--no-cursor] [--include-taskbar] [--pattern] [--kill-after <seconds>] [--out <file.mp4>]
                                       Record for real and print what came out: the pixel size, the
                                       pictures, each audio source and the mixed track, the file and its
                                       tracks, whether it is fragmented, megabytes per minute, the CPU of
                                       this process and its memory, and why it ended. --region is in the
                                       display's points, top-left origin. --no-audio leaves out the Mac's
                                       audio, --no-mic the microphone. Without --seconds it records until
                                       interrupted (Ctrl-C stops it cleanly). Without --out the file is
                                       written to a temporary folder and deleted afterwards.
                                       --pattern shows a small window of this app that moves and, once a
                                       second, flashes while a quiet click plays, and records it (the
                                       window; or the target given, with TaskBar's windows included). The
                                       file is read back, the flashes are found in the pictures and the
                                       clicks in the sound, and the audio/video offset is printed for the
                                       start and the end. --kill-after dies abruptly after that many
                                       seconds, to try --screen-recover. --play-sound plays a quiet system
                                       sound from another process after two seconds. --close-pattern-at and
                                       --resize-pattern-at act on the pattern window after that many
                                       seconds. --pattern-size <w>x<h> makes the pattern window that
                                       big, for a heavier load. --pattern-still draws a page of fine detail
                                       that does not move, with a box that blinks twice a second, instead:
                                       the screen of someone reading or typing; --pattern-frozen does not
                                       even blink it, to see how often a screen that changes nothing is
                                       sent. --play-voice <file>
                                       [--voice-volume <0-1>] [--voice-at <s>] [--voice-seconds <s>] plays
                                       that file from this process, whose sound the recording leaves out of
                                       the Mac's audio, so only the microphone hears it: a stand-in for a
                                       voice, to see the microphone leveler work. --tune bgra captures in
                                       32-bit BGRA instead of 4:2:0.
                                       --tune-keyframes <s> and --tune-bitrate <Mbit/s> replace the
                                       longest keyframe interval (30 s, capped at ten seconds' worth of
                                       frames) and the video budget, to compare. --tune-no-leveler leaves
                                       the microphone as captured, to compare with the leveler that raises
                                       it while the Mac is quiet. --tune-drop-mic-after <s> throws the
                                       microphone away from that second on, as a dead one, to see the gap
                                       told. --tune-disk-reserve
                                       <GB> replaces the free space a recording must leave (1 GB), to see
                                       it stop itself. --no-readback skips reading the file back; --keep
                                       keeps the temporary file.
                                       --stop-during-start <s> sends stop() that many seconds after start()
                                       was called, while it is still starting, and reports that nothing is
                                       left recording. --slow-start <s> delays the stream's start by that
                                       long, to give it a start to land in. --recover-during <s> runs the
                                       recovery over the recording's own folder that far into it, to show
                                       that it leaves a recording being written alone. --tune-finish-limit
                                       <s> replaces how long stop() waits for the file to close, to see it
                                       give up and leave the file for the next launch.
                                       --pause <from>-<to>[,<from>-<to>...] pauses the recording over those
                                       stretches, in seconds after it started (a last one with no end, such
                                       as 12-, stays paused until the recording ends); each call is made
                                       twice, to show that the second changes nothing. The report says how
                                       long the file should be, and with --pattern whether every flash is
                                       where the cuts put it, whether a keyframe starts each resume and
                                       whether sound and picture still line up after each. --pause-during-
                                       start asks for a pause while start() is still in flight (use it with
                                       --slow-start 1). --resize-pattern-steps <s>:<w>x<h>[,...] resizes the
                                       pattern window to those sizes at those seconds (the report shows where
                                       the window sits in the picture over time). --simulate-dark <from>-<to>
                                       posts the display-sleep and wake notifications inside this process, and
                                       --simulate-lock <from>-<to> tells the recorder the Mac was locked and
                                       unlocked, to see the screen-off notice: nothing really sleeps or locks.
                                       Needs the bundled app, Screen Recording and, for the microphone,
                                       Microphone access.
      --screen-recover <folder>        Finish the partial recordings (*.recording.mov) a crash left in
                                       the folder, and print what was made.
      --screen-inspect <file> [--pattern]
                                       Print the tracks, durations, layout and size of any video file,
                                       and whether every picture decodes, how many keyframes there are
                                       and the longest gap between them, and whether jumps to five
                                       places in the file decode. --pattern also prints the
                                       audio/video offset, for a recording of the test pattern window.
      --screen-mix-check               Run the audio conversion and mixing on synthetic sound in the
                                       formats a microphone can have, changing format in the middle,
                                       and the microphone leveler on synthetic speech, an echo and keystrokes.
      --screen-flow [--display main | --window <id> | --region <x,y,w,h> | --pattern] [--seconds <n>]
          [--close-at <seconds>] [--sleep] [--recover <file.recording.mov>] [--no-mic] [--no-audio]
          [--idle <seconds>] [--keep] [--out <folder>] [--pause-at <seconds> [--pause-for <seconds>] [--stop-while-paused]]
          [--countdown 3|5 [--cancel-countdown-at <seconds>]]
          [--player-at <seconds>]
          [--meeting <audio-file> --start-together]
          [--meeting <audio-file> [--them <audio-file>] [--stop-screen-first | --hung-recorder]]
          [--pause-during-start] [--pattern --pause-at <seconds> --close-while-paused]
          [--meeting <audio-file> --slow-finish <seconds>]
                                       The whole screen recording feature without a click, the way the
                                       interface drives it: the app's own view model starts a recording
                                       of the target (as the picker would have), the stop icon is pressed
                                       (a click on its button), and the phase changes, the menu bar
                                       icon appearing and going (counted in the window list), the file,
                                       the list and the cost of sitting idle afterwards are printed.
                                       With --meeting it runs a simulated meeting from the audio file
                                       first (the assistant is a stand-in, nothing is sent to Claude),
                                       records the screen during it, stops only the meeting, and checks
                                       that the recording stopped with it and is in the meeting's folder
                                       and meeting.json; --stop-screen-first stops the recording alone
                                       first and checks that the meeting goes on; --hung-recorder gives
                                       the screen recording a stop that takes 14 s, and checks that the
                                       meeting's Stop waits only about 5 s for it, that the meeting is
                                       kept, and that the recording is left to finish. --pattern records a
                                       small test window of this app (as --screen-record --pattern does)
                                       instead of the screen; --close-at closes it after that many
                                       seconds, so the recording ends by itself, and checks the banner,
                                       the note on its row and that nothing was revealed. --sleep stops
                                       the recording the way the app does when the Mac goes to sleep and
                                       checks that it is told as one the person did not stop. Every run
                                       of a recording on its own first gives up two starts, as the
                                       shortcut does, and checks that nothing is left. --recover
                                       copies the partial file a killed --screen-record --kill-after
                                       left into the recordings folder and into a meeting's, and checks
                                       that the app's launch-time recovery finishes both and tells the
                                       person once; it needs no display. --pause-at pauses the
                                       recording that many seconds in, from the menu a right click on the
                                       stop icon opens, for --pause-for seconds (2), and checks that the
                                       phase and the icon follow at once, that the recorded time stands
                                       still, that a second Pause changes nothing, and, once it is over,
                                       that the result and the file are as long as what was recorded and
                                       not the wall clock; with --meeting it also checks that pausing the
                                       video does not pause the meeting and the other way round, that
                                       meeting.json keeps the pause, how a moment of the transcript maps to
                                       the video around it, and what transcript.md says;
                                       --stop-while-paused stops with a left click on the icon while it is
                                       paused. --countdown puts the countdown between the choice
                                       and the recorder, as Settings > Screen recording does, and
                                       checks that nothing records meanwhile and no stop icon shows,
                                       that the numbers are 3, 2, 1 (or 5 to 1) in a window the window
                                       server lists in the middle of the chosen display, that it never
                                       takes the keyboard, that Escape is taken as a hot key for those
                                       seconds and given back, that the window server no longer lists
                                       the number when the recorder is asked to start, and that the file
                                       holds only what came after; --cancel-countdown-at gives it up
                                       the way Esc does and checks that nothing is left and nothing
                                       starts afterwards. --start-together (with --meeting)
                                       turns on "Also record the screen" and presses Start twice: the
                                       first time the picker is closed without a choice, which must start
                                       neither the meeting nor the recording and must say so on the card;
                                       the second time it chooses the run's target, and the meeting starts
                                       and then the recording, which belongs to it. --player-at opens
                                       the player window on the recording the run made, at that second,
                                       and checks that it is ready at that moment and called by the line
                                       it was given, that it plays, that what Space and the arrows do is
                                       right, that Escape closes it and leaves no window, no player and
                                       no descriptor on the file, and that it opens again at the size it
                                       was given, that a second line clicked while the first video loads
                                       says nothing of a failure, and that it opens paused, with a sentence
                                       that says why, when a meeting is being recorded (with --meeting
                                       --stop-screen-first, through the interface's own entry).
                                       --pause-during-start asks for a pause while the recorder starts and
                                       checks that the recording begins paused (and that a resume takes it
                                       back); --close-while-paused closes the test window during a pause and
                                       checks that the phase goes to finishing at once and that a pause the
                                       recording ended in is not counted; --slow-finish makes the screen
                                       recording's result arrive that many seconds after its file is final,
                                       which is after the meeting was saved, and checks that the recording
                                       is then in meeting.json, in transcript.md and in the journal. Needs the
                                       bundled app and Screen Recording,
                                       and an awake display: a locked, sleeping one has none to record.
                                       The file is read back by code and deleted.
      --dictation-overlap [--seconds <n>] [--no-dictation] [--voice <file>] [--voice-volume <0-1>]
          [--locale <bcp47>]
                                       Run the meeting's microphone source and, a few seconds in, a
                                       dictation engine beside it, as a field's microphone button does
                                       while a meeting records. Prints what the meeting's microphone
                                       delivered against the clock, its largest gap and any restart, and
                                       what dictation heard. Run it again with --no-dictation to compare.
                                       --voice plays a sound quietly from another process meanwhile.
                                       Needs the bundled app and Microphone access.
      --dictation-fields               Dictate into the real text fields (a quick-add field, a title, a
                                       field of several lines) in a panel kept off the screen, with real
                                       mouse and key events and a scripted recogniser instead of a voice.
                                       Checks where words go, the caret, one line or several, typing in
                                       the middle of a dictation, Return, the microphone button and a
                                       field that goes away. Also a recogniser that is slow to start
                                       or to deliver its last words (clicks while it starts, a second
                                       stop, another field's microphone, a refused permission), Tidy
                                       up with a scripted model (a rewrite over text that changed,
                                       the revert arrow), a field saved on Return, the Start button,
                                       the meeting line, and ⌘D in the notes editor. Prints PASS or
                                       FAIL for each; exits 1 on any FAIL. Needs the bundled app.
      --task-reminders [--file <tasks.json>] [--now <YYYY-MM-DDTHH:mm>] [--all-day-at <HH:mm>]
          [--quiet] [--center] [--check-center]
                                       Print the reminders the due dates in a tasks file would schedule,
                                       with the moment the system itself works out for each, and what
                                       is skipped and why. Reads the file and never writes it: without
                                       --file it is the app's own, so try a copy (or set
                                       TASKBAR_DATA_DIR). --now reads the clock as of that moment,
                                       --all-day-at is the time for tasks with only a day, --quiet is
                                       delivery during a meeting. --center also reads what the system
                                       holds and the plan against it, and --check-center schedules one
                                       reminder for tomorrow under a name of its own, reads it back and
                                       removes it. Both need the bundled app and never ask for permission.
      --meeting-remote-serve [--seconds <n>] [--interval <s>] [--new-link-at <s>] [--turn-off-at <s>]
          [--end-meeting-at <s>] [--sleep-at <s>] [--browser-check <folder>]
          [--stalled-readers <n>] [--flood <n>]
                                       "Show answers on another device", for real, serving a scripted
                                       meeting: fake answers that stream every --interval seconds (1.2),
                                       an answer that fails, one that is stopped, and words that look
                                       like markup. Prints the link as a line "URL: http://..." and then
                                       what happens, so the page and the event stream can be fetched
                                       from this Mac or a phone while it runs for --seconds (30). It
                                       checks the QR code decodes to the link, that the view listens on
                                       the chosen network address and not on loopback, and, when it
                                       ends, that the port is closed. The timed options act once, that
                                       many seconds in: a new link, the Mac's sleep notification, the
                                       meeting ending, the person turning it off. --browser-check loads
                                       the page in a web view of this process, checks what it shows and
                                       writes pictures of it into the folder. --stalled-readers connects
                                       that many readers (up to 4) that ask for the stream and never
                                       read it, and --flood asks that many full-length questions
                                       instead of the usual script, so their connections fill: then the
                                       timed options show whether such a reader is let go, uncounted
                                       and closed. Needs the bundled app;
                                       macOS may ask whether TaskBar may accept incoming connections.
                                       Nothing is recorded and nothing is sent to Claude.
      --whisper-check [--file <audio-file>] [--language pt-BR|en-US] [--prompt "<terms>"]
          [--die-after-start] [--restart-race] [--verify-server <program>]... [--verify-model <file>]...
                                       Whisper as the second pass over finished speech, without a window:
                                       finds whisper-server and the model (TASKBAR_WHISPER_SERVER and
                                       TASKBAR_WHISPER_MODEL name them), starts the server on a loopback
                                       port, transcribes the file piece by piece with the timings, then
                                       stops it and confirms that the port is closed, the process gone and
                                       no file left in a temporary folder. Memory is printed after each
                                       step. --die-after-start kills this process with SIGKILL once the
                                       server is up, so that what is left of the server can be checked
                                       from outside. --restart-race stops a start that is loading the
                                       model and starts again at once, three times: the second start
                                       must come up and only its server may be left. --verify-server and
                                       --verify-model put programs and files through the checks Settings
                                       applies to what the person chooses (the program is run once with
                                       --help; a model must start with the whisper.cpp marker) and print
                                       whether each would be taken and what the row would say if not.
      --whisper-download-check --from <url> --to <folder>
                                       The model's download through the real downloader and the checks it
                                       makes before keeping a file (size within two percent of the model's,
                                       the announced length met, the whisper.cpp marker at the start), from
                                       a URL of your choosing, such as a file served from this Mac, into a
                                       folder of yours. Says whether it was kept or refused, and why.
      --whisper-dictation-check --file <audio-file> --apple "<what Apple wrote>" --expect "<a term>"
                                       Dictation rewritten by Whisper, through the real assistant and server
                                       with a file for a voice: replaced when the field is as dictation left
                                       it, left alone when the person typed, when another dictation began,
                                       when the field cannot be read and when the setting is off. Needs the
                                       bundled app, whisper-server and a model.
      --meeting-transcribe and --meeting-simulate also take [--whisper] [--glossary "<terms>"]
          [--expect "<term>,<term>..."]
                                       --whisper turns the second pass on for the run, as the setting
                                       would (it needs the files --whisper-check names), and the report
                                       says, per segment, what each recogniser wrote, whether Whisper's
                                       text replaced Apple's and why not when it did not, the time from
                                       the end of the speech to the new text, and totals: requests,
                                       those dropped or failed, the server's processor time and memory,
                                       how long Stop waited, and what the corrections to the assistant
                                       would cost. --glossary is the preset's glossary, given to Whisper
                                       as terms to spell right. --expect lists terms the audio is known
                                       to contain, and the report counts how many each recogniser wrote.
                                       TASKBAR_WHISPER_PAUSE_LINGER=<seconds> shortens how long a paused
                                       meeting keeps the server (300 in the app), to see it stop and
                                       start again on resume without waiting that long.
      --help                           Show this message.
    """

    init?(arguments: [String]) {
        let options = Array(arguments.dropFirst())
        guard let name = options.first(where: { $0.hasPrefix("--") }) else { return nil }

        func value(after flag: String) -> String? {
            guard let index = options.firstIndex(of: flag), options.indices.contains(index + 1) else { return nil }
            return options[index + 1]
        }

        switch name {
        case "--help":
            self = .help
        case "--agents":
            self = .agents
        case "--system":
            self = .system
        case "--calendar":
            self = .calendar
        case "--print-hook-script":
            self = .printHookScript
        case "--print-hook-settings":
            self = .printHookSettings
        case "--install-hooks":
            self = .installHooks
        case "--uninstall-hooks":
            self = .uninstallHooks
        case "--polish":
            let style = PolishStyle(rawValue: value(after: "--polish") ?? "") ?? .note
            let preference: PolisherPreference = switch value(after: "--engine") {
            case "apple": .appleIntelligence
            case "claude": .claude
            default: .automatic
            }
            self = .polish(style: style, preference: preference)
        case "--transcribe":
            guard let path = value(after: "--transcribe") else { return nil }
            let locale = value(after: "--locale").map(Locale.init(identifier:)) ?? .current
            self = .transcribe(file: URL(fileURLWithPath: path), locale: locale)
        case "--transcribe-confidence":
            guard let path = value(after: "--transcribe-confidence") else { return nil }
            let locale = value(after: "--locale").map(Locale.init(identifier:)) ?? .current
            self = .transcribeConfidence(file: URL(fileURLWithPath: path), locale: locale)
        case "--render-live":
            guard let path = value(after: "--render-live") else { return nil }
            self = .renderLive(directory: URL(fileURLWithPath: path, isDirectory: true))
        case "--render-snapshots":
            guard let path = value(after: "--render-snapshots") else { return nil }
            self = .renderSnapshots(directory: URL(fileURLWithPath: path, isDirectory: true))
        case "--ports":
            self = .ports
        case "--drives":
            self = .drives
        case "--devices":
            self = .devices
        case "--usage":
            let period: UsagePeriod = switch value(after: "--usage") {
            case "today": .today
            case "30d": .month
            case "all": .all
            default: .week
            }
            self = .tokenUsage(period: period)
        case "--git":
            guard let path = value(after: "--git") else { return nil }
            self = .git(path: path)
        case "--ask":
            guard let question = value(after: "--ask"), !question.isEmpty else { return nil }
            self = .ask(question: question)
        case "--meeting-ask":
            self = Self.parseMeetingAsk(options: options, value: value(after:))
        case "--meeting-summarize":
            self = Self.parseMeetingSummarize(value: value(after:))
        case _ where MeetingAudioCommand.flags.contains(name):
            self = .meetingAudio(MeetingAudioCommand.parse(name, options: options))
        case MeetingSimulateCommand.flag:
            self = .meetingSimulate(MeetingSimulateCommand.parse(options: options))
        case _ where ScreenCommand.flags.contains(name):
            self = .screen(ScreenCommand.parse(name, options: options))
        case _ where ScreenRecordingCommand.flags.contains(name):
            self = .screenRecording(ScreenRecordingCommand.parse(name, options: options))
        case ScreenFlowCommand.flag:
            self = .screenFlow(ScreenFlowCommand.parse(options: options))
        case _ where DictationCommand.flags.contains(name):
            self = .dictation(DictationCommand.parse(name, options: options))
        case TaskRemindersCommand.flag:
            self = .taskReminders(TaskRemindersCommand.parse(options: options))
        case MeetingRemoteCommand.flag:
            self = .meetingRemote(MeetingRemoteCommand.parse(options: options))
        case WhisperCommand.flag, WhisperCommand.dictationFlag, WhisperCommand.downloadFlag:
            self = .whisper(WhisperCommand.parse(name, options: options))
        default:
            // Unknown flags (macOS passes some of its own) start the app normally.
            return nil
        }
    }

    /// Runs the command and returns the process exit code.
    func run() async -> Int32 {
        do {
            switch self {
            case .help: print(Self.usage)
            case .agents: try await DeveloperReports.agents()
            case .system: await DeveloperReports.system()
            case .calendar: DeveloperReports.calendar()
            case .printHookScript: DeveloperReports.hookScript()
            case .printHookSettings: try DeveloperReports.hookSettings()
            case .installHooks: try DeveloperReports.installHooks()
            case .uninstallHooks: try DeveloperReports.uninstallHooks()
            case .polish(let style, let preference): try await DeveloperReports.polish(style: style, preference: preference)
            case .transcribe(let file, let locale): try await DeveloperReports.transcribe(file: file, locale: locale)
            case .transcribeConfidence(let file, let locale): try await LanguageConfidenceReport.run(file: file, locale: locale)
            case .renderSnapshots(let directory): try DeveloperReports.renderSnapshots(directory: directory)
            case .renderLive(let directory): try await DeveloperReports.renderLive(directory: directory)
            case .ports: await DeveloperReports.ports()
            case .drives: DeveloperReports.drives()
            case .devices: DeveloperReports.devices()
            case .tokenUsage(let period): await DeveloperReports.usage(period: period)
            case .git(let path): try await DeveloperReports.git(path: path)
            case .ask(let question): try await DeveloperReports.ask(question: question)
            case .meetingAsk(let options): try await DeveloperReports.meetingAsk(options)
            case .meetingSummarize(let options): try await DeveloperReports.meetingSummarize(options)
            case .usageError(let message): throw DeveloperUsageError(message: message)
            case .meetingAudio(let command): try await MeetingAudioReports.run(command)
            case .meetingSimulate(let command): try await MeetingSimulateReports.run(command)
            case .screen(let command): try await ScreenReports.run(command)
            case .screenRecording(let command): try await ScreenRecordingReports.run(command)
            case .screenFlow(let command): try await ScreenFlowReports.run(command)
            case .dictation(let command): try await DictationReports.run(command)
            case .taskReminders(let command): try await TaskReminderReports.run(command)
            case .meetingRemote(let command): try await MeetingRemoteReports.run(command)
            case .whisper(let command): try await WhisperReports.run(command)
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }
}

/// What `--meeting-ask` was given.
struct MeetingAskOptions: Sendable {
    var folder: URL
    var action: MeetingAction
    var transcriptFile: URL?
    var screenshotFile: URL?
    var sessionID: String?
    var model: MeetingModelChoice
    var languageCode: String
    var dryRun: Bool
    /// With `dryRun`, print the whole system prompt too, which the argv line leaves out.
    var showsPrompt = false
    /// What the app would send as the opening message of the meeting. Nil sends none, which is
    /// what a bare `--meeting-ask` has always done.
    var context: MeetingContext?
}

/// What `--meeting-summarize` was given.
struct MeetingSummarizeOptions: Sendable {
    var transcriptFile: URL
    var model: MeetingModelChoice
    var languageCode: String
}

struct DeveloperUsageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// `--model` of the developer commands: an alias, any valid model name, or `default`, which leaves
/// `--model` out so Claude Code uses what the user configured there.
enum DeveloperModelFlag {
    static func parse(_ text: String?, default fallback: MeetingModelChoice) throws -> MeetingModelChoice {
        guard let text else { return fallback }
        guard let choice = MeetingModelChoice.parse(text) else {
            throw DeveloperUsageError(message: "--model takes haiku, sonnet, opus, a model name such as claude-sonnet-5-5, or default, not \"\(text)\".")
        }
        return choice
    }
}

extension DeveloperCommand {
    /// The meeting commands report bad arguments instead of falling through to the app, so a typo
    /// does not open the menu bar app in the middle of a terminal session.
    static func parseMeetingAsk(options: [String], value: (String) -> String?) -> DeveloperCommand {
        guard let folder = value("--meeting-ask"), !folder.hasPrefix("--") else {
            return .usageError("--meeting-ask needs the meeting folder, then --question \"<text>\" or --action.")
        }
        let question = value("--question")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let screenshot = value("--screenshot")

        let action: MeetingAction
        switch value("--action") {
        case nil:
            if screenshot != nil {
                action = .screenshot(question: question)
            } else if let question, !question.isEmpty {
                action = .question(question)
            } else {
                return .usageError("--meeting-ask needs --question \"<text>\" or --action.")
            }
        case "answer": action = .answerLastQuestion
        case "say": action = .whatToSayNow
        case "recap": action = .recap(minutes: nil)
        case "explain": action = .explain
        case "actions": action = .actionItemsSoFar
        case "email": action = .followUpEmail
        case .some(let other):
            return .usageError("unknown --action \"\(other)\" (use answer, say, recap, explain, actions or email).")
        }
        let model: MeetingModelChoice
        do { model = try DeveloperModelFlag.parse(value("--model"), default: .liveDefault) } catch { return .usageError(error.localizedDescription) }
        let context: MeetingContext?
        do { context = try meetingAskContext(options: options, value: value) } catch { return .usageError(error.localizedDescription) }

        return .meetingAsk(MeetingAskOptions(
            folder: URL(fileURLWithPath: folder, isDirectory: true),
            action: action,
            transcriptFile: value("--transcript").map { URL(fileURLWithPath: $0) },
            screenshotFile: screenshot.map { URL(fileURLWithPath: $0) },
            sessionID: value("--session"),
            model: model,
            languageCode: value("--language") ?? "en-US",
            dryRun: options.contains("--dry-run"),
            showsPrompt: options.contains("--show-prompt"),
            context: context
        ))
    }

    /// The opening message the flags describe, or nil when none of them was given.
    private static func meetingAskContext(options: [String], value: (String) -> String?) throws -> MeetingContext? {
        let files = options.indices.compactMap { index -> String? in
            options[index] == "--context-file" && options.indices.contains(index + 1) ? options[index + 1] : nil
        }
        let instructions = value("--instructions") ?? ""
        let answerStyle = value("--answer-style") ?? ""
        let glossary = value("--glossary") ?? ""
        let otherParty = value("--other-party") ?? ""
        guard !(files.isEmpty && instructions.isEmpty && answerStyle.isEmpty && glossary.isEmpty && otherParty.isEmpty) else { return nil }

        let language = value("--language") ?? "en-US"
        // As the app sends them: a small text file whole, anything else only named.
        let contextFiles = try files.map { path -> MeetingContext.ContextFile in
            let url = URL(fileURLWithPath: path)
            guard let bytes = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int else {
                throw DeveloperUsageError(message: "--context-file cannot read \(path).")
            }
            return MeetingContext.ContextFile.reading(url, relativePath: "context/" + url.lastPathComponent, bytes: bytes)
        }
        return MeetingContext(
            title: "",
            startedAt: Date(),
            spokenLanguageCode: language,
            answerLanguageCode: language,
            otherPartyName: otherParty,
            instructions: instructions,
            answerStyle: answerStyle,
            glossary: glossary,
            files: contextFiles
        )
    }

    static func parseMeetingSummarize(value: (String) -> String?) -> DeveloperCommand {
        guard let file = value("--meeting-summarize"), !file.hasPrefix("--") else {
            return .usageError("--meeting-summarize needs a transcript file.")
        }
        let model: MeetingModelChoice
        do { model = try DeveloperModelFlag.parse(value("--model"), default: .summaryDefault) } catch { return .usageError(error.localizedDescription) }
        return .meetingSummarize(MeetingSummarizeOptions(
            transcriptFile: URL(fileURLWithPath: file),
            model: model,
            languageCode: value("--language") ?? "en-US"
        ))
    }
}
