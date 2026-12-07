import Foundation

/// A stand-in for the Claude Code command-line tool, for `--meeting-remote-serve`: a shell script that
/// speaks the same line-per-event JSON the real one does and answers with fixed text, so a real meeting
/// session can be run, and its answers watched on a phone, without spending a token or sending a word
/// anywhere.
///
/// The answers are chosen by the request's `action`, and between them are the cases a page has to
/// survive: a markdown answer that streams in pieces, a recap with an emoji, an answer that fails, one
/// that is slow enough to be stopped, and words that look like markup.
enum MeetingRemoteStandIn {
    /// The script. `step` is the pause, in seconds, between the pieces of an answer.
    static func script(step: TimeInterval) -> String {
        template.replacingOccurrences(of: "{{step}}", with: String(format: "%.2f", step))
    }

    private static let template = #"""
    #!/bin/sh
    STEP={{step}}
    printf '%s\n' '{"type":"system","subtype":"init","session_id":"00000000-0000-4000-8000-000000000001","model":"stand-in","tools":[],"mcp_servers":[],"claude_code_version":"0.0.0"}'

    # Sends the pieces as an answer that streams in, then ends the turn with all of them together.
    stream_text() {
      printf '%s\n' '{"type":"stream_event","event":{"type":"message_start"}}'
      full=''
      for piece in "$@"; do
        full="$full$piece"
        printf '{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"%s"}}}\n' "$piece"
        sleep "$STEP"
      done
      printf '{"type":"result","subtype":"success","is_error":false,"result":"%s","usage":{"input_tokens":10,"output_tokens":20}}\n' "$full"
    }

    while IFS= read -r line; do
      case "$line" in
        *'"type":"control_request"'*) continue ;;
      esac
      uuid=$(printf '%s' "$line" | sed -n 's/.*"uuid":"\([^"]*\)".*/\1/p')
      printf '{"type":"user","isReplay":true,"uuid":"%s","message":{"role":"user","content":"x"}}\n' "$uuid"
      case "$line" in
        *'action=\"answer_last_question\"'*)
          stream_text '**Yes' ': 15 December works.**' '\n\nTwo things to confirm:' '\n- the freeze window ends on the 14th' "\n- who signs off, <script>alert('x')</script> and <img src=x onerror=alert(1)>" ;;
        *'action=\"what_to_say_now\"'*)
          stream_text 'Could we confirm' ' the freeze window ends on the 14th' ' before I commit to the 15th?' ;;
        *'action=\"recap\"'*)
          stream_text '## Where we are\n\nThe date is **15 December**.' '\n\n- Acme asked for 10%' '\n- We offered 5% and a longer term' '\n- Ana confirms refunds on Friday 👍' ;;
        *'action=\"explain\"'*)
          printf '%s\n' '{"type":"result","subtype":"error_during_execution","is_error":true,"result":"The stand-in could not explain that."}' ;;
        *'action=\"question\"'*)
          stream_text 'About 40k,' ' per the brief,' ' and the rest' ' is still open.' ;;
        *)
          printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"OK"}' ;;
      esac
    done
    """#
}
