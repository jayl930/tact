import CoreGraphics
import Testing
@testable import DesignSystem

@Suite struct DrawerPlaceTests {
    @Test func itIsKeptAsItWas() {
        let place = DrawerPlace(side: .left, height: 0.25)
        #expect(DrawerPlace(stored: place.stored) == place)
        #expect(DrawerPlace(stored: DrawerPlace.usual.stored) == .usual)
    }

    @Test(arguments: [nil, "", "left", "top 0.5", "left x", "left nan", "left 0.5 1"] as [String?])
    func anythingElseIsTheUsualPlace(stored: String?) {
        #expect(DrawerPlace(stored: stored) == .usual)
    }

    @Test func itStaysWithinTheScreen() {
        #expect(DrawerPlace(side: .left, height: -1).height == 0)
        #expect(DrawerPlace(stored: "left 7").height == 1)
    }
}

/// The design's own scene: 1000 x 600 with a menu bar of 26, here on a second screen beside and above the
/// first. Numbers from the top are the design's.
@Suite struct DrawerGeometryTests {
    private static let screen = CGRect(x: 2_000, y: 300, width: 1_000, height: 600)

    private func geometry(_ side: DrawerPlace.Side, _ height: Double = 0.5) -> DrawerGeometry {
        DrawerGeometry(screen: Self.screen, menuBar: 26, place: DrawerPlace(side: side, height: height))
    }

    /// From the scene's top left.
    private func inScene(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - Self.screen.minX, y: Self.screen.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    @Test func theHandleSitsAtItsEdge() {
        #expect(inScene(geometry(.right).closedHandle).minX == 981)
        #expect(inScene(geometry(.left).closedHandle).minX == -3)
        #expect(geometry(.right).closedHandle.size == CGSize(width: 22, height: 76))
    }

    @Test func thePanelComesOutWithTheHandleOnItsInnerSide() {
        let right = geometry(.right), left = geometry(.left)
        #expect(inScene(right.openPanel).minX == 692)
        #expect(inScene(right.openPanel).maxX == 992)
        #expect(inScene(right.openHandle).minX == 670)
        #expect(inScene(left.openPanel).minX == 8)
        #expect(inScene(left.openHandle).minX == 308)
        // One piece: both go the same way back, and the panel is out of sight then.
        #expect(right.openHandle.offsetBy(dx: right.slide, dy: 0) == right.closedHandle)
        #expect(left.openHandle.offsetBy(dx: left.slide, dy: 0) == left.closedHandle)
        #expect(right.openPanel.offsetBy(dx: right.slide, dy: 0).minX >= Self.screen.maxX)
        #expect(left.openPanel.offsetBy(dx: left.slide, dy: 0).maxX <= Self.screen.minX)
        for drawer in [right, left] {
            #expect(!drawer.closedHandle.offsetBy(dx: drawer.leave, dy: 0).intersects(Self.screen))
        }
    }

    @Test(arguments: [DrawerPlace.Side.left, .right], [0, 0.01, 0.3, 0.46, 0.9, 1])
    func everythingStaysBetweenTheMenuBarAndTheBottom(side: DrawerPlace.Side, height: Double) {
        let drawer = geometry(side, height)
        let panel = inScene(drawer.openPanel), handle = inScene(drawer.openHandle)
        #expect(panel.minY >= 40)
        #expect(panel.maxY <= 588)
        // The handle never leaves the panel's side.
        #expect(handle.minY >= panel.minY)
        #expect(handle.maxY <= panel.maxY)
    }

    @Test func theHandleGoesFromUnderTheMenuBarToAboveTheBottom() {
        #expect(inScene(geometry(.right, 0).closedHandle).midY == 80)
        #expect(inScene(geometry(.right, 1).closedHandle).midY == 550)
    }

    @Test func theWindowIsOnlyWhatShows() {
        let drawer = geometry(.right)
        #expect(drawer.window(isOpen: false).size == CGSize(width: 19, height: 76))
        #expect(drawer.window(isOpen: false).maxX == Self.screen.maxX)
        let open = drawer.window(isOpen: true)
        #expect(open.contains(drawer.openPanel))
        #expect(open.contains(drawer.openHandle))
        #expect(open.maxX == Self.screen.maxX)
        #expect(open.width < 350)
    }

    @Test func theCanvasIsMeasuredFromItsTop() {
        let drawer = geometry(.right)
        let panel = drawer.inCanvas(drawer.openPanel)
        #expect(panel.minX == DrawerGeometry.shadow)
        #expect(panel.minY == DrawerGeometry.shadow)
        #expect(drawer.inCanvas(drawer.closedHandle).midY == panel.midY)
    }

    @Test func aDraggedHandleFollowsThePointer() {
        let drawer = geometry(.right)
        let handle = inScene(drawer.draggedHandle(x: 2_400, y: 600))
        #expect(handle.midX == 400)
        #expect(handle.midY == 300)
        #expect(inScene(drawer.draggedHandle(x: 5_000, y: 5_000)).midY == 80)
        #expect(inScene(drawer.draggedHandle(x: 5_000, y: 5_000)).maxX == 1_000)
        #expect(inScene(drawer.draggedHandle(x: 0, y: 0)).midY == 550)
        #expect(inScene(drawer.draggedHandle(x: 0, y: 0)).minX == 0)
    }

    @Test func aDroppedHandleGoesToItsHalfOfTheScreen() {
        let drawer = geometry(.right)
        #expect(drawer.place(droppedAt: drawer.draggedHandle(x: 2_499, y: 600)).side == .left)
        #expect(drawer.place(droppedAt: drawer.draggedHandle(x: 2_501, y: 600)).side == .right)
        // Let go of where it was, it stays there, to the point.
        for height in [0, 0.25, 1] {
            let drawer = geometry(.left, height)
            #expect(abs(drawer.place(droppedAt: drawer.closedHandle).height - height) < 0.002)
        }
    }

    /// A screen lower than the panel: nothing to be proud of, but nothing breaks.
    @Test func aTinyScreenStillHasAHandle() {
        let drawer = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 300, height: 100), menuBar: 24, place: .usual)
        #expect(!drawer.window(isOpen: false).isNull)
        #expect(drawer.place(droppedAt: drawer.closedHandle).height == 0)
        #expect(drawer.openPanel.minY == 12)
    }
}
