import CoreGraphics
import Testing
@testable import PromptBoardKit

struct OverlayPlacementTests {
    private let gap: CGFloat = 6
    private let panelSize = CGSize(width: 440, height: 549)
    private let mainVisible = CGRect(x: 0, y: 0, width: 1728, height: 1084)

    private func origin(
        anchor: CGRect, size: CGSize? = nil, visible: CGRect? = nil
    ) -> CGPoint {
        OverlayPlacement.origin(
            anchor: anchor, panelSize: size ?? panelSize, visibleFrame: visible ?? mainVisible, gap: gap
        )
    }

    @Test func placesBelowAnchorWhenItFits() {
        #expect(origin(anchor: CGRect(x: 100, y: 800, width: 2, height: 18)) == CGPoint(x: 100, y: 245))
    }

    @Test func flipsAboveAnchorWhenBelowDoesNotFit() {
        #expect(origin(anchor: CGRect(x: 864, y: 40, width: 2, height: 18)) == CGPoint(x: 864, y: 64))
    }

    @Test func clampsInsideWhenNeitherSideFits() {
        let visible = CGRect(x: 0, y: 0, width: 1728, height: 700)
        let placed = origin(anchor: CGRect(x: 864, y: 350, width: 2, height: 18), visible: visible)
        #expect(placed.y == 0)
        #expect(visible.contains(CGRect(origin: placed, size: panelSize)))
    }

    @Test func panelTallerThanVisibleKeepsTopEdgeOnScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1728, height: 700)
        let placed = origin(
            anchor: CGRect(x: 864, y: 350, width: 2, height: 18), size: CGSize(width: 440, height: 900), visible: visible
        )
        #expect(placed.y == -200)
    }

    @Test func staysInsideSecondDisplay() {
        let visible = CGRect(x: 1728, y: -300, width: 1920, height: 1055)
        let placed = origin(anchor: CGRect(x: 2000, y: -260, width: 2, height: 18), visible: visible)
        #expect(placed == CGPoint(x: 2000, y: -236))
        #expect(visible.contains(CGRect(origin: placed, size: panelSize)))
    }

    @Test func clampsHorizontally() {
        #expect(origin(anchor: CGRect(x: 1600, y: 800, width: 2, height: 18)).x == 1288)
        #expect(origin(anchor: CGRect(x: -50, y: 800, width: 2, height: 18)).x == 0)
    }

    @Test func zeroSizeAnchorNearBottomStaysInside() {
        let placed = origin(anchor: CGRect(x: 864, y: 40, width: 0, height: 0))
        #expect(placed == CGPoint(x: 864, y: 46))
        #expect(mainVisible.contains(CGRect(origin: placed, size: panelSize)))
    }

    @Test func flipsAboveWhenPanelTopLandsExactlyOnVisibleEdge() {
        let placed = origin(anchor: CGRect(x: 864, y: 529, width: 0, height: 0))
        #expect(placed.y + panelSize.height == mainVisible.maxY)
        #expect(placed == CGPoint(x: 864, y: 535))
    }
}
