import Foundation
import Observation

/// Where the user can park the rail, as Settings offers it.
enum RailPosition: String, CaseIterable, Hashable, Sendable {
    case left
    case right
    case free

    var label: String {
        switch self {
        case .left: return "Left Edge"
        case .right: return "Right Edge"
        case .free: return "Free"
        }
    }
}

/// The floating rail's preferences and where it's parked.
///
/// Read by both halves of the feature: the SwiftUI content (which decides what's drawn) and the
/// AppKit panel (`FloatingRailController`, which owns the window and the drag), the same split
/// `PopoverTransparencyStore` uses.
///
/// The stored position is the **rail's**, not the window's, and it's kept as fractions of the room the
/// rail has to move in rather than absolute points — so the rail lands somewhere sensible when the
/// display, the menu bar, or the Dock changes between runs.
@MainActor
@Observable
final class FloatingRailStore {
    /// The providers the rail can show. OpenCode and Cursor both report a real subscription quota from
    /// the account itself, which is what a ring can honestly draw.
    static let candidateProviderIDs = ["opencode", "cursor"]

    /// How close the rail has to get to a side of the screen before it fuses to it. Generous enough to
    /// hit on purpose, tight enough that parking the rail *near* an edge still works.
    static let dockDistance: CGFloat = 32

    enum Key {
        static let enabled = "floatingRail.enabled"
        static let autoCollapse = "floatingRail.autoCollapse"
        static let dock = "floatingRail.dock"
        static let horizontalRatio = "floatingRail.horizontalRatio"
        static let verticalRatio = "floatingRail.verticalRatio"

        static let all = [enabled, autoCollapse, dock, horizontalRatio, verticalRatio]
    }

    /// Off by default: the dashboard is the app's front door, and a window that parks itself over the
    /// user's work is opt-in.
    /// The controller observes this directly (`withObservationTracking`), so flipping it needs no
    /// `onChange` hop — that callback is for placement changes the observation doesn't cover.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Key.enabled)
        }
    }

    /// Whether a docked rail winds down to its sliver once the pointer leaves. Never applies to a
    /// floating rail: out on the desktop it's where the user deliberately put it, and a pill hiding in
    /// the middle of the screen is neither out of the way nor easy to find again.
    var autoCollapse: Bool {
        didSet {
            guard autoCollapse != oldValue else { return }
            defaults.set(autoCollapse, forKey: Key.autoCollapse)
        }
    }

    private(set) var dock: RailDock
    /// 0 puts the rail against the left of the usable area, 1 against the right. Only meaningful while
    /// floating.
    private(set) var horizontalRatio: Double
    /// 0 puts the rail's top at the top of the usable area, 1 its bottom at the bottom.
    private(set) var verticalRatio: Double

    /// Where the rail's top edge sits inside the panel, measured downwards from the panel's top —
    /// SwiftUI's direction.
    ///
    /// Written by whoever last placed the window, because it can only be worked out from the screen:
    /// the window is kept inside the visible area, so a rail parked near the top or bottom has to
    /// travel *within* the window for that last stretch.
    private(set) var railTop: CGFloat = 0

    /// True while the rail is being carried across the screen. The drag belongs to the window, so this
    /// is how the content hears about it — a rail isn't allowed to hide out from under the hand
    /// holding it.
    var isDragging = false

    /// Whether the rail is drawn out in full or wound down to its sliver. Decided by the content (it
    /// depends on where the pointer is) and mirrored here because the window has to know how much of
    /// itself can be taken hold of.
    var isExpanded = true

    /// Called when the placement or the on/off state changes by a route that hasn't already moved the
    /// window — the Settings picker, say. `FloatingRailController` uses it to re-place the panel.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let orderedEnabledProviderIDs: () -> [String]

    /// `orderedEnabledProviderIDs` is injected so the store never reaches into the layout or
    /// enablement stores itself — same closure-injection the other stores use.
    init(
        defaults: UserDefaults = .standard,
        orderedEnabledProviderIDs: @escaping () -> [String] = { FloatingRailStore.candidateProviderIDs }
    ) {
        self.defaults = defaults
        self.orderedEnabledProviderIDs = orderedEnabledProviderIDs
        self.isEnabled = defaults.bool(forKey: Key.enabled)
        self.autoCollapse = defaults.object(forKey: Key.autoCollapse) as? Bool ?? true
        self.dock = Self.storedDock(defaults)
        self.horizontalRatio = (defaults.object(forKey: Key.horizontalRatio) as? Double ?? 1).clampedToUnitRange
        self.verticalRatio = (defaults.object(forKey: Key.verticalRatio) as? Double ?? 0.5).clampedToUnitRange
    }

    /// The providers the rail actually draws, in the user's provider order. Empty when the user turned
    /// both of them off in Customize — the controller then hides the window rather than showing an
    /// empty pill.
    var providerIDs: [String] { orderedEnabledProviderIDs() }

    var itemCount: Int { providerIDs.count }

    var railHeight: CGFloat { RailLayout.height(for: itemCount) }

    /// Which way the rail's back faces: docked, the edge it's fused to; floating, the half of the
    /// screen it's standing in.
    var edge: RailEdge { dock.edge ?? (horizontalRatio < 0.5 ? .left : .right) }

    var isDocked: Bool { dock.isDocked }

    /// The Settings picker's view of `dock`.
    var position: RailPosition {
        get {
            switch dock {
            case .edge(.left): return .left
            case .edge(.right): return .right
            case .floating: return .free
            }
        }
        set {
            switch newValue {
            case .left: update(dock: .edge(.left))
            case .right: update(dock: .edge(.right))
            case .free: update(dock: .floating)
            }
        }
    }

    /// Changes where the rail should sit and asks for it to be moved there.
    func update(dock: RailDock) {
        guard dock != self.dock else { return }
        record(dock: dock, horizontalRatio: horizontalRatio, verticalRatio: verticalRatio)
        onChange?()
    }

    /// Stores a placement the rail is already at. Used by the drag, which moves the window itself as
    /// the pointer goes — asking for it to be moved again would fight the drag over the same frame.
    func record(dock: RailDock, horizontalRatio: Double, verticalRatio: Double) {
        self.dock = dock
        self.horizontalRatio = horizontalRatio.clampedToUnitRange
        self.verticalRatio = verticalRatio.clampedToUnitRange

        switch dock {
        case .edge(let edge): defaults.set(edge.rawValue, forKey: Key.dock)
        case .floating: defaults.set("floating", forKey: Key.dock)
        }
        defaults.set(self.horizontalRatio, forKey: Key.horizontalRatio)
        defaults.set(self.verticalRatio, forKey: Key.verticalRatio)
    }

    func setRailTop(_ value: CGFloat) {
        guard abs(railTop - value) > 0.5 else { return }
        railTop = value
    }

    /// Settings' "Reset All Settings": back to hidden, right-edge, auto-hiding.
    func resetToDefaults() {
        for key in Key.all {
            defaults.removeObject(forKey: key)
        }
        autoCollapse = true
        dock = .edge(.right)
        horizontalRatio = 1
        verticalRatio = 0.5
        isEnabled = false
    }

    // MARK: - Geometry

    /// Everything the AppKit side needs to place the window: the window's frame, and where the rail
    /// sits inside it.
    ///
    /// The two are worked out together because they trade off. The rail's place on screen is what the
    /// user chose; the window is then aligned to it and pushed back inside the visible area if that
    /// put it partly off screen, and whatever that push cost is handed back as `railTop` so the rail
    /// itself doesn't move.
    struct Layout: Equatable {
        let frame: CGRect
        let railTop: CGFloat
    }

    func layout(in visible: CGRect, panelHeight: CGFloat, railHeight: CGFloat) -> Layout {
        let railWidth = RailLayout.width
        let panelWidth = RailLayout.panelWidth
        let cardInset = panelWidth - railWidth

        let railX: CGFloat = switch dock {
        case .edge(.left): visible.minX
        case .edge(.right): visible.maxX - railWidth
        case .floating:
            // Floating means *not touching*. Without this, switching to free placement while the
            // stored position is still the docked one leaves the rail flush against the side of the
            // screen wearing the silhouette of something that isn't.
            min(
                max(
                    visible.minX + CGFloat(horizontalRatio) * max(visible.width - railWidth, 0),
                    visible.minX + Self.dockDistance
                ),
                max(visible.maxX - railWidth - Self.dockDistance, visible.minX + Self.dockDistance)
            )
        }

        // The panel is wider than the rail (it holds the hover card). Docked right, the extra width
        // hangs off the inner side so the rail stays welded to the edge.
        var windowX = edge.isLeft ? railX : railX - cardInset
        windowX = min(max(windowX, visible.minX), max(visible.maxX - panelWidth, visible.minX))

        // Keep clear of the menu bar and the Dock. A rail that sat on the visible-area edge would
        // expand its flare and hover card into the menu bar, and the top would read as clipped.
        let room = Self.verticalRoom(in: visible)

        // Screen coordinates run bottom-up, so ratio 0 — the rail at the top — is the highest y.
        let railY = room.minY + CGFloat(1 - verticalRatio) * max(room.height - railHeight, 0)

        let windowY = min(
            max(railY + railHeight / 2 - panelHeight / 2, room.minY),
            max(room.maxY - panelHeight, room.minY)
        )

        return Layout(
            frame: CGRect(x: windowX, y: windowY, width: panelWidth, height: panelHeight),
            railTop: min(max(windowY + panelHeight - railY - railHeight, 0), max(panelHeight - railHeight, 0))
        )
    }

    /// The two ratios that would put the rail at a given spot on screen.
    static func ratios(forRailAt origin: CGPoint, in visible: CGRect, railHeight: CGFloat) -> (h: Double, v: Double) {
        let across = max(visible.width - RailLayout.width, 0)
        let room = verticalRoom(in: visible)
        let down = max(room.height - railHeight, 0)
        return (
            across > 0 ? Double((origin.x - visible.minX) / across) : 0.5,
            down > 0 ? 1 - Double((origin.y - room.minY) / down) : 0.5
        )
    }

    /// The band the rail is allowed to travel in vertically: the visible frame, inset so a rail
    /// parked at either end still has room to expand without going under the menu bar or the Dock.
    static func verticalRoom(in visible: CGRect) -> CGRect {
        let inset = RailLayout.screenInset
        guard visible.height > inset * 2 else { return visible }
        return visible.insetBy(dx: 0, dy: inset)
    }

    /// Where a rail dragged to `railX` should fuse, if anywhere.
    static func dock(forRailAt railX: CGFloat, in visible: CGRect) -> RailDock {
        if railX - visible.minX <= dockDistance { return .edge(.left) }
        if visible.maxX - (railX + RailLayout.width) <= dockDistance { return .edge(.right) }
        return .floating
    }

    private static func storedDock(_ defaults: UserDefaults) -> RailDock {
        switch defaults.string(forKey: Key.dock) {
        case "floating": return .floating
        case let stored?: return .edge(RailEdge(rawValue: stored) ?? .right)
        case nil: return .edge(.right)
        }
    }
}

private extension Double {
    var clampedToUnitRange: Double { min(max(self, 0), 1) }
}
