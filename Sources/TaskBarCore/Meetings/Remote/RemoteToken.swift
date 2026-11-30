import Foundation

/// The secret in the address of one meeting's remote view: 128 random bits, written as 26 characters
/// that are easy to read off a screen and type (no capitals, none of the letters that look like digits).
public enum RemoteToken {
    public static let length = 26

    private static let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz")

    /// A new token from the system's secure random numbers.
    public static func generate() -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(using: &generator)
    }

    /// For a test, which hands in a generator it can predict.
    public static func generate(using generator: inout some RandomNumberGenerator) -> String {
        var bytes: [UInt8] = []
        for _ in 0..<16 { bytes.append(UInt8.random(in: .min ... .max, using: &generator)) }
        // Five bits to a character, and the bits past the 128th are zero, so the last character
        // carries three bits of randomness and the whole token 128.
        return String((0..<length).map { alphabet[bits(of: bytes, from: $0 * 5)] })
    }

    /// Whether `text` could be a token this type made.
    public static func isWellFormed(_ text: String) -> Bool {
        text.utf8.count == length && text.allSatisfy { alphabet.contains($0) }
    }

    /// Compares two strings without stopping at the first difference, so how long a guess took does
    /// not say how much of it was right. The length is not secret, and is compared too.
    public static func constantTimeEquals(_ first: String, _ second: String) -> Bool {
        let a = Array(first.utf8)
        let b = Array(second.utf8)
        var difference = a.count ^ b.count
        for index in 0..<max(a.count, b.count) {
            difference |= Int(index < a.count ? a[index] : 0) ^ Int(index < b.count ? b[index] : 0)
        }
        return difference == 0
    }

    private static func bits(of bytes: [UInt8], from offset: Int) -> Int {
        var value = 0
        for position in offset..<(offset + 5) {
            let byte = position / 8
            let bit = byte < bytes.count ? Int(bytes[byte] >> (7 - UInt8(position % 8))) & 1 : 0
            value = value << 1 | bit
        }
        return value
    }
}
