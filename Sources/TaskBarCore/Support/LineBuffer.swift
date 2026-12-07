import Foundation

/// Splits a byte stream into lines as chunks arrive from a pipe.
///
/// Chunks end wherever the kernel happened to cut them, so a line can arrive in several pieces and
/// one chunk can carry several lines. A line can also be huge: the Claude Code CLI echoes images
/// back as base64, which is hundreds of kilobytes on one line. A line longer than the limit is
/// dropped instead of buffered, so a misbehaving child cannot make the app grow without bound.
public struct LineBuffer: Sendable {
    public static let defaultMaximumLineLength = 16 * 1024 * 1024

    public let maximumLineLength: Int
    /// How many lines were dropped for exceeding the limit.
    public private(set) var droppedLineCount = 0

    private var pending = Data()
    /// Set while the rest of an over-long line is still arriving and has to be thrown away.
    private var isDiscarding = false

    public init(maximumLineLength: Int = defaultMaximumLineLength) {
        self.maximumLineLength = max(1, maximumLineLength)
    }

    /// Adds a chunk and returns the lines it completed, without their line terminators. A carriage
    /// return before the newline is dropped, so CRLF input reads like LF input.
    public mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = []
        chunk.withUnsafeBytes { bytes in
            var start = 0
            while start < bytes.count {
                guard let newline = ByteSearch.firstNewline(in: bytes, from: start) else {
                    absorb(UnsafeRawBufferPointer(rebasing: bytes[start...]))
                    return
                }
                let piece = UnsafeRawBufferPointer(rebasing: bytes[start..<newline])
                if let line = complete(with: piece) { lines.append(line) }
                start = newline + 1
            }
        }
        return lines
    }

    /// The unterminated tail, for when the stream ends without a final newline.
    public mutating func flush() -> Data? {
        defer {
            pending = Data()
            isDiscarding = false
        }
        guard !isDiscarding, !pending.isEmpty else { return nil }
        return Self.trimmingCarriageReturn(pending)
    }

    // MARK: Private

    /// Keeps a piece of a line that has no terminator yet.
    private mutating func absorb(_ piece: UnsafeRawBufferPointer) {
        guard !isDiscarding else { return }
        if pending.count + piece.count > maximumLineLength {
            pending = Data()
            isDiscarding = true
            droppedLineCount += 1
        } else {
            pending.append(contentsOf: piece)
        }
    }

    /// Ends the current line with the bytes before a newline.
    private mutating func complete(with piece: UnsafeRawBufferPointer) -> Data? {
        if isDiscarding {
            isDiscarding = false
            return nil
        }
        if pending.count + piece.count > maximumLineLength {
            pending = Data()
            droppedLineCount += 1
            return nil
        }
        pending.append(contentsOf: piece)
        let line = pending
        pending = Data()
        return Self.trimmingCarriageReturn(line)
    }

    private static func trimmingCarriageReturn(_ line: Data) -> Data {
        guard line.last == UInt8(ascii: "\r") else { return line }
        return line.dropLast()
    }
}
