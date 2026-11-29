import CoreGraphics
import Observation
import TaskBarCore

/// What the control bar shows, and the one place the overlay windows and the bar share the
/// selection through.
///
/// The selection itself changes on every pointer move; the bar reads only the few facts below, which
/// change rarely, so a mouse move does not rebuild its views.
@MainActor
@Observable
final class CapturePickerModel {
    /// What the control bar draws.
    struct BarState: Equatable {
        var mode: CaptureSelection.Mode
        var capturesMicrophone: Bool
        var capturesSystemAudio: Bool
        var helpText: String
        /// Why Record is unavailable, or nil when it is available.
        var recordBlockedReason: String?
    }

    private(set) var bar: BarState
    /// A line the caller wants said, such as where the recording will be saved.
    let note: String?

    @ObservationIgnored private(set) var selection: CaptureSelection
    /// Called after every change, so that the overlays are redrawn.
    @ObservationIgnored var onChange: () -> Void = {}
    /// Called when an event ends the picker.
    @ObservationIgnored var onReaction: (CaptureSelection.Reaction) -> Void = { _ in }

    init(selection: CaptureSelection, note: String?) {
        self.selection = selection
        self.note = note
        bar = Self.barState(of: selection)
    }

    private static func barState(of selection: CaptureSelection) -> BarState {
        BarState(
            mode: selection.mode,
            capturesMicrophone: selection.capturesMicrophone,
            capturesSystemAudio: selection.capturesSystemAudio,
            helpText: selection.helpText,
            recordBlockedReason: selection.recordBlockedReason
        )
    }

    private func apply(_ change: (inout CaptureSelection) -> CaptureSelection.Reaction) {
        let reaction = change(&selection)
        let state = Self.barState(of: selection)
        if state != bar { bar = state }
        onChange()
        if reaction != .none { onReaction(reaction) }
    }

    // MARK: Events from the overlays

    func pointerMoved(to point: CGPoint?) { apply { $0.pointerMoved(to: point); return .none } }
    func mouseDown(at point: CGPoint) { apply { $0.mouseDown(at: point); return .none } }
    func mouseDragged(to point: CGPoint) { apply { $0.mouseDragged(to: point); return .none } }
    func mouseUp(at point: CGPoint) { apply { $0.mouseUp(at: point) } }

    // MARK: Commands from the keys and the bar

    func perform(_ command: CaptureSelection.Command) { apply { $0.perform(command) } }
    func toggleMicrophone() { apply { $0.toggleMicrophone(); return .none } }
    func toggleSystemAudio() { apply { $0.toggleSystemAudio(); return .none } }
}
