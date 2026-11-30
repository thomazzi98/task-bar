import AppKit
import CoreImage

/// A QR code for a piece of text, drawn the way a phone camera reads best: black squares on white,
/// with the empty border the format asks for, whatever the appearance of the Mac is.
enum QRCode {
    /// The empty border around the code, in squares, which the format asks for so a camera can find its edges.
    private static let quietModules = 4

    /// The code for `text`, `side` points across. Nil if the system's generator is not there.
    static func image(for text: String, side: CGFloat, scale: CGFloat = 2) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        // Medium: a code held up to a screen is not damaged, and a lower level has fewer squares.
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }

        let modules = Int(code.extent.width)
        let total = modules + 2 * quietModules
        let pixels = max(Int(side * scale), total)
        let pixelsPerModule = max(pixels / total, 1)
        let size = total * pixelsPerModule

        // Each square is blown up by a whole number, without smoothing.
        let enlarged = code.samplingNearest().transformed(by: CGAffineTransform(scaleX: CGFloat(pixelsPerModule), y: CGFloat(pixelsPerModule)))
        let placed = enlarged.transformed(by: CGAffineTransform(
            translationX: CGFloat(quietModules * pixelsPerModule), y: CGFloat(quietModules * pixelsPerModule)
        ))
        let canvas = CGRect(x: 0, y: 0, width: size, height: size)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: canvas)
        let composed = placed.composited(over: white)
        guard let image = CIContext().createCGImage(composed, from: canvas) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: side, height: side))
    }

    /// What the code says, read back out of its picture the way a phone would. For a check that what
    /// is drawn is what was meant.
    static func decode(_ image: NSImage) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        else { return nil }
        let features = detector.features(in: CIImage(cgImage: cgImage))
        return features.compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }
}
