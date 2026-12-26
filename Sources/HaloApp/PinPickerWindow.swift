import AppKit
import SwiftUI

/// Tiny modal-ish picker that appears when the user commits onto an empty slot.
/// Hosted in its own NSWindow so it doesn't depend on the Settings tab being open.
@MainActor
final class PinPickerWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var completion: ((String?) -> Void)?
    private var sessionToken: UInt64 = 0

    func show(forSlot slot: Int, completion: @escaping (String?) -> Void) {
        sessionToken &+= 1
        let token = sessionToken
        if let priorWindow = window {
            priorWindow.delegate = nil
            window = nil
            let priorCompletion = self.completion
            self.completion = nil
            priorWindow.close()
            priorCompletion?(nil)
            guard token == sessionToken else {
                completion(nil)
                return
            }
        } else if let priorCompletion = self.completion {
            self.completion = nil
            priorCompletion(nil)
            guard token == sessionToken else {
                completion(nil)
                return
            }
        }

        self.completion = completion
        let host = NSHostingController(rootView: PinPickerView { [weak self] picked in
            self?.finish(with: picked, token: token)
        })
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = String.localizedStringWithFormat(
            NSLocalizedString("Pin to slot %d", comment: "Pin picker window title"),
            slot + 1
        )
        w.contentViewController = host
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.delegate = self

        // Centre on the screen the cursor is currently on — multi-display
        // users expect the picker to land on their active display, not
        // always on `NSScreen.main`.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = w.frame.size
            w.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            ))
        }

        self.window = w
        NSApp.setActivationPolicy(.regular)
        w.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow, closingWindow === window else { return }
        closingWindow.delegate = nil
        window = nil
        let pendingCompletion = completion
        completion = nil
        restoreActivationPolicyIfNeeded(excluding: closingWindow)
        pendingCompletion?(nil)
    }

    private func finish(with picked: String?, token: UInt64) {
        guard token == sessionToken else { return }
        let pendingCompletion = completion
        completion = nil
        close()
        pendingCompletion?(picked)
    }

    private func close() {
        let closingWindow = window
        closingWindow?.delegate = nil
        window = nil
        completion = nil
        closingWindow?.close()
        if let closingWindow {
            restoreActivationPolicyIfNeeded(excluding: closingWindow)
        }
    }

    private func restoreActivationPolicyIfNeeded(excluding closingWindow: NSWindow) {
        let otherWindowVisible = NSApp.windows.contains {
            $0 !== closingWindow && ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled)
        }
        if !otherWindowVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

/// Live empty-slot picker body. Thin host around the shared `AppListPicker`;
/// the window chrome + "Pin to slot N" title come from
/// `PinPickerWindowController`.
private struct PinPickerView: View {
    let onPick: (String?) -> Void

    var body: some View {
            AppListPicker(onPick: onPick)
            // Explicit frame: the NSHostingController would otherwise collapse
            // to the content's intrinsic size and the window would show only
            // chrome + the search row.
            .frame(width: 560, height: 640)
    }
}
