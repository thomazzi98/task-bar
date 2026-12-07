import AppKit
import CoreGraphics
import TaskBarCore

/// What the picker has to choose from, read from the system once when it is asked for. Nothing
/// polls: the overlay swallows every click, so the windows do not move while it is open.
@MainActor
enum CaptureCatalog {
    static func candidates() -> CaptureCandidates {
        CaptureCandidates(displays: displays(), windows: windows())
    }

    /// The connected displays, primary first, in the capture coordinate space.
    static func displays() -> [CaptureDisplay] {
        let screens = NSScreen.screens
        guard let primaryHeight = ScreenCoordinates.primaryHeight(ofAppKitFrames: screens.map(\.frame)) else { return [] }
        return screens.compactMap { screen in
            guard let id = DisplayProbe.displayID(of: screen) else { return nil }
            return CaptureDisplay(
                id: id,
                name: screen.localizedName,
                frame: ScreenCoordinates.capture(fromAppKit: screen.frame, primaryHeight: primaryHeight),
                scale: Double(screen.backingScaleFactor)
            )
        }
    }

    /// The ordinary windows of other applications that are on screen now, front to back.
    ///
    /// The Quartz window list is what gives the order, which `NSWindow` does not. Titles come with
    /// Screen Recording only; without it they are empty, which the picker does not need.
    static func windows() -> [CaptureWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return [] }
        let own = getpid()
        return list.compactMap { entry in
            // Layer 0 is where ordinary windows live; the menu bar, the Dock, system overlays and the
            // desktop are on other layers.
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let id = entry[kCGWindowNumber as String] as? UInt32,
                  let owner = entry[kCGWindowOwnerPID as String] as? Int32, owner != own,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return nil }
            // Invisible helper windows, and windows their application keeps out of any capture.
            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha < 0.01 { return nil }
            if let sharing = entry[kCGWindowSharingState as String] as? Int, sharing == 0 { return nil }
            return CaptureWindow(
                id: id,
                frame: frame,
                appName: entry[kCGWindowOwnerName as String] as? String ?? "",
                title: entry[kCGWindowName as String] as? String ?? ""
            )
        }
    }

    /// Where the pointer is, in the capture space.
    static func pointer() -> CGPoint? {
        guard let primaryHeight = ScreenCoordinates.primaryHeight(ofAppKitFrames: NSScreen.screens.map(\.frame)) else { return nil }
        return ScreenCoordinates.capture(fromAppKit: NSEvent.mouseLocation, primaryHeight: primaryHeight)
    }
}
