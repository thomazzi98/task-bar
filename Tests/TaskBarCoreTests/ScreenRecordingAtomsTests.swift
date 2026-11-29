import Foundation
import Testing
@testable import TaskBarCore

@Suite("Screen recording: movie atoms")
struct ScreenRecordingAtomsTests {
    /// An atom: a size, a type and a body of that many bytes less the header.
    private func atom(_ type: String, size: Int) -> Data {
        var data = Data()
        data.append(contentsOf: withUnsafeBytes(of: UInt32(size).bigEndian) { Array($0) })
        data.append(Data(type.utf8))
        data.append(Data(repeating: 0, count: max(size - 8, 0)))
        return data
    }

    private func layout(of data: Data) throws -> MovieLayout {
        let atoms = try MovieAtoms.atoms(length: UInt64(data.count)) { offset, count in
            let start = Int(offset)
            return data.subdata(in: start..<min(start + count, data.count))
        }
        return MovieLayout(atoms: atoms)
    }

    @Test func aFlatMovieIsFtypMoovMdatInAnyOrderAndHasNoFragments() throws {
        let data = atom("ftyp", size: 28) + atom("moov", size: 100) + atom("mdat", size: 1_000)
        let layout = try layout(of: data)
        #expect(layout.atoms.map(\.type) == ["ftyp", "moov", "mdat"])
        #expect(layout.isFlat)
        #expect(!layout.isFragmented)
        #expect(layout.hasMovieHeaderFirst)
        #expect(layout.atoms.map(\.offset) == [0, 28, 128])
    }

    @Test func aMovieWithTheIndexAtTheEndIsFlatButNotReadyToStream() throws {
        let data = atom("ftyp", size: 28) + atom("mdat", size: 1_000) + atom("moov", size: 100)
        let layout = try layout(of: data)
        #expect(layout.isFlat)
        #expect(!layout.hasMovieHeaderFirst)
    }

    @Test func aMoofAtomMeansTheMovieIsFragmented() throws {
        let data = atom("ftyp", size: 20) + atom("wide", size: 8) + atom("mdat", size: 500) + atom("moov", size: 90)
            + atom("moof", size: 60) + atom("mdat", size: 300)
        let layout = try layout(of: data)
        #expect(layout.isFragmented)
        #expect(!layout.isFlat)
        #expect(layout.hasMovieHeader)
    }

    @Test func aFileCutShortInTheMiddleOfAnAtomSaysSo() throws {
        let whole = atom("ftyp", size: 28) + atom("mdat", size: 1_000)
        let layout = try layout(of: whole.prefix(600))
        #expect(layout.atoms.map(\.type) == ["ftyp", "mdat"])
        #expect(layout.isTruncated)
        #expect(layout.atoms.last?.size == 572, "the bytes the file really holds")
        #expect(!layout.hasMovieHeader, "an unfinished recording has no index to play from")
    }

    @Test func anAtomThatSaysItRunsToTheEndOfTheFileDoes() throws {
        var data = atom("ftyp", size: 28)
        var open = atom("mdat", size: 400)
        open.replaceSubrange(0..<4, with: [0, 0, 0, 0])
        data.append(open)
        let layout = try layout(of: data)
        #expect(layout.atoms.last?.size == 400)
        #expect(!layout.isTruncated)
    }

    @Test func aSixtyFourBitSizeIsRead() throws {
        var data = atom("ftyp", size: 28)
        var big = Data([0, 0, 0, 1])
        big.append(Data("mdat".utf8))
        big.append(contentsOf: withUnsafeBytes(of: UInt64(300).bigEndian) { Array($0) })
        big.append(Data(repeating: 0, count: 300 - 16))
        data.append(big)
        let layout = try layout(of: data)
        #expect(layout.atoms.map(\.type) == ["ftyp", "mdat"])
        #expect(layout.atoms.last?.size == 300)
    }

    @Test func garbageStopsTheReadingInsteadOfCrashingIt() throws {
        let data = atom("ftyp", size: 28) + Data(repeating: 0xFF, count: 64)
        let layout = try layout(of: data)
        #expect(layout.atoms.map(\.type) == ["ftyp"])
    }

    @Test func anAtomSmallerThanItsOwnHeaderStopsTheReading() throws {
        var data = atom("ftyp", size: 28)
        var broken = atom("free", size: 8)
        broken.replaceSubrange(0..<4, with: [0, 0, 0, 4])
        data.append(broken)
        data.append(atom("mdat", size: 100))
        let layout = try layout(of: data)
        #expect(layout.atoms.map(\.type) == ["ftyp"])
    }

    @Test func theBrandOfTheFileIsReadFromTheFileTypeAtomAndNowhereElse() throws {
        func fileType(_ brand: String) -> Data {
            var data = atom("ftyp", size: 20)
            data.replaceSubrange(8..<12, with: Data(brand.utf8))
            return data
        }
        let quickTime = try layout(of: fileType("qt  ") + atom("wide", size: 8) + atom("mdat", size: 100) + atom("moov", size: 50))
        #expect(quickTime.atoms.map(\.majorBrand) == ["qt  ", nil, nil, nil])
        let mp4 = try layout(of: fileType("isom") + atom("moov", size: 50))
        #expect(mp4.atoms.first?.majorBrand == "isom")
    }

    @Test func anEmptyFileHasNoAtoms() throws {
        let empty = try layout(of: Data())
        #expect(empty.atoms.isEmpty)
        #expect(!empty.hasMovieHeader)
    }

    @Test func theSummaryFoldsRunsOfTheSameAtom() throws {
        let data = atom("ftyp", size: 20) + atom("mdat", size: 50) + atom("moof", size: 30) + atom("mdat", size: 50)
            + atom("moof", size: 30) + atom("mdat", size: 50) + atom("moof", size: 30)
        #expect(try layout(of: data).summary == "ftyp mdat moof mdat moof mdat moof")
        let twice = atom("free", size: 10) + atom("free", size: 10) + atom("moov", size: 10)
        #expect(try layout(of: twice).summary == "free×2 moov")
    }

    @Test func aLayoutReadFromARealFileMatchesTheOneReadFromMemory() throws {
        let directory = try TemporaryDirectory()
        defer { directory.remove() }
        let url = directory.url.appendingPathComponent("movie.mov")
        let data = atom("ftyp", size: 28) + atom("moov", size: 100) + atom("mdat", size: 1_000)
        try data.write(to: url)
        #expect(try MovieAtoms.layout(of: url) == layout(of: data))
    }
}
