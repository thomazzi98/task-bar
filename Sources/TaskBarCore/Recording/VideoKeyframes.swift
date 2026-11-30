import Foundation

/// Where the keyframes of a video track are, for the report that says whether the file can be
/// jumped around in as the keyframe rule intends.
public struct VideoKeyframes: Equatable, Sendable {
    public var count: Int
    /// The longest between two keyframes in a row, nil with fewer than two of them.
    public var longestGap: TimeInterval?
    public var first: TimeInterval?
    public var last: TimeInterval?
    /// Every one of them, earliest first.
    public var times: [TimeInterval]

    /// `times` are the presentation times of the track's keyframes, in any order.
    public init(times: [TimeInterval]) {
        let sorted = times.filter(\.isFinite).sorted()
        self.times = sorted
        count = sorted.count
        first = sorted.first
        last = sorted.last
        var longest: TimeInterval?
        for (previous, next) in zip(sorted, sorted.dropFirst()) {
            longest = max(longest ?? 0, next - previous)
        }
        longestGap = longest
    }
}
