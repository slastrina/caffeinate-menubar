import AppKit
import SwiftUI

/// Works around a `MenuBarExtra(.window)` quirk: when the dropdown's content
/// gets shorter (e.g. idle → running hides the flag pickers), the panel keeps
/// its old, taller frame and SwiftUI centers the content inside it, leaving a
/// transparent gap between the menubar and the visible dropdown.
///
/// Placed as a `.background` of the root view, this view always has the
/// content's size; whenever that differs from the window's content height it
/// resizes the panel to match, keeping the top edge pinned under the menubar.
struct MenuWindowHeightFitter: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FitterView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? FitterView)?.scheduleFit()
    }

    final class FitterView: NSView {
        private var fitScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFit()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleFit()
        }

        func scheduleFit() {
            guard !fitScheduled else { return }
            fitScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.fitScheduled = false
                self?.fit()
            }
        }

        private func fit() {
            guard let window, let contentView = window.contentView else { return }
            let delta = frame.height - contentView.bounds.height
            guard frame.height > 0, abs(delta) > 0.5 else { return }
            var windowFrame = window.frame
            windowFrame.origin.y -= delta
            windowFrame.size.height += delta
            window.setFrame(windowFrame, display: true)
        }
    }
}
