import AppKit
import SwiftUI

/// Reports when the pointer enters the view it's attached to.
///
/// SwiftUI's `.onHover` installs a tracking area scoped to the active application. OpenUsage is an
/// `LSUIElement` accessory behind a non-activating panel that never becomes key, so it's essentially
/// never the active app and `.onHover` would stay silent. An `.activeAlways` tracking area reports
/// regardless of which app is frontmost.
///
/// Only entering is reported, deliberately. Exits aren't trustworthy here: views appearing and
/// animating under a stationary pointer fire spurious exits, and acting on one closes the rail, which
/// puts the pointer back on the sliver, which opens it again. Whether the pointer has really left is
/// answered by `RailPointerWatcher` instead.
///
/// Attach as a background so it takes the frame of whatever it's tracking.
struct RailPointerEntryReporter: NSViewRepresentable {
    let onEnter: () -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onEnter = onEnter
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onEnter = onEnter
    }

    final class TrackingView: NSView {
        var onEnter: (() -> Void)?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            // `.inVisibleRect` keeps the area sized to the view on its own, so it's installed once and
            // left alone. Tearing it down and re-adding it on every layout pass is itself a source of
            // phantom enter/exit events.
            guard trackingAreas.isEmpty else { return }
            addTrackingArea(
                NSTrackingArea(
                    rect: .zero,
                    options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                    owner: self
                )
            )
        }

        override func mouseEntered(with event: NSEvent) {
            onEnter?()
        }
    }
}

/// Reports where the pointer is inside the panel by sampling its position rather than by listening for
/// enter/exit events.
///
/// The location is given in the tracked view's own coordinates with the origin at its top-left corner,
/// matching SwiftUI, or `nil` when the pointer is outside the panel. Callers decide what counts as
/// "still on the rail" — the window's frame isn't a useful answer, because part of the panel is
/// transparent space the content doesn't occupy.
///
/// Sampling can't be knocked out of sync by an animation, by a view sliding underneath, or by an event
/// that never arrives, which is what makes the show/hide cycle stable.
///
/// Attach as a background of a view that fills the panel.
struct RailPointerWatcher: NSViewRepresentable {
    let onChange: (CGPoint?) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleNSView(_ view: WatcherView, coordinator: ()) {
        view.stop()
    }

    final class WatcherView: NSView {
        var onChange: ((CGPoint?) -> Void)?

        /// Matches SwiftUI's top-left origin, so the reported point can be compared against SwiftUI
        /// frames without flipping it first.
        override var isFlipped: Bool { true }

        /// Fast enough to feel immediate when the pointer leaves, slow enough to be free.
        private static let interval: TimeInterval = 0.15

        private var timer: Timer?
        private var lastReported: CGPoint??

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window == nil ? stop() : start()
        }

        func stop() {
            timer?.invalidate()
            timer = nil
            lastReported = nil
        }

        private func start() {
            guard timer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            // Keep sampling while menus or other modal run loops are up.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        private func sample() {
            guard let window else { return }
            let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
            let local = convert(inWindow, from: nil)
            let point = bounds.contains(local) ? local : nil

            // Only speak up when something actually changed, so a resting pointer doesn't churn
            // SwiftUI state six times a second.
            if let lastReported, Self.isSame(lastReported, point) { return }
            lastReported = point
            onChange?(point)
        }

        private static func isSame(_ a: CGPoint?, _ b: CGPoint?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): abs(a.x - b.x) < 1 && abs(a.y - b.y) < 1
            default: false
            }
        }
    }
}
