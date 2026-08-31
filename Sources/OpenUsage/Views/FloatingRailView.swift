import SwiftUI

/// The floating rail's content: the rings, the silhouette they sit in, and the open/close cycle.
///
/// The stores are handed in rather than read from the environment, because this view is hosted by its
/// own AppKit panel (`FloatingRailController`) and not by the popover's view tree.
struct FloatingRailView: View {
    let store: FloatingRailStore
    let dataStore: WidgetDataStore
    let registry: WidgetRegistry

    /// Whether the pointer is on the rail. The rail is drawn out only while it is; the rest of the time
    /// a sliver stands in for it.
    @State private var isHovered = false
    /// The provider whose detail card is open. Follows the pointer from ring to ring; leaving the
    /// rail and the card together closes it.
    @State private var selectedProviderID: String?
    /// The card's real laid-out height — providers report different numbers of quotas, so this
    /// isn't knowable up front, and both the card's placement and the pointer's aim depend on it.
    @State private var cardHeight: CGFloat = 220
    /// A moment's grace before hiding, so clipping a corner of the rail on the way somewhere else
    /// doesn't make it flinch.
    @State private var hideAfterDelay: Task<Void, Never>?

    var body: some View {
        // The rail is pinned to the top of a spacer that fills the panel, as an overlay rather than a
        // stack child: overlays keep their ideal size instead of being squeezed by the space
        // available, so the rail stays welded to the screen edge whatever else happens.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                // The only thing that closes the rail: the pointer moving off the content. Tracking a
                // position rather than enter/exit events means crossing between two rings never
                // interrupts anything.
                RailPointerWatcher(onChange: pointerMoved)
            )
            .overlay(alignment: store.edge.isLeft ? .topLeading : .topTrailing) {
                // The rail is lowered to where the user dragged it. The card is a sibling overlay,
                // not a child of this frame: Cursor's card is taller than the rail, and a child
                // overlay is clipped to the rail — which is what cut the header off.
                rail
                    .padding(.top, store.railTop)
            }
            .overlay(alignment: store.edge.isLeft ? .topLeading : .topTrailing) {
                if isExpanded, let selectedProviderID, let index = selectedIndex {
                    detailCard(for: selectedProviderID, index: index)
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: selectedProviderID)
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: isExpanded)
            .onChange(of: store.isDragging) { _, dragging in
                if dragging { deselect() }
            }
            // The window owns the drag and the click, so this is where it hears how much of itself can
            // be taken hold of — only this side knows whether the rail is drawn out.
            .onChange(of: isExpanded, initial: true) { _, expanded in
                store.isExpanded = expanded
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.t("Floating Usage Rail"))
            .environment(\.colorScheme, .dark)
    }

    private var rail: some View {
        // Laid out at full size whatever it's drawing, so the coordinate space the hit areas are
        // measured in never moves as it opens and closes.
        ZStack(alignment: store.edge.isLeft ? .leading : .trailing) {
            surface
            rings
                .opacity(isExpanded ? 1 : 0)
                // Its own timing, overriding the spring the shape rides on: the contents appear once
                // the surface has opened enough to hold them, and are gone before it closes. Without
                // the delay they fade up over a shape that's still a sliver, which is the giveaway
                // that these were ever two separate things.
                .animation(
                    .easeOut(duration: isExpanded ? 0.18 : 0.10).delay(isExpanded ? 0.12 : 0),
                    value: isExpanded
                )
        }
        .frame(width: RailLayout.width, height: railHeight)
        .fixedSize()
    }

    private var surface: some View {
        let shape = RailSurfaceShape(
            edge: store.edge,
            isDocked: store.isDocked,
            openness: isExpanded ? 1 : 0
        )
        return RailSurface(
            shape: shape,
            tint: isExpanded ? nil : alertTint
        )
        .frame(
            width: isExpanded ? RailLayout.width : RailLayout.collapsedWidth,
            height: isExpanded ? railHeight : RailHitArea.collapsedHeight(railHeight: railHeight)
        )
        .overlay(alignment: store.edge.isLeft ? .leading : .trailing) {
            // Only while collapsed, and only over the sliver: a tracking area on the full band would
            // open the rail from sixty points of empty air.
            if !isExpanded {
                Color.clear
                    .frame(
                        width: RailLayout.collapsedHitWidth,
                        height: RailHitArea.collapsedHeight(railHeight: railHeight)
                    )
                    .contentShape(.rect)
                    .background(RailPointerEntryReporter(onEnter: show))
                    .accessibilityElement()
                    .accessibilityLabel(L10n.t("Show Usage Rail"))
            }
        }
    }

    private var rings: some View {
        VStack(spacing: RailLayout.itemSpacing) {
            ForEach(items) { item in
                FloatingRailRingView(
                    item: item,
                    onRefresh: { refresh(item.providerID) },
                    isSelected: item.providerID == selectedProviderID,
                    onEnter: { select(item.providerID) }
                )
            }
        }
        .padding(.vertical, RailLayout.verticalPadding)
        .padding(.horizontal, RailLayout.horizontalPadding)
        .frame(width: RailLayout.width, height: railHeight)
    }

    // MARK: - State

    /// Whether the rail is drawn out in full.
    ///
    /// Hiding is only for a docked rail. Against the side of the screen it's in the way of whatever is
    /// behind it and getting it back is a flick of the pointer at an edge that can't be missed; out on
    /// the desktop it's where the user deliberately put it, so pulling it off the edge leaves it open.
    ///
    /// Derived rather than stored, so both this and switching auto-hide off in Settings take effect at
    /// once rather than at the pointer's next visit.
    private var isExpanded: Bool {
        !store.autoCollapse || !store.isDocked || isHovered
    }

    private var railHeight: CGFloat { store.railHeight }

    /// What the rail draws right now, in the user's provider order.
    private var items: [RailItem] {
        store.providerIDs.compactMap(item(for:))
    }

    /// The sliver's colour when a limit is close enough that hiding the rail would be hiding something
    /// worth seeing. Same bands the rings use: amber at half gone, red in the last quarter.
    private var alertTint: Color? {
        let fractions = items.compactMap(\.usedFraction)
        if fractions.contains(where: { $0 >= RailTint.warningThreshold }) {
            return RailTint.color(for: fractions.max() ?? 1, isExhausted: fractions.contains { $0 >= 1 })
        }
        if fractions.contains(where: { $0 >= RailTint.cautionThreshold }) {
            return RailTint.color(for: fractions.max() ?? RailTint.cautionThreshold)
        }
        return nil
    }

    private func item(for providerID: String) -> RailItem? {
        guard let provider = registry.provider(id: providerID) else { return nil }
        let descriptor = RailItem.descriptor(for: providerID, dataStore: dataStore, registry: registry)
        return RailItem(
            providerID: providerID,
            displayName: provider.displayName,
            data: descriptor.map { dataStore.data(for: $0) },
            isRefreshing: dataStore.refreshingProviderIDs.contains(providerID)
        )
    }

    private func refresh(_ providerID: String) {
        Task { await dataStore.refresh(providerID: providerID, force: true) }
    }

    private var selectedIndex: Int? {
        guard let selectedProviderID else { return nil }
        return items.firstIndex { $0.providerID == selectedProviderID }
    }

    private func select(_ providerID: String) {
        guard !store.isDragging, selectedProviderID != providerID else { return }
        selectedProviderID = providerID
    }

    private func deselect() {
        selectedProviderID = nil
    }

    private func detailCard(for providerID: String, index: Int) -> some View {
        let name = items.first { $0.providerID == providerID }?.displayName ?? providerID
        return FloatingRailDetailCard(
            displayName: name,
            providerID: providerID,
            rows: FloatingRailDetailCard.rows(for: providerID, dataStore: dataStore, registry: registry),
            edge: store.edge,
            pointerCenterY: pointerCenterY(for: index)
        )
        .fixedSize()
        .background(
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.height, initial: true) { _, height in
                    cardHeight = height
                }
            }
        )
        .padding(.top, store.railTop + cardTopPadding(for: index))
        .padding(
            store.edge.isLeft ? .leading : .trailing,
            RailLayout.width + RailDetailLayout.horizontalGap
        )
        .transition(.opacity)
    }

    private func cardTopPadding(for index: Int) -> CGFloat {
        RailDetailLayout.cardTop(
            ringIndex: index,
            cardHeight: cardHeight,
            railTop: store.railTop,
            panelHeight: RailLayout.panelHeight
        )
    }

    private func pointerCenterY(for index: Int) -> CGFloat {
        let raw = RailHitArea.ringCenterY(index: index) - cardTopPadding(for: index)
        let inset = RailDetailLayout.cornerRadius + RailDetailLayout.pointerHeight / 2
        let highest = min(inset, cardHeight / 2)
        let lowest = max(cardHeight - inset, highest)
        return min(max(raw, highest), lowest)
    }

    // MARK: - Open / close

    /// Draws the rail out. Only ever called from a tracking area's *enter*, which is what keeps this
    /// from looping: a view appearing under a stationary pointer can fire a spurious exit, but never a
    /// spurious entry into something that was already under it.
    private func show() {
        hideAfterDelay?.cancel()
        hideAfterDelay = nil
        guard !isHovered else { return }
        isHovered = true
    }

    private func pointerMoved(_ point: CGPoint?) {
        if let point, isOverContent(point) {
            hideAfterDelay?.cancel()
            hideAfterDelay = nil
            // The pointer being on the rail is what "hovered" means, however it got there. The
            // sliver's tracking area can't be the only way in: while the rail is floating there *is*
            // no sliver, so dragging a floating rail to a screen edge would dock it with `isHovered`
            // still false and it would snap shut in the hand holding it.
            if !isHovered { isHovered = true }
            // Sampling sees the ring even when a tracking-area enter never arrived — warping the
            // pointer, or a view sliding under it, both miss `mouseEntered`.
            if let index = RailHitArea.ringIndex(
                at: point,
                itemCount: items.count,
                railTop: store.railTop,
                edge: store.edge
            ), index < items.count {
                select(items[index].providerID)
            }
            return
        }
        deselect()
        scheduleHide()
    }

    private func scheduleHide() {
        guard isHovered, hideAfterDelay == nil else { return }
        hideAfterDelay = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            hideAfterDelay = nil
            // Never mid-drag: the pointer is far from the rail by design while it's being carried
            // across the screen.
            guard !store.isDragging else { return }
            isHovered = false
        }
    }

    /// Whether a point in the panel is on something the rail actually draws. Part of the panel is
    /// empty, transparent space — it stays at its full height at all times so toggling a provider
    /// never resizes it — so asking whether the pointer is inside the window would hold the rail open
    /// across a blank area well away from it.
    private func isOverContent(_ point: CGPoint) -> Bool {
        guard isExpanded else {
            return RailHitArea
                .strip(edge: store.edge, railHeight: railHeight, railTop: store.railTop)
                .contains(point)
        }
        let rail = RailHitArea.rail(edge: store.edge, railHeight: railHeight, railTop: store.railTop)
        if rail.insetBy(dx: -RailHitArea.slack, dy: -RailHitArea.slack).contains(point) {
            return true
        }
        guard let index = selectedIndex else { return false }
        // Full panel width, so the gap the pointer crosses between the rail and the card is covered.
        let cardBand = CGRect(
            x: 0,
            y: store.railTop + cardTopPadding(for: index) - RailHitArea.slack,
            width: RailLayout.panelWidth,
            height: cardHeight + RailHitArea.slack * 2
        )
        return cardBand.contains(point)
    }
}
