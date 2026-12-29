import Foundation

/// Pure drag-and-drop recovery policy for Settings wheel and profile bar drag sessions.
///
/// Determines when exiting a drag container, releasing the mouse button
/// outside the container, or changing window/system lifecycle state should
/// clear stale drag state, without running any background polling while idle.
public enum WheelDragDropPolicy: Sendable {
    /// Returns `true` when the primary mouse button (bit 0) is no longer
    /// pressed, indicating an active drag session has ended or been cancelled.
    public static func shouldClearDragOnDropExit(pressedMouseButtons: Int) -> Bool {
        (pressedMouseButtons & 1) == 0
    }

    /// Returns `true` when window or system lifecycle changes require clearing
    /// active drag state (window closed, miniaturized, or system-suspended).
    public static func shouldClearDragOnLifecycleChange(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isWindowOpen || isMiniaturized || isSystemSuspended
    }

    /// Returns `true` when window or system lifecycle changes require tearing
    /// down transient wheel editing surfaces (slot popover, pending picker
    /// handoff, and floating `NSColorPanel`).
    public static func shouldDismissTransientEditorOnLifecycleChange(
        isWindowOpen: Bool,
        isMiniaturized: Bool,
        isSystemSuspended: Bool
    ) -> Bool {
        !isWindowOpen || isMiniaturized || isSystemSuspended
    }

    /// Returns `true` only while a drag is active, the pointer has exited
    /// the drag container with the primary button still held, and the host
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
