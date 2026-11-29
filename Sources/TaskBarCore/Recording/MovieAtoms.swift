import Foundation

/// One top-level box ("atom") of an MP4 or QuickTime file.
public struct MovieAtom: Equatable, Sendable {
    /// The four-character type, such as `moov` or `mdat`.
    public var type: String
    public var offset: UInt64
    /// Header included. For an atom that runs past the end of the file this is the size the file
    /// actually holds, and `isTruncated` is set.
    public var size: UInt64
    public var isTruncated: Bool
    /// The file's major brand (`qt  ` for a QuickTime movie, `isom` or `mp42` for an MP4), read from
    /// the `ftyp` atom, and nil for any other atom.
    public var majorBrand: String?

    public init(type: String, offset: UInt64, size: UInt64, isTruncated: Bool = false, majorBrand: String? = nil) {
        self.type = type
        self.offset = offset
        self.size = size
        self.isTruncated = isTruncated
        self.majorBrand = majorBrand
    }
}

/// What the top-level atoms of a movie file say about how it is laid out.
///
/// Read from the atoms themselves, because that is what a player does: a file that was meant to be
/// whole but still holds `moof` atoms plays in QuickTime and in browsers only by luck, and a `moov`
/// behind the `mdat` makes a download wait for its last byte before it can start.
public struct MovieLayout: Equatable, Sendable {
    public var atoms: [MovieAtom]

    public init(atoms: [MovieAtom]) {
        self.atoms = atoms
    }

    /// Movie fragments (`moof`) are in the file: it was written to be recoverable, not to be shared.
    public var isFragmented: Bool { atoms.contains { $0.type == "moof" } }

    public var hasMovieHeader: Bool { atoms.contains { $0.type == "moov" } }

    /// The `moov` comes before the media data, so a player can start before the download ends.
    public var hasMovieHeaderFirst: Bool {
        guard let moov = atoms.firstIndex(where: { $0.type == "moov" }) else { return false }
        guard let mdat = atoms.firstIndex(where: { $0.type == "mdat" }) else { return true }
        return moov < mdat
    }

    /// The last atom was cut short, as a power cut or a crash leaves it.
    public var isTruncated: Bool { atoms.last?.isTruncated == true }

    /// `ftyp moov mdat`, in the order a whole, non-fragmented file is written for sharing.
    public var isFlat: Bool { hasMovieHeader && !isFragmented && !isTruncated }

    public var summary: String {
        atoms.map(\.type).reduce(into: [(type: String, count: Int)]()) { runs, type in
            if let last = runs.last, last.type == type {
                runs[runs.count - 1].count += 1
            } else {
                runs.append((type, 1))
            }
        }
        .map { $0.count > 1 ? "\($0.type)×\($0.count)" : $0.type }
        .joined(separator: " ")
    }
}

/// Reads the top-level atoms of a movie file without parsing anything inside them.
public enum MovieAtoms {
    /// The atoms of the file at `url`. A damaged or cut-short file yields what could be read, ending
    /// in a truncated atom or at the first header that makes no sense.
    public static func layout(of url: URL) throws -> MovieLayout {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        return MovieLayout(atoms: try atoms(length: length) { offset, count in
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: count) ?? Data()
        })
    }

    /// The reading, with the file behind a closure so tests need no file.
    public static func atoms(length: UInt64, read: (UInt64, Int) throws -> Data) throws -> [MovieAtom] {
        var atoms: [MovieAtom] = []
        var offset: UInt64 = 0
        while offset + 8 <= length {
            let header = try read(offset, 16)
            guard header.count >= 8 else { break }
            let bytes = [UInt8](header)
            var size = UInt64(bytes[0]) << 24 | UInt64(bytes[1]) << 16 | UInt64(bytes[2]) << 8 | UInt64(bytes[3])
            let type = String(decoding: bytes[4..<8], as: UTF8.self)
            guard type.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { break }

            if size == 1 {
                // A 64-bit size follows the type: media data past 4 GB.
                guard bytes.count >= 16 else { break }
                size = bytes[8..<16].reduce(0) { $0 << 8 | UInt64($1) }
            } else if size == 0 {
                // "Runs to the end of the file".
                size = length - offset
            }
            guard size >= 8 else { break }

            // The brand follows the header of a file type atom.
            let brand = type == "ftyp" && size >= 12 && bytes.count >= 12 ? String(decoding: bytes[8..<12], as: UTF8.self) : nil
            let available = length - offset
            if size > available {
                atoms.append(MovieAtom(type: type, offset: offset, size: available, isTruncated: true, majorBrand: brand))
                break
            }
            atoms.append(MovieAtom(type: type, offset: offset, size: size, majorBrand: brand))
            offset += size
        }
        return atoms
    }
}
