import AppKit
import SwiftUI

/// A drawn control whose **whole box** is both the pointer's target and the press's target.
///
/// The ＋ in the sidebar is drawn in SwiftUI and takes its input from AppKit, because a SwiftUI
/// `Button` in that header failed on both counts the owner could see:
///
/// * `onHover` could miss the exit it promises and leave the ＋ bright with the pointer nowhere
///   near it (0.1.707, 0.1.708).
/// * A press landed only in part of the square — "at some points like the center of the button it
///   doesn't register the click" (0.1.709). A `Button`'s press is resolved through its label's
///   content shape inside a scroll view whose own machinery also tracks the pointer; the gap is
///   not something a second modifier closes reliably.
///
/// An `NSView` that returns **itself** from `hitTest` has no gap to miss: its bounds are the
/// target, every pixel of them, and its own `NSTrackingArea` is told about both crossings —
/// enter *and* exit, including the pointer already resting on it when it is installed.
///
/// It draws nothing. The button's appearance stays in SwiftUI, where the theme tokens live; this
/// view exists only so that the pixels which *show* the control are the pixels that *answer* it.
struct PointerButton: NSViewRepresentable {
    /// The accessible name. An icon has none of its own.
    var label: String
    /// The hover tooltip. Set on the view rather than with `.help()`: the view is in front, so a
    /// SwiftUI tooltip behind it would never be asked for.
    var tooltip: String?
    /// `true` when the pointer is over the box, `false` when it is not. Called on both edges.
    var onHover: (Bool) -> Void
    /// The press, delivered on the way **down** — which is what a menu button does, and it means
    /// the menu's own tracking loop owns the release rather than racing this view for it.
    var onPress: () -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PressView()
        view.onHover = onHover
        view.onPress = onPress
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(label)
        view.toolTip = tooltip
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? PressView else { return }
        view.onHover = onHover
        view.onPress = onPress
        view.setAccessibilityLabel(label)
        view.toolTip = tooltip
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        // The closure holds SwiftUI state that is going away with the view: nothing may call it.
        (nsView as? PressView)?.onHover = nil
        (nsView as? PressView)?.onPress = nil
    }

    final class PressView: NSView {
        var onHover: ((Bool) -> Void)?
        var onPress: (() -> Void)?

        private var area: NSTrackingArea?
        /// What was last reported, so a repeated enter at the same pixel is not a state write.
        private var reported: Bool?
        private var windowTokens: [NSObjectProtocol] = []

        override var isOpaque: Bool { false }

        /// The whole box, corners included.
        ///
        /// AppKit hands this a point in the **superview's** coordinates, so the test converts it
        /// back into this view's own bounds rather than comparing the two spaces directly.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let superview else { return self }
            return bounds.contains(convert(point, from: superview)) ? self : nil
        }

        /// A click on the sidebar's header must not be the click that steals focus from the
        /// composer while the owner is typing.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            onPress?()
        }

        // MARK: - Pointer

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let installed = area { removeTrackingArea(installed) }
            // `.inVisibleRect`: the rect is this view's own visible bounds, kept current by AppKit
            // through every resize and rebuild, instead of a rect captured once at install.
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            self.area = area
            // Installed mid-hover: no crossing is coming, so read the pointer once — deferred by a
            // runloop turn, because `updateTrackingAreas` runs inside a layout pass and the answer
            // is written into SwiftUI state.
            DispatchQueue.main.async { [weak self] in self?.syncToPointer() }
        }

        override func mouseEntered(with event: NSEvent) { report(true) }

        override func mouseExited(with event: NSEvent) { report(false) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeWindowObservers()
            guard let window else {
                // Out of the hierarchy: the callback would write state during the update that is
                // dismantling this view. Forgetting what was reported is enough.
                reported = nil
                return
            }
            // `.activeInKeyWindow` goes quiet when the window stops being key and sends no exit, so
            // the state is cleared on the way out and re-read on the way back in.
            let center = NotificationCenter.default
            windowTokens = [
                center.addObserver(forName: NSWindow.didResignKeyNotification,
                                   object: window, queue: .main) { [weak self] _ in
                    self?.report(false)
                },
                center.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                   object: window, queue: .main) { [weak self] _ in
                    self?.syncToPointer()
                },
                // A menu opens in its own window with its own event loop: the pointer leaves this
                // box the moment it does, and it comes back when the menu closes — and neither edge
                // is guaranteed to deliver a crossing. Both are read instead.
                center.addObserver(forName: NSMenu.didBeginTrackingNotification,
                                   object: nil, queue: .main) { [weak self] _ in
                    self?.report(false)
                    self?.reported = nil
                },
                center.addObserver(forName: NSMenu.didEndTrackingNotification,
                                   object: nil, queue: .main) { [weak self] _ in
                    self?.reported = nil
                    DispatchQueue.main.async { self?.syncToPointer() }
                },
            ]
            syncToPointer()
        }

        /// Reports what the pointer is doing right now. Used where no crossing can be expected.
        private func syncToPointer() {
            guard let window, window.isKeyWindow else { return }
            report(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }

        private func report(_ inside: Bool) {
            guard reported != inside else { return }
            reported = inside
            onHover?(inside)
        }

        private func removeWindowObservers() {
            let center = NotificationCenter.default
            for token in windowTokens { center.removeObserver(token) }
            windowTokens = []
        }

        deinit { removeWindowObservers() }
    }
}
