import SwiftUI

/// The rail's silhouette, in whatever state it's currently in.
///
/// Docked, it flares into the screen edge the way a browser tab grows out of the bar — flush on the
/// outer side for its whole height, so no wallpaper shows between it and the edge, with a concave
/// sweep at each end. Floating, there's nothing to fuse with, so it closes itself off into a capsule.
///
/// The sliver isn't a different shape: it's this one with the flare and corners wound all the way
/// down, which is what lets the two be animated as a single object changing size rather than one
/// view being swapped for another.
struct RailSurfaceShape: Shape {
    var edge: RailEdge = .right
    var isDocked: Bool = true
    /// How far open the rail is: 0 is the collapsed sliver, 1 the full rail.
    var openness: CGFloat = 1

    var animatableData: CGFloat {
        get { openness }
        set { openness = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard isDocked else { return floating(in: rect) }

        let drawn = facingRight(in: rect)
        guard edge.isLeft else { return drawn }
        // Drawn facing right, then mirrored for the left edge — the outline carries no text or
        // asymmetric detail, so flipping the finished path is exact.
        return drawn.applying(
            CGAffineTransform(translationX: rect.width, y: 0).scaledBy(x: -1, y: 1)
        )
    }

    /// A true capsule: the ends are half circles, not rounded-off corners. A squircle has nothing to
    /// ease into at this width (the two corners of an end meet with no straight edge between them)
    /// and reads as a flattened lozenge.
    private func floating(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        return Path(
            roundedRect: rect,
            cornerSize: CGSize(width: radius, height: radius),
            style: .circular
        )
    }

    private var flareHeight: CGFloat { RailLayout.flareHeight * openness }
    private var flareWidth: CGFloat { RailLayout.flareWidth * openness }
    private var cornerRadius: CGFloat {
        RailLayout.collapsedWidth
            + (RailLayout.cornerRadius - RailLayout.collapsedWidth) * openness
    }

    private func facingRight(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let f = min(flareHeight, h / 2)
        let r = max(min(cornerRadius, min(w, (h - f * 2) / 2)), 0)
        let fw = max(min(flareWidth, w - r), 0)
        let k: CGFloat = 0.55

        var path = Path()
        path.move(to: CGPoint(x: r, y: f))
        path.addLine(to: CGPoint(x: w - fw, y: f))
        path.addCurve(
            to: CGPoint(x: w, y: 0),
            control1: CGPoint(x: w - fw * (1 - k), y: f),
            control2: CGPoint(x: w, y: f * k)
        )
        path.addLine(to: CGPoint(x: w, y: h))
        path.addCurve(
            to: CGPoint(x: w - fw, y: h - f),
            control1: CGPoint(x: w, y: h - f * k),
            control2: CGPoint(x: w - fw * (1 - k), y: h - f)
        )
        path.addLine(to: CGPoint(x: r, y: h - f))
        appendCorner(
            to: &path,
            center: CGPoint(x: r, y: h - f - r),
            radius: r,
            from: CGVector(dx: 0, dy: 1),
            to: CGVector(dx: -1, dy: 0)
        )
        path.addLine(to: CGPoint(x: 0, y: f + r))
        appendCorner(
            to: &path,
            center: CGPoint(x: r, y: f + r),
            radius: r,
            from: CGVector(dx: -1, dy: 0),
            to: CGVector(dx: 0, dy: -1)
        )
        path.closeSubpath()
        return path
    }

    /// A quarter of a superellipse rather than a circular arc, so the inner corners ease into the
    /// straight edges the way macOS's own continuous rounded rectangles do.
    private func appendCorner(
        to path: inout Path,
        center: CGPoint,
        radius: CGFloat,
        from start: CGVector,
        to end: CGVector
    ) {
        guard radius > 0 else { return }
        for step in 1...Self.cornerSampleCount {
            let t = CGFloat(step) / CGFloat(Self.cornerSampleCount) * (.pi / 2)
            let along = pow(cos(t), 2 / Self.squircleExponent)
            let across = pow(sin(t), 2 / Self.squircleExponent)
            path.addLine(to: CGPoint(
                x: center.x + radius * (start.dx * along + end.dx * across),
                y: center.y + radius * (start.dy * along + end.dy * across)
            ))
        }
    }

    private static let squircleExponent: CGFloat = 4
    private static let cornerSampleCount = 48
}

/// What the rail is filled with: a flat black that stays legible over anything the user is working
/// on. A white page surface over a desktop reads as a widget parked on the wallpaper; black is the
/// one colour that doesn't take on whatever is behind it.
///
/// A hairline border does the separating a shadow would otherwise have to, which keeps a docked rail
/// from casting one along the screen edge.
struct RailSurface<S: Shape>: View {
    let shape: S
    /// Tints the surface when a limit is close enough that hiding the rail would be hiding something
    /// worth seeing. `nil` leaves it black.
    var tint: Color?

    var body: some View {
        shape
            .fill(tint ?? Color.black)
            .overlay { shape.stroke(.white.opacity(0.12), lineWidth: 0.5) }
            .contentShape(shape)
    }
}
