import SwiftUI

/// One provider's place in the rail: the metric its ring draws, and whether a fresh reading is on the
/// way. Resolved by `FloatingRailView`, so the ring itself never has to know about stores.
struct RailItem: Identifiable, Equatable {
    let providerID: String
    let displayName: String
    /// The bounded metric the ring shows, or `nil` when the provider has no bounded metric to draw
    /// — the ring then shows an empty track.
    let data: WidgetData?
    var isRefreshing: Bool = false

    var id: String { providerID }

    /// How much of the limit is gone, 0…1, independent of the dashboard's Used/Left toggle. `nil`
    /// when there's no reading — an empty track then says "nothing known" rather than "nothing used".
    var usedFraction: Double? {
        guard let data, data.hasData, let limit = data.limit, limit > 0 else { return nil }
        return data.used / limit
    }

    var isExhausted: Bool {
        guard let usedFraction else { return false }
        return usedFraction >= 1
    }

    /// The figure under the ring: how much has been used, as a whole percent. An em dash when
    /// nothing is known, never "0%", which would be a different claim.
    var reading: String {
        guard let usedFraction else { return WidgetData.noDataHeadline }
        return "\(Int((usedFraction * 100).rounded()))%"
    }

    /// The metric a provider's ring draws: whichever of its **percent** quotas is closest to being
    /// used up, so the ring reflects the limit that will actually bite first. Spend tiles and request
    /// counts are ignored — a $75 Extra Usage meter would otherwise steal the ring from a still-healthy
    /// subscription quota. Falls back to the provider's first percent metric when none have a reading.
    @MainActor
    static func descriptor(
        for providerID: String,
        dataStore: WidgetDataStore,
        registry: WidgetRegistry
    ) -> WidgetDescriptor? {
        let bounded = registry.descriptors(for: providerID).filter {
            $0.sample.isBounded && $0.sample.kind == .percent
        }
        return bounded.max { lhs, rhs in
            usedShare(dataStore.data(for: lhs)) < usedShare(dataStore.data(for: rhs))
        }
    }

    /// Share used, or `-1` when there's no reading, so a metric with data always outranks an empty one.
    private static func usedShare(_ data: WidgetData) -> Double {
        guard data.hasData, let limit = data.limit, limit > 0 else { return -1 }
        return data.used / limit
    }
}

/// A provider's usage ring: the share of its limit that's gone, with the provider's mark at the
/// centre.
///
/// Colour means one thing here — how close this limit is to running out — which is why the mark is
/// monochrome and the arc carries the green / amber / red bands. The figure underneath is the same
/// share, so the three can never disagree.
struct FloatingRailRingView: View {
    let item: RailItem
    /// The ring's accessibility/default action. Physical clicks are resolved by `FloatingRailPanel`,
    /// which owns mouse input ahead of SwiftUI, so this exists for VoiceOver and keyboard users.
    var onRefresh: () -> Void = {}
    var isSelected: Bool = false
    var onEnter: () -> Void = {}

    @State private var refreshSpinning = false

    /// Gap between the ring and the mark it encircles.
    private static let centreGap: CGFloat = 4
    /// The mark's share of the cleared centre. Sizing it from the clearing rather than from the full
    /// diameter keeps the margin steady if the stroke ever changes.
    private static let markScale: CGFloat = 0.82

    /// How much of the circle the refresh mark covers, and how long it takes to go round.
    private static let refreshSweep: CGFloat = 0.16
    private static let refreshPeriod: TimeInterval = 0.85

    private var diameter: CGFloat { RailLayout.ringDiameter }
    private var lineWidth: CGFloat { RailLayout.ringLineWidth }

    private var centreDiameter: CGFloat {
        max(diameter - (lineWidth + Self.centreGap) * 2, 0)
    }

    private var tint: Color {
        RailTint.color(for: item.usedFraction ?? 0, isExhausted: item.isExhausted)
    }

    var body: some View {
        VStack(spacing: RailLayout.ringToTextSpacing) {
            ring
            reading
        }
        .contentShape(.rect)
        .scaleEffect(isSelected ? 1.06 : 1)
        .background(RailPointerEntryReporter(onEnter: onEnter))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.format("%@ usage", item.displayName))
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(L10n.t("Refresh Usage")), onRefresh)
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.18), lineWidth: lineWidth)

            usageArc
                .rotationEffect(.degrees(-90))
                .opacity(item.isRefreshing ? 0.3 : 1)

            if item.isRefreshing { refreshMark }

            mark
                .frame(width: centreDiameter * Self.markScale, height: centreDiameter * Self.markScale)
                .opacity(item.usedFraction == nil ? 0.35 : 1)
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeOut(duration: 0.2), value: item.isRefreshing)
    }

    private var mark: some View {
        // `.primary` rather than `Theme.iconGray`: the rail is forced dark, and the dashboard's
        // secondary grey is too dim against black to read as a provider mark.
        Group {
            if let artwork = ProviderMarks.mark(for: item.providerID) {
                ProviderIconShape(mark: artwork, inset: 0)
                    .fill(Color.primary)
            } else {
                Image(systemName: ProviderMarks.symbolFallback(for: item.providerID))
                    .foregroundStyle(.primary)
            }
        }
    }

    private var usageArc: some View {
        Circle()
            .trim(from: 0, to: min(max(item.usedFraction ?? 0, 0), 1))
            .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .animation(Motion.spring, value: item.usedFraction)
    }

    /// The mark that says a fresh reading is on the way: a short segment of the ring travelling the
    /// whole circle. It runs over the track and the usage arc alike, which is the point — spinning the
    /// usage arc instead would make the feedback depend on the number it's showing (at 0% there's no
    /// arc at all, so a click would produce no visible response).
    private var refreshMark: some View {
        Circle()
            .trim(from: 0, to: Self.refreshSweep)
            .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90 + (refreshSpinning ? 360 : 0)))
            .animation(
                .linear(duration: Self.refreshPeriod).repeatForever(autoreverses: false),
                value: refreshSpinning
            )
            .onAppear { refreshSpinning = true }
            .onDisappear { refreshSpinning = false }
            .transition(.opacity)
    }

    private var reading: some View {
        Text(item.reading)
            .font(.system(size: RailLayout.readingFontSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(
                item.isExhausted
                    ? AnyShapeStyle(RailTint.color(for: 1, isExhausted: true))
                    : AnyShapeStyle(item.usedFraction == nil ? .tertiary : .primary)
            )
            .opacity(item.isRefreshing ? 0.4 : 1)
            .contentTransition(.numericText())
            .animation(Motion.spring, value: item.reading)
            .animation(.easeOut(duration: 0.2), value: item.isRefreshing)
    }

    private var accessibilityValue: String {
        guard let data, data.hasData else { return L10n.t(WidgetData.noDataSubtitle) }
        let reading = "\(item.reading) \(L10n.t("used")), \(data.title)"
        return item.isRefreshing ? "\(reading). \(L10n.t("Refreshing…"))" : reading
    }

    private var data: WidgetData? { item.data }
}
