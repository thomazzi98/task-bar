import Foundation

/// Which links in a meeting's text may be opened.
///
/// What the assistant writes is derived from what was said in a call, from screenshots and from
/// attached files, all of which other people control, and it is shown as Markdown with clickable
/// links. A link to `file:`, to another app's URL scheme or to `ssh:` is not something a meeting
/// should be able to launch with one click, so only web links open.
public enum MeetingLinkPolicy {
    /// True for `http` and `https` URLs that name a host. A relative link, which has no scheme,
    /// cannot go anywhere and is not opened either.
    public static func allowsOpening(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false
    }
}
