import CoreGraphics
import Testing
@testable import DesignSystem

@Suite struct DrawerPlaceTests {
    @Test(arguments: [
        DrawerPlace.usual,
        DrawerPlace(across: 0.3, height: .panel(1 / 3), size: CGSize(width: 412, height: 96)),
        DrawerPlace(across: 0, height: .tab(0.25), size: CGSize(width: 220, height: 520), isFolded: true),
    ])
    func itIsKeptAsItWas(place: DrawerPlace) {
        #expect(DrawerPlace(stored: place.stored) == place)
    }

    /// The handle of 1.1.21 and before. The panel opens where it did.
    @Test func thePlaceOfTheOldHandleIsRead() {
        #expect(DrawerPlace(stored: "right 0.46") == DrawerPlace(across: 1, height: .tab(0.46)))
        #expect(DrawerPlace(stored: "left 7") == DrawerPlace(across: 0, height: .tab(1)))
        #expect(DrawerPlace(stored: "left 0.2").size == DrawerGeometry.usual)
        #expect(!DrawerPlace(stored: "left 0.2").isFolded)
    }

    @Test(arguments: [
        nil, "", "left", "top 0.5", "left x", "left nan", "left 0.5 1",
        "1 panel 0.5 300 232", "1 panel 0.5 300 232 shut", "1 window 0.5 300 232 open", "nan panel 0.5 300 232 open",
        "1 panel 0.5 inf 232 open", "1 panel 0.5 300 232 open 1",
    ] as [String?])
    func anythingElseIsTheUsualPlace(stored: String?) {
        #expect(DrawerPlace(stored: stored) == .usual)
    }

    @Test func itStaysWithinItsLimits() {
        let small = DrawerPlace(stored: "-1 panel 7 1 -5 open")
        #expect(small == DrawerPlace(across: 0, height: .panel(1), size: DrawerGeometry.least))
        let large = DrawerPlace(stored: "9 tab -2 9000 9000 folded")
        #expect(large == DrawerPlace(across: 1, height: .tab(0), size: DrawerGeometry.most, isFolded: true))
    }
}

/// The design's own scene: 1000 x 600 with a menu bar of 32, here on a second screen beside and above the
/// first. Numbers from the top are the design's.
@Suite struct DrawerGeometryTests {
    private static let screen = CGRect(x: 2_000, y: 300, width: 1_000, height: 600)
    private let geometry = DrawerGeometry(screen: Self.screen, menuBar: 32)
    private let start = CGRect(x: 400, y: 200, width: 300, height: 232)

    /// Between the screen and the scene, whose top left is 0: the same way back.
    private func inScene(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX - Self.screen.minX, y: Self.screen.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    private func onScreen(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + Self.screen.minX, y: Self.screen.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// `start` dragged, down with a larger `y` as in the scene.
    private func moved(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        inScene(geometry.moved(onScreen(start), x: x, y: -y))
    }

    private func resized(_ edges: DrawerEdges, _ x: CGFloat, _ y: CGFloat) -> CGRect {
        inScene(geometry.resized(onScreen(start), edges, x: x, y: -y))
    }

    // MARK: The panel

    @Test func atFirstItIsAtTheRightMargin() {
        #expect(inScene(geometry.panel(at: .usual)) == CGRect(x: 692, y: 184, width: 300, height: 232))
    }

    @Test func itIsPutBackToThePoint() {
        for frame in [start, CGRect(x: 8, y: 40, width: 220, height: 88), CGRect(x: 351, y: 71, width: 640, height: 520)] {
            let place = geometry.place(of: onScreen(frame))
            #expect(inScene(geometry.panel(at: place)) == frame)
            #expect(DrawerPlace(stored: place.stored) == place)
        }
    }

    @Test func onAnotherScreenItIsAtTheSameMargins() {
        let corner = geometry.place(of: onScreen(CGRect(x: 692, y: 360, width: 300, height: 232)))
        let large = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 1_920, height: 1_080), menuBar: 24)
        #expect(large.panel(at: corner) == CGRect(x: 1_612, y: 8, width: 300, height: 232))
    }

    @Test(arguments: [0, 0.3, 1], [DrawerPlace.Height.panel(0), .panel(0.6), .panel(1), .tab(0), .tab(0.5), .tab(1)])
    func allOfItIsInsideTheMargins(across: Double, height: DrawerPlace.Height) {
        for size in [DrawerGeometry.least, DrawerGeometry.usual, DrawerGeometry.most] {
            let panel = inScene(geometry.panel(at: DrawerPlace(across: across, height: height, size: size)))
            #expect(CGRect(x: 8, y: 40, width: 984, height: 552).contains(panel))
            #expect(panel.size == size)
        }
    }

    /// A screen smaller than the panel: nothing to be proud of, but nothing breaks.
    @Test func onATinyScreenItIsSmaller() {
        let tiny = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 200, height: 100), menuBar: 24)
        let panel = tiny.panel(at: .usual)
        #expect(panel == CGRect(x: 8, y: 8, width: 184, height: 60))
        #expect(tiny.place(of: panel).height == .panel(0))
        #expect(tiny.resized(panel, [.top, .right], x: 500, y: 500) == panel)
        #expect(tiny.place(ofTab: tiny.tab(at: .usual), size: DrawerGeometry.usual).height == .tab(0))
    }

    @Test func theBarIsOnTheInnerSide() {
        let right = onScreen(CGRect(x: 692, y: 184, width: 300, height: 232))
        let left = onScreen(CGRect(x: 8, y: 184, width: 300, height: 232))
        #expect(geometry.side(of: right) == .right)
        #expect(geometry.side(of: left) == .left)
        #expect(inScene(geometry.bar(beside: right)) == CGRect(x: 675, y: 266, width: 18, height: 68))
        #expect(inScene(geometry.bar(beside: left)) == CGRect(x: 307, y: 266, width: 18, height: 68))
    }

    // MARK: Moving

    @Test func itGoesWhereItIsDragged() {
        #expect(moved(50, -30) == start.offsetBy(dx: 50, dy: -30))
        #expect(moved(0.4, 0.4) == start)
    }

    @Test func nearAnEdgeItGoesToTheMargin() {
        // Its left edge at 23, 24, -15 and -16.
        #expect(moved(-377, 0).minX == 8)
        #expect(moved(-376, 0).minX == 24)
        #expect(moved(-415, 0).minX == 8)
        #expect(moved(-416, 0).minX == -16)
        // Its right edge the same way.
        #expect(moved(277, 0).maxX == 992)
        #expect(moved(276, 0).maxX == 976)
        #expect(moved(315, 0).maxX == 992)
        #expect(moved(316, 0).maxX == 1_016)
        // Its top at 55 and 56, its bottom at 577 and 576.
        #expect(moved(0, -145).minY == 40)
        #expect(moved(0, -144).minY == 56)
        #expect(moved(0, 145).maxY == 592)
        #expect(moved(0, 144).maxY == 576)
    }

    @Test func itOnlyLeavesTheScreenSideways() {
        #expect(moved(0, -900).minY == 40)
        #expect(moved(0, 900).maxY == 592)
        #expect(moved(-5_000, 0).maxX == 30)
        #expect(moved(5_000, 0).minX == 970)
    }

    @Test func pushedFarEnoughItFolds() {
        #expect(!geometry.isPushedOut(onScreen(CGRect(x: -50, y: 200, width: 300, height: 232))))
        #expect(geometry.isPushedOut(onScreen(CGRect(x: -51, y: 200, width: 300, height: 232))))
        #expect(!geometry.isPushedOut(onScreen(CGRect(x: 750, y: 200, width: 300, height: 232))))
        #expect(geometry.isPushedOut(onScreen(CGRect(x: 751, y: 200, width: 300, height: 232))))
        // The largest one is still nearer to the side it was pushed out of, and opens at its margin.
        let pushed = onScreen(CGRect(x: -51, y: 60, width: 640, height: 520))
        #expect(geometry.side(of: pushed) == .left)
        #expect(inScene(geometry.inside(pushed)).minX == 8)
        #expect(geometry.place(of: geometry.inside(pushed), isFolded: true).isFolded)
    }

    // MARK: Resizing

    @Test func anEdgeMovesAlone() {
        #expect(resized(.right, 40, 99) == CGRect(x: 400, y: 200, width: 340, height: 232))
        #expect(resized(.left, 40, 99) == CGRect(x: 440, y: 200, width: 260, height: 232))
        #expect(resized(.top, 99, -40) == CGRect(x: 400, y: 160, width: 300, height: 272))
        #expect(resized(.bottom, 99, -40) == CGRect(x: 400, y: 200, width: 300, height: 192))
    }

    @Test func aCornerMovesTwo() {
        #expect(resized([.bottom, .right], 10, 20) == CGRect(x: 400, y: 200, width: 310, height: 252))
        #expect(resized([.bottom, .left], 10, 20) == CGRect(x: 410, y: 200, width: 290, height: 252))
        #expect(resized([.top, .left], 10, 20) == CGRect(x: 410, y: 220, width: 290, height: 212))
        #expect(resized([.top, .right], 10, 20) == CGRect(x: 400, y: 220, width: 310, height: 212))
    }

    @Test func itsSizeHasLimitsAndTheOtherEdgesStay() {
        #expect(resized([.bottom, .right], -900, -900) == CGRect(x: 400, y: 200, width: 220, height: 88))
        #expect(resized([.top, .left], 900, 900) == CGRect(x: 480, y: 344, width: 220, height: 88))
        // As far as the margins.
        #expect(resized([.bottom, .right], 900, 900) == CGRect(x: 400, y: 200, width: 592, height: 392))
        #expect(resized([.top, .left], -900, -900) == CGRect(x: 60, y: 40, width: 640, height: 392))
        let large = DrawerGeometry(screen: CGRect(x: 0, y: 0, width: 3_000, height: 2_000), menuBar: 24)
        #expect(large.resized(start, [.top, .right], x: 5_000, y: 5_000).size == DrawerGeometry.most)
    }

    @Test func edgesAreHeldFromBothSides() {
        func edges(_ x: CGFloat, _ y: CGFloat) -> DrawerEdges? {
            DrawerGeometry.edges(of: onScreen(start), at: CGPoint(x: Self.screen.minX + x, y: Self.screen.maxY - y))
        }
        // The panel is from 400 to 700, and from 200 to 432.
        #expect(edges(396, 300) == .left)
        #expect(edges(404, 300) == .left)
        #expect(edges(704, 300) == .right)
        #expect(edges(550, 196) == .top)
        #expect(edges(550, 436) == .bottom)
        #expect(edges(550, 300) == nil)
        #expect(edges(394, 300) == nil)
        #expect(edges(550, 438) == nil)
        #expect(edges(684, 416) == [.bottom, .right])
        #expect(edges(682, 414) == nil)
        #expect(edges(704, 436) == [.bottom, .right])
        #expect(edges(412, 420) == [.bottom, .left])
        #expect(edges(412, 212) == [.top, .left])
        #expect(edges(692, 208) == [.top, .right])
        #expect(edges(690, 210) == nil)
    }

    // MARK: The tab

    @Test func theTabHangsAtTheMiddleOfThePanel() {
        #expect(inScene(geometry.tab(at: .usual)) == CGRect(x: 980, y: 272, width: 20, height: 56))
        let left = geometry.place(of: onScreen(CGRect(x: 100, y: 184, width: 300, height: 232)), isFolded: true)
        #expect(inScene(geometry.tab(at: left)) == CGRect(x: 0, y: 272, width: 20, height: 56))
        // A low panel at the very top.
        let top = geometry.place(of: onScreen(CGRect(x: 8, y: 40, width: 300, height: 88)))
        #expect(inScene(geometry.tab(at: top)).minY == 56)
    }

    @Test func aDraggedTabStaysOnTheScreen() {
        let tab = geometry.tab(at: .usual)
        #expect(inScene(geometry.movedTab(tab, x: -400, y: 100)) == CGRect(x: 580, y: 172, width: 20, height: 56))
        #expect(inScene(geometry.movedTab(tab, x: 5_000, y: 5_000)).origin == CGPoint(x: 980, y: 44))
        #expect(inScene(geometry.movedTab(tab, x: -5_000, y: -5_000)).origin == CGPoint(x: 0, y: 532))
    }

    @Test func thePanelOpensWhereItsTabWasPut() {
        let tab = onScreen(CGRect(x: 300, y: 400, width: 20, height: 56))
        let place = geometry.place(ofTab: tab, size: CGSize(width: 400, height: 100))
        #expect(place.isFolded)
        #expect(inScene(geometry.tab(at: place)) == CGRect(x: 0, y: 400, width: 20, height: 56))
        #expect(inScene(geometry.panel(at: place)) == CGRect(x: 8, y: 378, width: 400, height: 100))
        // At the top the panel is lower than its tab, which stays.
        let high = geometry.place(ofTab: onScreen(CGRect(x: 900, y: 44, width: 20, height: 56)), size: DrawerGeometry.usual)
        #expect(inScene(geometry.tab(at: high)) == CGRect(x: 980, y: 44, width: 20, height: 56))
        #expect(inScene(geometry.panel(at: high)).minY == 40)
    }

    // MARK: Coming and going

    @Test func nothingIsLeftOnTheScreen() {
        let right = onScreen(CGRect(x: 520, y: 184, width: 300, height: 232))
        let left = onScreen(CGRect(x: 100, y: 184, width: 300, height: 232))
        #expect(geometry.way(of: right) == 492)
        #expect(geometry.way(of: left) == -412)
        for frame in [right, left, geometry.tab(at: .usual)] {
            #expect(!frame.offsetBy(dx: geometry.way(of: frame), dy: 0).intersects(Self.screen))
        }
    }

    @Test func theCanvasHasRoomForTheWay() {
        var state = DrawerState(part: .panel)
        let frame = CGRect(x: 100, y: 100, width: 300, height: 232)
        #expect(state.canvas(around: frame) == CGRect(x: 68, y: 68, width: 364, height: 296))
        state.way = 200
        #expect(state.canvas(around: frame) == CGRect(x: 68, y: 68, width: 564, height: 296))
        state.way = -200
        #expect(state.canvas(around: frame) == CGRect(x: -132, y: 68, width: 564, height: 296))
        // The bar is beside the panel, on either side.
        state.way = 0
        #expect(DrawerGeometry.bar.width - DrawerGeometry.overlap < state.margin)
    }

    @Test func theWindowIsOnlyWhatIsOnTheScreen() {
        let panel = geometry.panel(at: .usual)
        let window = geometry.onScreen(DrawerState(part: .panel).canvas(around: panel))
        #expect(window.contains(panel))
        #expect(window.maxX == Self.screen.maxX)
        #expect(window.width == 340)
        // Never nothing: a window has to have a frame.
        let elsewhere = CGRect(x: 0, y: 0, width: 10, height: 10)
        #expect(geometry.onScreen(elsewhere) == elsewhere)
    }
}
