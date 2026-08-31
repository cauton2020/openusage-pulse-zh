import AppKit
import SwiftUI

/// Which screen side the rail's back faces.
///
/// Docked, it's the edge the rail is fused to. Floating, it's whichever half of the screen the rail
/// currently sits in — the silhouette closes itself off on that side either way.
enum RailEdge: String, Sendable, Hashable {
    case left
    case right

    var isLeft: Bool { self == .left }
}

/// Whether the rail is fused to a screen edge or standing free on the desktop.
enum RailDock: Equatable, Hashable, Sendable {
    case edge(RailEdge)
    case floating

    var edge: RailEdge? {
        if case .edge(let edge) = self { return edge }
        return nil
    }

    var isDocked: Bool { edge != nil }
}

/// Fixed sizes for the floating rail. Shared by the SwiftUI content, the hit-test geometry, and the
/// AppKit panel frame, so the window and what's drawn inside it can't drift apart.
enum RailLayout {
    static let width: CGFloat = 64
    static let horizontalPadding: CGFloat = 10
    /// Breathing room above the first ring, measured from the panel's top. Must stay at least
    /// `flareHeight`: the concave sweep into the screen edge lives in this padding, and content laid
    /// out above the body's flat top would fall outside the silhouette.
    static let verticalPadding: CGFloat = 46

    static let ringDiameter: CGFloat = 36
    static let ringLineWidth: CGFloat = 4
    /// Gap between a ring and the reading beneath it.
    static let ringToTextSpacing: CGFloat = 6
    static let readingFontSize: CGFloat = 13
    /// Rendered line height of the reading label. The panel needs a concrete frame before SwiftUI
    /// lays anything out, so the height is budgeted rather than measured.
    static let readingTextHeight: CGFloat = 15
    /// Vertical gap between two ring items.
    static let itemSpacing: CGFloat = 30

    /// Reach of the rounded corners on the rail's inner side.
    static let cornerRadius: CGFloat = 26
    /// How far the concave flare rises above the body's flat top (and drops below its bottom) on its
    /// way to the screen edge. This is what makes the rail look grown out of the edge rather than
    /// parked next to it.
    static let flareHeight: CGFloat = 24
    /// How far in from the screen edge the flare starts sweeping.
    static let flareWidth: CGFloat = 38

    /// What the rail winds down to when the pointer is elsewhere: a sliver welded to the screen edge.
    /// Six points is easy to hit — throwing the pointer at the edge always lands on it — and the
    /// tracking area around it is wider than the drawing, so approaching from inside works too.
    static let collapsedWidth: CGFloat = 6
    static let collapsedHeight: CGFloat = 96
    static let collapsedHitWidth: CGFloat = 20

    /// Height of one ring plus its reading.
    static let itemHeight: CGFloat = ringDiameter + ringToTextSpacing + readingTextHeight

    /// The most items the panel reserves room for. The window stays this tall whatever is switched
    /// on, so toggling a provider never resizes it — the rail simply draws shorter inside, and the
    /// leftover space is transparent (macOS routes clicks through it).
    static let maximumItemCount = 4

    /// Room kept between the rail and the menu bar / Dock. Without it, a rail parked at the top of
    /// the visible area expands its flare and hover card flush under the menu bar, and the top of
    /// both is covered.
    static let screenInset: CGFloat = 20

    /// Room for the hover detail card that hangs off the rail, plus the pointer and the gap
    /// between its tip and the rail. The panel is this wide at all times so opening a card never
    /// resizes the window (which would drag the rail sideways).
    static var panelWidth: CGFloat { width + RailDetailLayout.cardInset }

    static func height(for itemCount: Int) -> CGFloat {
        let count = CGFloat(max(itemCount, 1))
        return verticalPadding * 2 + itemHeight * count + itemSpacing * (count - 1)
    }

    static var panelHeight: CGFloat { height(for: maximumItemCount) }
}

/// Colour for how much of a limit is gone. The rail's one glance language: green while there's
/// plenty, amber once half is gone, red in the last quarter, a darker red once it's spent.
///
/// Independent of the dashboard's pace verdict and of Used/Left. A ring that filled with "remaining"
/// and coloured itself from a month-long projection produced a full red ring at 6% used — three
/// signals that disagreed. These bands key off the share used, so the arc, the figure, and the colour
/// always say the same thing.
enum RailTint {
    static let cautionThreshold = 0.5
    static let warningThreshold = 0.75

    enum Band: Equatable {
        case good, caution, warning, exhausted
    }

    static func band(for usedFraction: Double, isExhausted: Bool = false) -> Band {
        if isExhausted || usedFraction >= 1 { return .exhausted }
        switch usedFraction {
        case ..<cautionThreshold: return .good
        case ..<warningThreshold: return .caution
        default: return .warning
        }
    }

    static func color(for usedFraction: Double, isExhausted: Bool = false) -> Color {
        switch band(for: usedFraction, isExhausted: isExhausted) {
        case .good: return Color(nsColor: .systemGreen)
        case .caution: return Color(nsColor: .systemYellow)
        case .warning: return Color(nsColor: .systemRed)
        case .exhausted: return Color(nsColor: .systemRed).opacity(0.85)
        }
    }
}

/// The two regions the pointer test asks about, plus the ring lookup a click is resolved through.
///
/// All rects are in the panel's own top-left coordinate space, matching SwiftUI, because that's the
/// space the pointer watcher reports in.
///
/// **The sliver's target always sits inside the rail's.** Hiding only happens when the pointer is
/// outside the rail, so a sliver poking out beyond it would create points that hide the rail and then
/// immediately land back on the sliver — whose tracking area shows it again. `strip` clamps itself
/// into the rail band for exactly that reason.
/// Sizes for the hover detail card. Shared with the panel frame so the card lands inside the
/// window rather than being sliced off at its edge.
enum RailDetailLayout {
    static let width: CGFloat = 250
    static let padding: CGFloat = 18
    static let cornerRadius: CGFloat = 20
    static let pointerWidth: CGFloat = 20
    static let pointerHeight: CGFloat = 40
    static let horizontalGap: CGFloat = 8
    static let contentSpacing: CGFloat = 14
    static let rowInternalSpacing: CGFloat = 7
    static let progressBarHeight: CGFloat = 6
    static let headerHeight: CGFloat = 19
    static let titleFontSize: CGFloat = 14
    static let rowFontSize: CGFloat = 11.5
    static let headerIconSize: CGFloat = 16
    static let rowTextLineHeight: CGFloat = 14

    /// How far the card's leading edge sits from the rail's inner edge: the card, its pointer, and
    /// the gap between the tip and the rail.
    static var cardInset: CGFloat { width + pointerWidth + horizontalGap }

    /// Where the card's top sits relative to the rail's top, so the pointer aims at the ring
    /// without the card leaving the panel. A Cursor-sized card is taller than the rail; hung off
    /// the first ring and left to centre itself, it would poke out above the window and get clipped.
    static func cardTop(
        ringIndex: Int,
        cardHeight: CGFloat,
        railTop: CGFloat,
        panelHeight: CGFloat
    ) -> CGFloat {
        let rawTop = RailHitArea.ringCenterY(index: ringIndex) - cardHeight / 2
        let highest = -railTop
        let lowest = max(panelHeight - railTop - cardHeight, highest)
        return min(max(rawTop, highest), lowest)
    }
}

enum RailHitArea {
    /// Forgiveness around the edges before the pointer counts as gone.
    static let slack: CGFloat = 8

    /// The rail's rect inside the panel. The panel is wider than the rail (it holds the detail
    /// card), so the rail sits against the screen-facing side rather than at x = 0.
    static func rail(edge: RailEdge, railHeight: CGFloat, railTop: CGFloat) -> CGRect {
        CGRect(
            x: edge.isLeft ? 0 : RailLayout.panelWidth - RailLayout.width,
            y: railTop,
            width: RailLayout.width,
            height: railHeight
        )
    }

    /// The sliver's target, clamped into the rail band so it can never reach outside it. The drawn
    /// sliver is shorter than this — the extra height is the pointer forgiveness.
    static func strip(edge: RailEdge, railHeight: CGFloat, railTop: CGFloat) -> CGRect {
        let height = min(RailLayout.collapsedHeight + slack * 2, railHeight)
        let rail = rail(edge: edge, railHeight: railHeight, railTop: railTop)
        return CGRect(
            x: edge.isLeft ? rail.minX : rail.maxX - RailLayout.collapsedHitWidth,
            y: railTop + (railHeight - height) / 2,
            width: RailLayout.collapsedHitWidth,
            height: height
        )
    }

    /// The drawn height of the collapsed sliver, which shrinks with a short rail so it never
    /// overhangs the band it's centred in.
    static func collapsedHeight(railHeight: CGFloat) -> CGFloat {
        min(RailLayout.collapsedHeight, railHeight)
    }

    /// Vertical centre of the ring at `index`, measured from the rail's own top edge.
    static func ringCenterY(index: Int) -> CGFloat {
        RailLayout.verticalPadding
            + CGFloat(index) * (RailLayout.itemHeight + RailLayout.itemSpacing)
            + RailLayout.ringDiameter / 2
    }

    /// The ring index under a point, or `nil`. Only the circle counts: the reading beneath it and the
    /// empty surface around it keep their meaning as drag surface.
    static func ringIndex(at point: CGPoint, itemCount: Int, railTop: CGFloat, edge: RailEdge) -> Int? {
        let rail = rail(edge: edge, railHeight: RailLayout.height(for: itemCount), railTop: railTop)
        guard rail.contains(point) else { return nil }

        // A little pointer forgiveness beyond the ring, without reaching the reading beneath it.
        let radius = RailLayout.ringDiameter / 2 * 1.1
        for index in 0..<itemCount {
            let dx = point.x - rail.midX
            let dy = point.y - (rail.minY + ringCenterY(index: index))
            if dx * dx + dy * dy <= radius * radius { return index }
        }
        return nil
    }
}
