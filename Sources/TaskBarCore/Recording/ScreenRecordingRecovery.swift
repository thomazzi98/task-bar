import Foundation

/// What to do with the files a crashed recording leaves in a folder.
///
/// Recovery runs at launch over a folder the person also uses for their own files, and the only
/// thing it may do that cannot be undone is delete. So every choice is a function of facts that
/// were read, in one place, and a fact that could not be read is never a reason to delete: a file is
/// removed only when it is affirmatively ours and affirmatively empty, and converted only when it is
/// affirmatively a recording that can be finished. Everything else is left where it is.
public enum ScreenRecordingRecovery {
    /// What was found reading the top-level atoms of a partial movie.
    public enum Layout: Equatable, Sendable {
        /// The file could not be read at all.
        case unreadable
        case read(MovieLayout)
    }

    /// What is known about a `*.recording.mov` file.
    public struct PartialFacts: Equatable, Sendable {
        public var layout: Layout
        public var bytes: Int64
        /// The movie's duration, or nil when it could not be loaded. Only asked for a movie that has
        /// an index; nil is "unknown", never "zero".
        public var duration: TimeInterval?
        /// A recording in this process is writing it, or a recovery is finishing it.
        public var isInUse: Bool

        public init(layout: Layout, bytes: Int64, duration: TimeInterval? = nil, isInUse: Bool = false) {
            self.layout = layout
            self.bytes = bytes
            self.duration = duration
            self.isInUse = isInUse
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Finish it into an MP4.
        case convert
        /// Empty, and ours: removing it loses nothing.
        case discard
        case leave(LeaveReason)
    }

    /// Why a file was left alone.
    public enum LeaveReason: Equatable, Sendable {
        /// Being written, or being finished, right now.
        case inUse
        /// The file could not be read, so nothing can be said about it.
        case unreadable
        /// Ours by name, with media data in it and no index: the app died before the first
        /// fragment was written. Nothing here can play it, and it is not deleted because it is not
        /// empty.
        case noIndex
        /// Has an index and fragments, but the length could not be read from it.
        case durationUnknown
        /// Something that is not a movie a recording made: not fragmented and not in the layout the
        /// writer leaves when it closes a file, or not a movie at all.
        case notOurs

        /// Worth telling the person: something of theirs could not be finished. The others were left
        /// alone on purpose.
        public var isFailure: Bool {
            switch self {
            case .unreadable, .noIndex, .durationUnknown: true
            case .inUse, .notOurs: false
            }
        }
    }

    public static func decide(_ facts: PartialFacts) -> Decision {
        if facts.isInUse { return .leave(.inUse) }
        guard case .read(let layout) = facts.layout else { return .leave(.unreadable) }

        // Nothing was ever written: the app died between creating the file and the writer's first flush.
        if facts.bytes == 0 { return .discard }
        guard !layout.atoms.isEmpty else { return .leave(.notOurs) }

        guard layout.hasMovieHeader else {
            return holdsOnlyThePreamble(layout) ? .discard : .leave(.noIndex)
        }
        guard layout.isFragmented || isTheWritersClosedMovie(layout) else { return .leave(.notOurs) }
        guard let duration = facts.duration, duration.isFinite else { return .leave(.durationUnknown) }
        // An index and fragments with no time in them is not something a recording makes.
        return duration > 0 ? .convert : .leave(.notOurs)
    }

    /// What the writer leaves when it closes the movie it was writing in fragments: it folds the
    /// fragments into one index at the end, `ftyp wide mdat moov`, with the QuickTime brand. A
    /// recording that stopped, and then died before the MP4 was made (or whose stop gave up waiting
    /// for the file to close), leaves this and not fragments, and it is as much ours as a fragmented
    /// one. The layout of any other movie, an MP4 from somewhere else included, differs in at least
    /// one of these.
    private static func isTheWritersClosedMovie(_ layout: MovieLayout) -> Bool {
        layout.atoms.map(\.type) == ["ftyp", "wide", "mdat", "moov"]
            && layout.atoms.first?.majorBrand == "qt  "
            && !layout.isTruncated
    }

    /// The writer's opening bytes with nothing after them: the file type, the placeholder, and a media
    /// data atom with no data in it.
    private static func holdsOnlyThePreamble(_ layout: MovieLayout) -> Bool {
        let preamble: Set<String> = ["ftyp", "wide", "free", "skip"]
        return layout.atoms.allSatisfy { atom in
            preamble.contains(atom.type) || (atom.type == "mdat" && atom.size <= 16)
        }
    }

    public enum ScratchDecision: Equatable, Sendable {
        case remove
        case leave
    }

    /// A `*.recording.mp4` is what a conversion writes before it moves the result into place, and
    /// is ours only when the partial movie it was made from is beside it. Without that sibling it is
    /// somebody's file that happens to have the name; with it, and while the sibling is being written
    /// or finished, the file is somebody's work in progress.
    public static func decideScratch(siblingMovieExists: Bool, siblingMovieIsInUse: Bool) -> ScratchDecision {
        siblingMovieExists && !siblingMovieIsInUse ? .remove : .leave
    }
}
