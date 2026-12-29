import Foundation

/// Pure drag-and-drop recovery policy for `BindingWheelView`.
///
/// Determines when exiting the wheel container or releasing the mouse button
/// outside the wheel should clear stale drag state, without running any
/// background polling while idle.
public enum WheelDragDropPolicy: Sendable {
    /// Returns `true` when the primary mouse button (bit 0) is no longer
    /// pressed, indicating an active drag session has ended or been cancelled.
    public static func shouldClearDragOnDropExit(pressedMouseButtons: Int) -> Bool {
        (pressedMouseButtons & 1) == 0
    }

    /// Returns `true` only while a pin drag is active, the pointer has exited
    /// the wheel container with the primary button still held, and the host
    /// window is open, unminiaturized, and not system-suspended.
    public static func shouldWatchExternalDropRelease(
        hasActiveDrag: Bool,
        isPointerOutsideWheel: Bool,
        isWindowOpen: Bool,
        isMiniaturized: Bool = false,
        isSystemSuspended: Bool = false
    ) -> Bool {
        hasActiveDrag
            && isPointerOutsideWheel
            && isWindowOpen
            && !isMiniaturized
            && !isSystemSuspended
    }
}
