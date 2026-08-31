import SwiftUI

/// One percent quota in the hover card, already resolved so the card never has to know about stores.
struct RailDetailRow: Identifiable, Equatable {
    let id: String
    let title: String
    let usedFraction: Double
    let percentText: String
    let resetText: String
    let isExhausted: Bool
}

/// The hover card that hangs off a ring: every percent quota that provider reports, so a glance at
/// the ring can be followed by the rest of the numbers without opening the popover.
struct FloatingRailDetailCard: View {
    let displayName: String
    let providerID: String
    let rows: [RailDetailRow]
    let edge: RailEdge
    /// Where the pointer's tip sits, measured down from the card's own top, so it keeps aiming at
    /// the ring even when the card has been clamped away from centre.
    let pointerCenterY: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: RailDetailLayout.contentSpacing) {
            header
            if rows.isEmpty {
                Text(L10n.t("No data"))
                    .font(.system(size: RailDetailLayout.rowFontSize, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.55))
            } else {
                ForEach(rows) { row in
                    RailDetailMetricRow(row: row)
                }
            }
        }
        .padding(RailDetailLayout.padding)
        .frame(width: RailDetailLayout.width, alignment: .leading)
        .padding(edge.isLeft ? .leading : .trailing, RailDetailLayout.pointerWidth)
        .background {
            RailSurface(
                shape: RailBubbleShape(
                    edge: edge,
                    pointerCenterY: pointerCenterY,
                    cornerRadius: RailDetailLayout.cornerRadius,
                    pointerWidth: RailDetailLayout.pointerWidth,
                    pointerHeight: RailDetailLayout.pointerHeight
                )
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.format("%@ Usage", displayName))
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let artwork = ProviderMarks.mark(for: providerID) {
                ProviderIconShape(mark: artwork, inset: 0)
                    .fill(Color.primary)
                    .frame(width: RailDetailLayout.headerIconSize, height: RailDetailLayout.headerIconSize)
            }
            Text(L10n.format("%@ Usage", displayName))
                .font(.system(size: RailDetailLayout.titleFontSize, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .frame(height: RailDetailLayout.headerHeight)
    }

    /// Every percent quota the provider reports, in the registry's own order.
    @MainActor
    static func rows(
        for providerID: String,
        dataStore: WidgetDataStore,
        registry: WidgetRegistry
    ) -> [RailDetailRow] {
        registry.descriptors(for: providerID).compactMap { descriptor in
            guard descriptor.sample.isBounded, descriptor.sample.kind == .percent else { return nil }
            let data = dataStore.data(for: descriptor)
            let fraction: Double
            let percentText: String
            if data.hasData, let limit = data.limit, limit > 0 {
                fraction = min(max(data.used / limit, 0), 1)
                percentText = "\(Int((data.used / limit * 100).rounded()))%"
            } else {
                fraction = 0
                percentText = WidgetData.noDataHeadline
            }
            return RailDetailRow(
                id: descriptor.id,
                title: L10n.t(data.title),
                usedFraction: fraction,
                percentText: percentText,
                resetText: resetText(for: data),
                isExhausted: fraction >= 1 && data.hasData
            )
        }
    }

    @MainActor
    private static func resetText(for data: WidgetData) -> String {
        guard let resetsAt = data.resetsAt else { return "" }
        switch data.resetDisplayMode {
        case .relative: return Formatters.resetRelativeLabel(until: resetsAt) ?? ""
        case .absolute: return Formatters.resetAbsoluteLabel(at: resetsAt) ?? ""
        }
    }
}

private struct RailDetailMetricRow: View {
    let row: RailDetailRow

    var body: some View {
        VStack(alignment: .leading, spacing: RailDetailLayout.rowInternalSpacing) {
            Text(row.title)
                .font(.system(size: RailDetailLayout.rowFontSize, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.17))
                    Capsule()
                        .fill(RailTint.color(for: row.usedFraction, isExhausted: row.isExhausted))
                        .frame(width: proxy.size.width * row.usedFraction)
                }
            }
            .frame(height: RailDetailLayout.progressBarHeight)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.format("%@ Used", row.percentText))
                    .font(.system(size: RailDetailLayout.rowFontSize, weight: .medium, design: .rounded))
                    .foregroundStyle(row.isExhausted ? RailTint.color(for: 1, isExhausted: true) : .primary.opacity(0.9))
                Spacer(minLength: 0)
                Text(row.resetText)
                    .font(.system(size: RailDetailLayout.rowFontSize, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.45))
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.title)
        .accessibilityValue("\(row.percentText). \(row.resetText)")
    }
}

/// The card's outline: rounded body and pointer as one path, so the tail cannot fall out of step
/// with the body when the pointed-at ring (and therefore the pointer's height) changes.
struct RailBubbleShape: Shape {
    var edge: RailEdge
    var pointerCenterY: CGFloat
    var cornerRadius: CGFloat
    var pointerWidth: CGFloat
    var pointerHeight: CGFloat

    var animatableData: CGFloat {
        get { pointerCenterY }
        set { pointerCenterY = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let body = CGRect(
            x: edge.isLeft ? pointerWidth : 0,
            y: 0,
            width: max(rect.width - pointerWidth, 0),
            height: rect.height
        )
        var path = Path(
            roundedRect: body,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )
        path.addPath(pointerPath(body: body, in: rect))
        return path
    }

    private func pointerPath(body: CGRect, in rect: CGRect) -> Path {
        let half = pointerHeight / 2
        let centre = min(
            max(pointerCenterY, cornerRadius + half),
            max(rect.height - cornerRadius - half, cornerRadius + half)
        )
        let baseX = edge.isLeft ? body.minX : body.maxX
        let tipX = edge.isLeft ? rect.minX : rect.maxX
        let reach = tipX - baseX
        let sweep = edge.isLeft ? -half : half

        var path = Path()
        path.move(to: CGPoint(x: baseX, y: centre - sweep))
        path.addCurve(
            to: CGPoint(x: tipX, y: centre),
            control1: CGPoint(x: baseX + reach * 0.24, y: centre - sweep * 0.44),
            control2: CGPoint(x: baseX + reach * 0.55, y: centre - sweep * 0.24)
        )
        path.addCurve(
            to: CGPoint(x: baseX, y: centre + sweep),
            control1: CGPoint(x: baseX + reach * 0.55, y: centre + sweep * 0.24),
            control2: CGPoint(x: baseX + reach * 0.24, y: centre + sweep * 0.44)
        )
        path.addLine(to: CGPoint(x: baseX - reach * 0.08, y: centre + sweep))
        path.addLine(to: CGPoint(x: baseX - reach * 0.08, y: centre - sweep))
        path.closeSubpath()
        return path
    }
}
