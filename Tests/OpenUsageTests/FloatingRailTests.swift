import SwiftUI
import XCTest
@testable import OpenUsage

@MainActor
final class FloatingRailTests: XCTestCase {
    // MARK: - Preferences

    func testDefaultsToHiddenAutoCollapsingRightEdge() throws {
        let (store, _) = makeStore("defaults")
        XCTAssertFalse(store.isEnabled)
        XCTAssertTrue(store.autoCollapse)
        XCTAssertEqual(store.dock, .edge(.right))
        XCTAssertEqual(store.position, .right)
        XCTAssertEqual(store.edge, .right)
    }

    func testPersistsPreferencesAndPlacement() throws {
        let suite = "OpenUsageTests.FloatingRail.persist.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = FloatingRailStore(defaults: defaults)
        store.isEnabled = true
        store.autoCollapse = false
        store.record(dock: .floating, horizontalRatio: 0.25, verticalRatio: 0.75)

        let reloaded = FloatingRailStore(defaults: defaults)
        XCTAssertTrue(reloaded.isEnabled)
        XCTAssertFalse(reloaded.autoCollapse)
        XCTAssertEqual(reloaded.dock, .floating)
        XCTAssertEqual(reloaded.horizontalRatio, 0.25, accuracy: 0.0001)
        XCTAssertEqual(reloaded.verticalRatio, 0.75, accuracy: 0.0001)
        // Floating in the left half opens away from the left.
        XCTAssertEqual(reloaded.edge, .left)
    }

    func testResetRestoresDefaults() throws {
        let (store, _) = makeStore("reset")
        store.isEnabled = true
        store.autoCollapse = false
        store.record(dock: .edge(.left), horizontalRatio: 0, verticalRatio: 0.1)

        store.resetToDefaults()

        XCTAssertFalse(store.isEnabled)
        XCTAssertTrue(store.autoCollapse)
        XCTAssertEqual(store.dock, .edge(.right))
        XCTAssertEqual(store.verticalRatio, 0.5, accuracy: 0.0001)
    }

    func testRatiosAreClampedToTheUnitRange() throws {
        let (store, _) = makeStore("clamp")
        store.record(dock: .floating, horizontalRatio: -3, verticalRatio: 42)
        XCTAssertEqual(store.horizontalRatio, 0, accuracy: 0.0001)
        XCTAssertEqual(store.verticalRatio, 1, accuracy: 0.0001)
    }

    func testProviderIDsFollowTheInjectedEnabledSet() throws {
        var enabled = ["cursor", "opencode"]
        let (store, _) = makeStore("providers", orderedEnabledProviderIDs: { enabled })
        XCTAssertEqual(store.providerIDs, ["cursor", "opencode"])
        XCTAssertEqual(store.railHeight, RailLayout.height(for: 2))

        enabled = []
        XCTAssertEqual(store.itemCount, 0)
    }

    // MARK: - Placement geometry

    func testDockedLayoutHugsTheChosenEdgeAndCentresOnTheRail() throws {
        let (store, _) = makeStore("docked", orderedEnabledProviderIDs: { ["opencode", "cursor"] })
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)

        let right = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: store.railHeight)
        XCTAssertEqual(right.frame.maxX, visible.maxX, accuracy: 0.5)
        XCTAssertEqual(right.frame.width, RailLayout.panelWidth, accuracy: 0.5)

        store.update(dock: .edge(.left))
        let left = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: store.railHeight)
        XCTAssertEqual(left.frame.minX, visible.minX, accuracy: 0.5)
        XCTAssertEqual(left.frame.width, RailLayout.panelWidth, accuracy: 0.5)
    }

    func testFloatingLayoutNeverRestsAgainstAnEdge() throws {
        let (store, _) = makeStore("floating", orderedEnabledProviderIDs: { ["opencode", "cursor"] })
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        // A stored ratio of 1 is the docked-right position; free placement must still stand clear.
        store.record(dock: .floating, horizontalRatio: 1, verticalRatio: 0.5)

        let layout = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: store.railHeight)
        let railMinX = layout.frame.minX + (store.edge.isLeft ? 0 : RailDetailLayout.cardInset)
        XCTAssertLessThanOrEqual(railMinX + RailLayout.width, visible.maxX - FloatingRailStore.dockDistance + 0.5)
        XCTAssertGreaterThanOrEqual(railMinX, visible.minX + FloatingRailStore.dockDistance - 0.5)
    }

    func testWindowStaysOnScreenAndRailTopAbsorbsThePush() throws {
        let (store, _) = makeStore("clamped", orderedEnabledProviderIDs: { ["opencode"] })
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let railHeight = store.railHeight

        let room = FloatingRailStore.verticalRoom(in: visible)
        for ratio in [0.0, 0.5, 1.0] {
            store.record(dock: .edge(.right), horizontalRatio: 1, verticalRatio: ratio)
            let layout = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: railHeight)
            XCTAssertGreaterThanOrEqual(layout.frame.minY, room.minY - 0.5, "ratio \(ratio)")
            XCTAssertLessThanOrEqual(layout.frame.maxY, room.maxY + 0.5, "ratio \(ratio)")
            // The rail must land where the ratio asked, even when the window couldn't go further.
            let railTopOnScreen = layout.frame.maxY - layout.railTop
            let expected = room.minY + CGFloat(1 - ratio) * (room.height - railHeight) + railHeight
            XCTAssertEqual(railTopOnScreen, expected, accuracy: 0.5, "ratio \(ratio)")
        }
    }

    func testRailParkedAtTheTopStaysClearOfTheMenuBar() {
        let (store, _) = makeStore("inset", orderedEnabledProviderIDs: { ["opencode", "cursor"] })
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        store.record(dock: .edge(.right), horizontalRatio: 1, verticalRatio: 0)
        let layout = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: store.railHeight)
        XCTAssertLessThanOrEqual(layout.frame.maxY, visible.maxY - RailLayout.screenInset + 0.5)
        let railTopOnScreen = layout.frame.maxY - layout.railTop
        XCTAssertLessThanOrEqual(railTopOnScreen, visible.maxY - RailLayout.screenInset + 0.5)
    }

    func testRatiosRoundTripThroughLayout() throws {
        let (store, _) = makeStore("roundtrip", orderedEnabledProviderIDs: { ["opencode", "cursor"] })
        let visible = CGRect(x: 100, y: 50, width: 1440, height: 900)
        let railHeight = store.railHeight
        let origin = CGPoint(x: 700, y: 400)

        let ratios = FloatingRailStore.ratios(forRailAt: origin, in: visible, railHeight: railHeight)
        store.record(dock: .floating, horizontalRatio: ratios.h, verticalRatio: ratios.v)
        let layout = store.layout(in: visible, panelHeight: RailLayout.panelHeight, railHeight: railHeight)

        let railMinX = layout.frame.minX + (store.edge.isLeft ? 0 : RailDetailLayout.cardInset)
        XCTAssertEqual(railMinX, origin.x, accuracy: 0.5)
        XCTAssertEqual(layout.frame.maxY - layout.railTop - railHeight, origin.y, accuracy: 0.5)
    }

    func testDockDecisionSnapsOnlyNearAnEdge() throws {
        let visible = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        XCTAssertEqual(FloatingRailStore.dock(forRailAt: 0, in: visible), .edge(.left))
        XCTAssertEqual(
            FloatingRailStore.dock(forRailAt: visible.maxX - RailLayout.width, in: visible),
            .edge(.right)
        )
        XCTAssertEqual(FloatingRailStore.dock(forRailAt: 700, in: visible), .floating)
    }

    func testPaddingLeavesRoomForTheFlare() {
        XCTAssertGreaterThanOrEqual(RailLayout.verticalPadding, RailLayout.flareHeight)
        XCTAssertGreaterThan(RailLayout.flareWidth, 0)
    }

    // MARK: - Glance language

    /// The rail always reads as "how much of the limit is gone": the figure is the used percent,
    /// never the remaining one, and never follows the dashboard's Used/Left toggle.
    func testRingReadingIsTheShareUsed() {
        var remaining = WidgetData(
            title: "Usage",
            icon: .providerMark("cursor"),
            kind: .percent,
            used: 6,
            limit: 100
        )
        remaining.displayMode = .remaining
        let item = RailItem(providerID: "cursor", displayName: "Cursor", data: remaining)
        XCTAssertEqual(item.usedFraction ?? -1, 0.06, accuracy: 0.0001)
        XCTAssertEqual(item.reading, "6%")
        XCTAssertEqual(RailTint.band(for: item.usedFraction ?? 1), .good)
    }

    func testTintBandsFollowHowMuchIsGone() {
        XCTAssertEqual(RailTint.band(for: 0.0), .good)
        XCTAssertEqual(RailTint.band(for: 0.49), .good)
        XCTAssertEqual(RailTint.band(for: 0.5), .caution)
        XCTAssertEqual(RailTint.band(for: 0.74), .caution)
        XCTAssertEqual(RailTint.band(for: 0.75), .warning)
        XCTAssertEqual(RailTint.band(for: 0.99), .warning)
        XCTAssertEqual(RailTint.band(for: 1), .exhausted)
        XCTAssertEqual(RailTint.band(for: 0.2, isExhausted: true), .exhausted)
    }

    func testRingPicksTheLimitClosestToRunningOut() async throws {
        let (dataStore, registry) = try await makeTwoMetricFixture(
            loose: ("cursor.usage", 6),
            tight: ("cursor.api", 63)
        )
        let descriptor = try XCTUnwrap(RailItem.descriptor(
            for: "cursor",
            dataStore: dataStore,
            registry: registry
        ))
        XCTAssertEqual(descriptor.id, "cursor.api")
        XCTAssertEqual(dataStore.data(for: descriptor).used, 63, accuracy: 0.01)

        let rows = FloatingRailDetailCard.rows(for: "cursor", dataStore: dataStore, registry: registry)
        XCTAssertEqual(rows.map(\.id), ["cursor.usage", "cursor.api"])
        XCTAssertFalse(rows.contains { $0.id == "cursor.onDemand" }, "spend tiles stay off the card")
        XCTAssertEqual(rows.first { $0.id == "cursor.api" }?.percentText, "63%")
    }

    // MARK: - Hit areas

    /// The show/hide cycle is only safe while the sliver's target sits inside the rail's: hiding
    /// happens when the pointer is outside the rail, so a sliver poking out would hide the rail and
    /// then immediately land back on the sliver, which shows it again.
    func testSliverTargetAlwaysSitsInsideTheRail() {
        for edge in [RailEdge.left, .right] {
            for count in 1...RailLayout.maximumItemCount {
                let railHeight = RailLayout.height(for: count)
                for top in stride(from: 0.0, through: max(RailLayout.panelHeight - railHeight, 0), by: 4) {
                    let rail = RailHitArea.rail(edge: edge, railHeight: railHeight, railTop: top)
                    let strip = RailHitArea.strip(edge: edge, railHeight: railHeight, railTop: top)
                    XCTAssertTrue(
                        rail.contains(strip),
                        "sliver escaped the rail (edge: \(edge), items: \(count), top: \(top))"
                    )
                }
            }
        }
    }

    func testSliverHugsTheChosenEdge() {
        let railHeight = RailLayout.height(for: 2)
        let left = RailHitArea.strip(edge: .left, railHeight: railHeight, railTop: 0)
        let right = RailHitArea.strip(edge: .right, railHeight: railHeight, railTop: 0)
        XCTAssertEqual(left.minX, 0, accuracy: 0.5)
        XCTAssertEqual(right.maxX, RailLayout.panelWidth, accuracy: 0.5)
    }

    func testRingLookupMatchesTheDrawnRingCentres() {
        let itemCount = 2
        let railTop: CGFloat = 30
        for index in 0..<itemCount {
            let rail = RailHitArea.rail(edge: .right, railHeight: RailLayout.height(for: itemCount), railTop: railTop)
            let centre = CGPoint(
                x: rail.midX,
                y: railTop + RailHitArea.ringCenterY(index: index)
            )
            XCTAssertEqual(
                RailHitArea.ringIndex(at: centre, itemCount: itemCount, railTop: railTop, edge: .right),
                index
            )
        }
    }

    func testRingLookupIgnoresTheReadingAndTheEmptySurface() {
        let railTop: CGFloat = 0
        // Directly on the reading beneath the first ring — drag surface, not a ring.
        let rail = RailHitArea.rail(edge: .right, railHeight: RailLayout.height(for: 2), railTop: railTop)
        let onReading = CGPoint(
            x: rail.midX,
            y: RailHitArea.ringCenterY(index: 0) + RailLayout.ringDiameter / 2 + RailLayout.ringToTextSpacing + 4
        )
        XCTAssertNil(RailHitArea.ringIndex(at: onReading, itemCount: 2, railTop: railTop, edge: .right))
        // Outside the rail band entirely.
        let below = CGPoint(x: rail.midX, y: RailLayout.height(for: 2) + 20)
        XCTAssertNil(RailHitArea.ringIndex(at: below, itemCount: 2, railTop: railTop, edge: .right))
    }

    // MARK: - Detail card placement

    /// Cursor lists four percent quotas, so its card is taller than the rail. Hung off the first
    /// ring with the rail flush to the panel's top, a centred overlay would poke out above the
    /// window. The card has to stay inside the panel instead.
    func testDetailCardStaysInsideThePanelWhenTheRailIsFlushWithTheTop() {
        let cardHeight: CGFloat = 320
        let top = RailDetailLayout.cardTop(
            ringIndex: 0,
            cardHeight: cardHeight,
            railTop: 0,
            panelHeight: RailLayout.panelHeight
        )
        XCTAssertGreaterThanOrEqual(top, 0)
        XCTAssertLessThanOrEqual(top + cardHeight, RailLayout.panelHeight)
    }

    func testDetailCardCentresOnTheRingWhenThePanelHasRoom() {
        let cardHeight: CGFloat = 180
        let railTop: CGFloat = 80
        let top = RailDetailLayout.cardTop(
            ringIndex: 0,
            cardHeight: cardHeight,
            railTop: railTop,
            panelHeight: RailLayout.panelHeight
        )
        XCTAssertEqual(top, RailHitArea.ringCenterY(index: 0) - cardHeight / 2, accuracy: 0.5)
    }

    /// The card is a sibling of the rail, not a child overlay: a Cursor-sized card hung off the
    /// first ring used to be clipped to the rail's frame, which took the header off.
    func testTallDetailCardKeepsItsHeaderInsideThePanel() throws {
        let cardHeight: CGFloat = 320
        let railHeight = RailLayout.height(for: 2)
        let cardTop = RailDetailLayout.cardTop(
            ringIndex: 0,
            cardHeight: cardHeight,
            railTop: 0,
            panelHeight: RailLayout.panelHeight
        )
        let view = Color.clear
            .frame(width: RailLayout.panelWidth, height: RailLayout.panelHeight)
            .overlay(alignment: .topTrailing) {
                RailSurface(shape: RailSurfaceShape(edge: .right, isDocked: true, openness: 1))
                    .frame(width: RailLayout.width, height: railHeight)
            }
            .overlay(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.black)
                    .frame(width: RailDetailLayout.width, height: cardHeight)
                    .padding(.top, cardTop)
                    .padding(.trailing, RailLayout.width + RailDetailLayout.horizontalGap)
            }

        let ink = try inkedPixelRows(in: try render(view))
        XCTAssertTrue(ink.contains(2), "card header was clipped at the panel top")
        XCTAssertTrue(ink.contains(Int(cardHeight) - 4), "card footer was clipped")
    }

    // MARK: - Rendering

    /// The panel is taller than the rail so toggling a provider never resizes it, which only works if
    /// the surface keeps to its band and leaves the rest of the window transparent — a surface that
    /// spilled would put an opaque slab down the side of the screen.
    ///
    /// Note the shape is rendered on its own rather than through `FloatingRailView`: `ImageRenderer`
    /// can't host the `NSViewRepresentable` pointer trackers the full view installs and stands an
    /// opaque placeholder in for them, which fills the panel and tells us nothing.
    func testRailSurfaceKeepsToItsBand() throws {
        let railHeight = RailLayout.height(for: 2)
        let view = Color.clear
            .frame(width: RailLayout.width, height: RailLayout.panelHeight)
            .overlay(alignment: .top) {
                RailSurface(shape: RailSurfaceShape(edge: .right, isDocked: true, openness: 1))
                    .frame(width: RailLayout.width, height: railHeight)
            }

        let ink = try inkedPixelRows(in: try render(view))
        XCTAssertFalse(ink.isEmpty, "the surface drew nothing at all")
        XCTAssertLessThan(try XCTUnwrap(ink.max()), Int(railHeight) + 2)
        // The surface is a filled shape, so it should have painted nearly every row of its band.
        XCTAssertGreaterThan(ink.count, Int(railHeight) / 2)
    }

    /// Every state a ring can be handed draws both of its halves — the ring above and the reading
    /// below. Including the state with no number behind it: an empty track and an em dash are how the
    /// rail says it has this provider but no reading for it, so drawing nothing would be a bug.
    func testEveryRingStateDrawsItsRingAndItsReading() throws {
        let data = WidgetData(
            title: "Usage",
            icon: .providerMark("opencode"),
            kind: .percent,
            used: 42,
            limit: 100
        )
        let states: [(String, RailItem)] = [
            ("a reading", RailItem(providerID: "opencode", displayName: "OpenCode", data: data)),
            ("refreshing", RailItem(providerID: "opencode", displayName: "OpenCode", data: data, isRefreshing: true)),
            ("no data", RailItem(providerID: "cursor", displayName: "Cursor", data: nil)),
        ]

        for (label, item) in states {
            // Rendered at its ideal size, so the image is the ring's own cell and the rows below the
            // ring can only be the reading.
            let image = try render(FloatingRailRingView(item: item))
            let ink = try inkedPixelRows(in: image)
            XCTAssertFalse(ink.isEmpty, "the ring drew nothing at all (\(label))")
            let ringBottom = Int(RailLayout.ringDiameter)
            XCTAssertLessThan(try XCTUnwrap(ink.min()), ringBottom, "no ring drawn (\(label))")
            XCTAssertGreaterThan(try XCTUnwrap(ink.max()), ringBottom, "no reading drawn (\(label))")
        }
    }

    /// The rail wired to real stores: the providers it lists, the metric each ring picks out of the
    /// user's layout, and a full render of the view tree those resolve into.
    func testRailResolvesItsItemsFromTheStores() async throws {
        let (railStore, dataStore, _, registry) = try await makeRenderingFixture()
        XCTAssertEqual(railStore.providerIDs, ["opencode", "cursor"])

        let view = FloatingRailView(
            store: railStore,
            dataStore: dataStore,
            registry: registry
        )
        .frame(width: RailLayout.panelWidth, height: RailLayout.panelHeight)

        // Pixels aren't worth asserting on here (see `testRailSurfaceKeepsToItsBand`); that the tree
        // builds and lays out at the panel's size is.
        let image = try render(view)
        XCTAssertEqual(image.width, Int(RailLayout.panelWidth))
        XCTAssertEqual(image.height, Int(RailLayout.panelHeight))
    }

    private func render<V: View>(_ view: V) throws -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    /// Which pixel rows the view put any ink in. The threshold only has to clear the anti-aliased
    /// fringe: the rail draws deliberately faint things — a 15% track, tertiary text — and those count.
    private func inkedPixelRows(in image: CGImage) throws -> Set<Int> {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rows = Set<Int>()
        for y in 0..<height {
            // A bitmap context's memory is laid out top row first, so `y` already counts down from
            // the top the way SwiftUI does.
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 8 {
                rows.insert(y)
                break
            }
        }
        return rows
    }

    private func makeRenderingFixture() async throws -> (FloatingRailStore, WidgetDataStore, LayoutStore, WidgetRegistry) {
        let suite = "OpenUsageTests.FloatingRail.render.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let providerIDs = ["opencode", "cursor"]
        let runtimes: [ProviderRuntime] = providerIDs.map { id in
            let provider = Provider(id: id, displayName: id.capitalized, icon: .providerMark(id))
            let descriptor = WidgetDescriptor.percent(id: "\(id).usage", provider: provider, title: "Usage")
            return TestProviderRuntime(
                provider: provider,
                descriptors: [descriptor],
                snapshot: ProviderSnapshot(
                    providerID: id,
                    displayName: provider.displayName,
                    lines: [.progress(label: "Usage", used: 42, limit: 100, format: .percent)]
                )
            )
        }

        let registry = WidgetRegistry.from(runtimes)
        let layout = LayoutStore(
            registry: registry,
            defaults: defaults,
            defaultMetricIDs: providerIDs.map { "\($0).usage" },
            defaultPinnedMetricIDs: [],
            defaultExpandedMetricIDs: []
        )
        let dataStore = WidgetDataStore(
            registry: registry,
            providers: runtimes,
            cache: ProviderSnapshotCache(userDefaults: defaults, storageKey: "snapshots"),
            defaults: defaults
        )
        await dataStore.refreshAll()

        let railStore = FloatingRailStore(
            defaults: defaults,
            orderedEnabledProviderIDs: { providerIDs }
        )
        railStore.isEnabled = true
        return (railStore, dataStore, layout, registry)
    }

    private func makeTwoMetricFixture(
        loose: (String, Double),
        tight: (String, Double)
    ) async throws -> (WidgetDataStore, WidgetRegistry) {
        let suite = "OpenUsageTests.FloatingRail.tightest.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let provider = Provider(id: "cursor", displayName: "Cursor", icon: .providerMark("cursor"))
        let looseDesc = WidgetDescriptor.percent(id: loose.0, provider: provider, title: "Total Usage")
        let tightDesc = WidgetDescriptor.percent(id: tight.0, provider: provider, title: "API")
        let spend = WidgetDescriptor.boundedDollars(
            id: "cursor.onDemand",
            provider: provider,
            title: "Extra Usage",
            limit: 100
        )
        let runtime = TestProviderRuntime(
            provider: provider,
            descriptors: [looseDesc, tightDesc, spend],
            snapshot: ProviderSnapshot(
                providerID: "cursor",
                displayName: "Cursor",
                lines: [
                    .progress(label: "Total Usage", used: loose.1, limit: 100, format: .percent),
                    .progress(label: "API", used: tight.1, limit: 100, format: .percent),
                    .progress(label: "Extra Usage", used: 90, limit: 100, format: .dollars),
                ]
            )
        )
        let registry = WidgetRegistry.from([runtime])
        let dataStore = WidgetDataStore(
            registry: registry,
            providers: [runtime],
            cache: ProviderSnapshotCache(userDefaults: defaults, storageKey: "snapshots"),
            defaults: defaults
        )
        await dataStore.refreshAll()
        return (dataStore, registry)
    }

    // MARK: - Helpers

    private func makeStore(
        _ name: String,
        orderedEnabledProviderIDs: @escaping () -> [String] = { FloatingRailStore.candidateProviderIDs }
    ) -> (FloatingRailStore, UserDefaults) {
        let suite = "OpenUsageTests.FloatingRail.\(name).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return (
            FloatingRailStore(defaults: defaults, orderedEnabledProviderIDs: orderedEnabledProviderIDs),
            defaults
        )
    }
}
