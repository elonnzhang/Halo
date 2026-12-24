import AppKit
import SwiftUI
import HaloCore

/// A non-key panel behind the launcher, never a hit target. Replacing its
/// hosting tree on each presentation cancels the previous dwell task.
@MainActor
final class StudioBackdropPanel {
    private var panel: NSPanel?

    func present(behind wheel: NSPanel, on screen: NSScreen, state: HaloState) {
        guard state.artwork.theme.needsBackdrop else { hide(); return }
        let window = panel ?? NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        if panel == nil {
            window.level = NSWindow.Level(rawValue: wheel.level.rawValue - 1)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel = window
        }
        let frame = screen.frame
        let visible = screen.visibleFrame
        let reserved = CGRect(x: wheel.frame.minX - visible.minX, y: visible.maxY - wheel.frame.maxY,
                              width: wheel.frame.width, height: wheel.frame.height)
        let center = UnitPoint(x: (wheel.frame.midX - frame.minX) / frame.width,
                               y: (frame.maxY - wheel.frame.midY) / frame.height)
        let host = NSHostingView(rootView: ZStack(alignment: .topLeading) {
            StudioBackground(artwork: state.artwork, center: center, live: true)
            if state.artwork.theme.clock.visible || state.artwork.theme.agents.visible {
                DwellWidgets(state: state, reserved: reserved)
                    .frame(width: visible.width, height: visible.height)
                    .offset(x: visible.minX - frame.minX, y: frame.maxY - visible.maxY)
            }
        }.frame(width: frame.width, height: frame.height))
        host.sizingOptions = []
        let wasVisible = window.isVisible
        window.setFrame(frame, display: false)
        window.contentView = host
        if !wasVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.alphaValue = 0
            window.order(.below, relativeTo: wheel.windowNumber)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        } else {
            window.alphaValue = 1
            window.order(.below, relativeTo: wheel.windowNumber)
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
    }
}

private struct DwellWidgets: View {
    @ObservedObject var state: HaloState
    let reserved: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ready = false

    var body: some View {
        let idle = state.phase == .idle && state.activeArc == nil && !state.isGridMode
        return ZStack {
            if ready && idle {
                StudioWidgets(
                    theme: state.artwork.theme,
                    activity: state.studioActivity,
                    profileID: state.activeProfileID,
                    avoiding: reserved
                )
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: ready && idle)
        .task(id: idle) {
            ready = false
            guard idle else { return }
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            ready = true
        }
    }
}
