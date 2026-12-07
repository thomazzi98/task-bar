import AppKit
import ImageIO
import SwiftUI
import TaskBarCore

/// The screenshot a request was sent with, small, with a word saying so. A click opens the file
/// in Preview.
///
/// It takes the picture as a value (nil while it loads) so any state can be drawn without a
/// meeting folder behind it.
struct ScreenshotThumbnail: View {
    let image: NSImage?
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                Group {
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Color.primary.opacity(0.06)
                    }
                }
                .frame(width: 88, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(image == nil)
            .help("Open the screenshot in Preview")
            .accessibilityLabel("Screenshot sent with this request. Opens in Preview.")

            Text("Screen sent")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

/// `ScreenshotThumbnail` for the card that is showing: it finds the file in the meeting's folder
/// and decodes a small copy of it away from the main thread.
struct CardScreenshot: View {
    let card: AnswerCard
    @Environment(MeetingsViewModel.self) private var meetings
    @State private var image: NSImage?

    var body: some View {
        let url = meetings.screenshotURL(for: card)
        ScreenshotThumbnail(image: image) {
            if let url { Self.openInPreview(url) }
        }
        .task(id: url) {
            guard let url else { return }
            image = await Self.thumbnail(of: url)
        }
    }

    private static func thumbnail(of url: URL) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = ImageBuffers.thumbnail(from: source, maximumPixelSize: 240)
            else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }.value
    }

    private static func openInPreview(_ url: URL) {
        let workspace = NSWorkspace.shared
        guard let preview = workspace.urlForApplication(withBundleIdentifier: "com.apple.Preview") else {
            workspace.open(url)
            return
        }
        workspace.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
    }
}
