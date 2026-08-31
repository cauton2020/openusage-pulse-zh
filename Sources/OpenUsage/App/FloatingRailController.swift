import AppKit
import SwiftUI

/// Owns the floating rail's window: a borderless, non-activating panel that parks itself against a
/// screen edge (or free on the desktop) and shows the OpenCode / Cursor quota rings.
///
/// Deliberately separate from `StatusItemController`: the two windows share the stores but nothing
/// else, and the rail's mouse handling (drag and click-to-refresh, taken by the window itself) has no
/// business anywhere near the dashboard panel.
///
/// The panel keeps a fixed height whatever is switched on. It used to be tempting to resize it to the
/// rail, but the frame is the coordinate space the SwiftUI content is laid out in, so resizing it
/// moves the rail *within* that space by the same amount its window moved on screen — and inside an
/// animation, SwiftUI dutifully animates the jump. A panel that never resizes cannot do that, and the
/// spare height costs nothing: it's transparent, and macOS routes clicks through the transparent parts
/// of a non-opaque window.
@MainActor
final class FloatingRailController {
    private let store: FloatingRailStore
    private let panel: FloatingRailPanel

    init(container: AppContainer) {
        let store = container.floatingRail
        self.store = store

        panel = FloatingRailPanel(
            contentRect: NSRect(x: 0, y: 0, width: RailLayout.panelWidth, height: RailLayout.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        configurePanel()

        let hostingView = NSHostingView(
            rootView: FloatingRailView(
                store: store,
                dataStore: container.dataStore,
                registry: container.registry
            )
        )
        hostingView.sizingOptions = []
        hostingView.frame = NSRect(x: 0, y: 0, width: RailLayout.panelWidth, height: RailLayout.panelHeight)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView

        // What the panel can be picked up by. Collapsed there's no rail on screen to grab, only the
        // sliver — a press in the sixty points of empty air where the rail *would* be must go to
        // whatever is behind the panel, not move it.
        panel.grabArea = { [store] in
            store.isExpanded
                ? RailHitArea.rail(edge: store.edge, railHeight: store.railHeight, railTop: store.railTop)
                : RailHitArea.strip(edge: store.edge, railHeight: store.railHeight, railTop: store.railTop)
        }
        // Separate from `grabArea` on purpose: collapsed, what's grabbed is the sliver, but what's
        // *placed* is still the rail — the stored position is the rail's, and handing the placement a
        // 20pt sliver where it expects a 64pt rail would throw the panel across the screen.
        panel.railFrame = { [store] in
            RailHitArea.rail(edge: store.edge, railHeight: store.railHeight, railTop: store.railTop)
        }
        panel.store = store
        panel.onClick = { [store, weak container] point in
            guard store.isExpanded, let container else { return }
            let providerIDs = store.providerIDs
            guard let index = RailHitArea.ringIndex(
                at: point,
                itemCount: providerIDs.count,
                railTop: store.railTop,
                edge: store.edge
            ), index < providerIDs.count else { return }
            let providerID = providerIDs[index]
            AppLog.info(.statusItem, "Floating rail: manual refresh of \(providerID)")
            Task { await container.dataStore.refresh(providerID: providerID, force: true) }
        }

        // Choosing a position in Settings only changes the stored placement; without this the content
        // would mirror while the window stayed where it was, leaving the rail stranded mid-screen.
        store.onChange = { [weak self] in self?.apply() }
        apply()
    }

    /// Brings the panel in line with the preferences and the provider set, and re-arms itself for the
    /// next change. Mirrors `StatusItemController.applyTransparency`'s observation re-arm, since
    /// `withObservationTracking`'s `onChange` is one-shot.
    private func apply() {
        // Reading the item count inside the tracked block matters: switching a provider off in
        // Customize shortens the rail, and where the rail sits inside the panel is worked out from its
        // height — so the placement has to be redone or the rail drifts from where it was left.
        let (isEnabled, hasProviders) = withObservationTracking {
            (store.isEnabled, store.itemCount > 0)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.apply() }
        }

        guard isEnabled, hasProviders else {
            if panel.isVisible {
                panel.orderOut(nil)
                AppLog.info(.statusItem, "Floating rail hidden")
            }
            return
        }

        place()
        if !panel.isVisible {
            panel.orderFrontRegardless()
            AppLog.info(.statusItem, "Floating rail shown (\(store.providerIDs.joined(separator: ", ")))")
        }
    }

    private func configurePanel() {
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        // On every ordinary desktop Space, and alongside a full-screen app — the rail is only useful
        // if it's there while you work. `.stationary` keeps it from sliding with a Space switch.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }

    /// Parks the panel where the rail was last left.
    private func place() {
        guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let layout = store.layout(
            in: screen.visibleFrame,
            panelHeight: RailLayout.panelHeight,
            railHeight: store.railHeight
        )
        panel.setFrame(layout.frame, display: true)
        store.setRailTop(layout.railTop)
    }
}

/// The panel, which also owns dragging itself around.
///
/// `sendEvent` sees every event the window server hands this window, before any of SwiftUI's hit
/// testing. That matters: a press only reaches a view inside `NSHostingView` if SwiftUI claims the
/// point first, and laying a shape over the whole rail to claim the empty space between the rings
/// would swallow presses rather than pass them down. Taking the events here can't be undone by
/// anything SwiftUI does.
///
/// What's dragged is the **rail**, not the window: the window is taller than the rail (it carries the
/// headroom that keeps a provider toggle from resizing it), and the stored position is the rail's.
private final class FloatingRailPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// What can be taken hold of, in the panel's own top-left coordinates: the rail when it's drawn
    /// out, its sliver when it isn't.
    var grabArea: (() -> CGRect)?
    /// The rail's own rect, whatever is currently on screen.
    var railFrame: (() -> CGRect)?
    /// A short press that ended without moving the panel. The controller maps it to a ring; empty rail
    /// space stays drag-only.
    var onClick: ((CGPoint) -> Void)?
    var store: FloatingRailStore?

    /// Where on the rail the pointer took hold, so the panel doesn't jump to centre itself under the
    /// pointer when the drag starts. `nil` when no drag is in progress.
    private var grab: CGSize?
    private var pressedAt: CGPoint?
    private var didDrag = false

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where begin(event): return
        case .leftMouseDragged where carry(): return
        case .leftMouseUp where finish(): return
        default: super.sendEvent(event)
        }
    }

    private func begin(_ event: NSEvent) -> Bool {
        let location = local(event)
        guard let area = grabArea?(), let rail = railFrame?(), area.contains(location) else {
            return false
        }
        // Measured against the rail even when the sliver is what was grabbed, so the pointer keeps its
        // hold on the rail rather than on whichever stand-in was on screen at the time. Screen
        // coordinates run bottom-up, so the rail's bottom edge is its distance from the window's top
        // subtracted from the window's top.
        let origin = CGPoint(x: frame.minX + rail.minX, y: frame.maxY - rail.maxY)
        let pointer = NSEvent.mouseLocation
        grab = CGSize(width: pointer.x - origin.x, height: pointer.y - origin.y)
        pressedAt = location
        didDrag = false
        return true
    }

    private func carry() -> Bool {
        guard let grab, let store,
              let screen = screen ?? NSScreen.main,
              let rail = railFrame?()
        else { return false }

        let visible = screen.visibleFrame
        let pointer = NSEvent.mouseLocation

        if !didDrag {
            didDrag = true
            store.isDragging = true
        }

        // Where the rail would like to be, kept wholly on screen.
        let wanted = CGPoint(
            x: min(max(pointer.x - grab.width, visible.minX), visible.maxX - rail.width),
            y: min(max(pointer.y - grab.height, visible.minY), visible.maxY - rail.height)
        )
        // Docking is decided *during* the drag, not on release: a snap that waited for mouse-up would
        // jump the panel out from under the pointer.
        let dock = FloatingRailStore.dock(forRailAt: wanted.x, in: visible)
        let ratios = FloatingRailStore.ratios(forRailAt: wanted, in: visible, railHeight: rail.height)
        store.record(dock: dock, horizontalRatio: ratios.h, verticalRatio: ratios.v)

        // One source of truth for the geometry: ask the placement where that puts things rather than
        // working it out a second way here.
        let layout = store.layout(in: visible, panelHeight: frame.height, railHeight: rail.height)
        setFrame(layout.frame, display: true)
        store.setRailTop(layout.railTop)
        return true
    }

    private func finish() -> Bool {
        guard grab != nil else { return false }
        let click = didDrag ? nil : pressedAt
        grab = nil
        pressedAt = nil
        didDrag = false
        store?.isDragging = false
        if let click { onClick?(click) }
        return true
    }

    /// The event's location in the panel's own coordinates, with the origin at the top-left corner to
    /// match SwiftUI — which is the space the hit areas are given in.
    private func local(_ event: NSEvent) -> CGPoint {
        CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
    }
}
