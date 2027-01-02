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

    /// Taken hold of on its way in from past the edge, a few points before its margin.
    @Test(arguments: [3, 7, 15, 23] as [CGFloat])
    func takenHoldOfBesideItsMarginItDoesNotJump(out: CGFloat) {
        let margins = [Self.screen.minX + 8 - out, Self.screen.maxX - 8 - start.width + out]
        for x in margins {
            let gliding = CGRect(x: x, y: onScreen(start).minY, width: start.width, height: start.height)
            for step in -2...2 {
                #expect(geometry.moved(gliding, x: CGFloat(step), y: 0) == gliding.offsetBy(dx: CGFloat(step), dy: 0))
            }
        }
    }

    @Test func itOnlyLeavesTheScreenSideways() {
        #expect(moved(0, -900).minY == 40)
        #expect(moved(0, 900).maxY == 592)
        #expect(moved(-5_000, 0).maxX == 30)
        #expect(moved(5_000, 0).minX == 970)
    }

    @Test func pushedFarEnoughItFolds() {
        let start = onScreen(CGRect(x: 400, y: 200, width: 300, height: 232))
        #expect(!geometry.isPushedOut(onScreen(CGRect(x: -50, y: 200, width: 300, height: 232)), from: start))
        #expect(geometry.isPushedOut(onScreen(CGRect(x: -51, y: 200, width: 300, height: 232)), from: start))
        #expect(!geometry.isPushedOut(onScreen(CGRect(x: 750, y: 200, width: 300, height: 232)), from: start))
        #expect(geometry.isPushedOut(onScreen(CGRect(x: 751, y: 200, width: 300, height: 232)), from: start))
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

    @Test func thePointerIsOnOnePartOfIt() {
        func spot(_ x: CGFloat, _ y: CGFloat, on part: DrawerState.Part = .panel, _ frame: CGRect) -> DrawerSpot? {
            geometry.spot(at: CGPoint(x: Self.screen.minX + x, y: Self.screen.maxY - y), on: part, frame: onScreen(frame))
        }
        // The panel is from 400 to 700, and from 200 to 432. Its bar is at its left, from 383 to 401 and 282 to 350.
        #expect(spot(550, 300, start) == .panel)
        #expect(spot(390, 316, start) == .bar)
        #expect(spot(400.5, 316, start) == .bar)
        #expect(spot(400.5, 360, start) == .edges(.left))
        #expect(spot(704, 316, start) == .edges(.right))
        #expect(spot(695, 425, start) == .edges([.bottom, .right]))
        // The empty room around it, also above and below the bar.
        #expect(spot(390, 270, start) == nil)
        #expect(spot(380, 316, start) == nil)
        #expect(spot(720, 316, start) == nil)
        #expect(spot(550, 180, start) == nil)
        // A tab has no bar and no edges.
        let tab = CGRect(x: 980, y: 272, width: 20, height: 56)
        #expect(spot(981, 273, on: .tab, tab) == .tab)
        #expect(spot(977, 300, on: .tab, tab) == nil)
        #expect(spot(990, 332, on: .tab, tab) == nil)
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

/// More than one screen. As on a desk: the built-in one with another to its right, or above and a little to the left.
@Suite struct DrawerScreensTests {
    private static let builtIn = CGRect(x: 0, y: 0, width: 1_470, height: 956)
    private static let beside = CGRect(x: 1_470, y: 0, width: 1_920, height: 1_080)
    private static let above = CGRect(x: -201, y: 956, width: 1_920, height: 1_080)
    private static let arrangements = [
        [builtIn, beside], [builtIn, above],
        [builtIn, CGRect(x: -1_280, y: 300, width: 1_280, height: 720)],
        [builtIn, CGRect(x: 200, y: -800, width: 1_280, height: 800)],
        [builtIn, above, CGRect(x: 1_719, y: 1_100, width: 800, height: 600)],
    ]

    private static func geometry(of screen: CGRect, among screens: [CGRect]) -> DrawerGeometry {
        DrawerGeometry(screen: screen, menuBar: 32, open: DrawerGeometry.openSides(of: screen, among: screens))
    }

    private func panel(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: 300, height: 232)
    }

    // MARK: Open sides

    @Test func aSideIsOpenWhereAnotherScreenGoesOn() {
        func open(_ screen: CGRect, _ other: CGRect) -> DrawerEdges {
            DrawerGeometry.openSides(of: screen, among: [screen, other])
        }
        #expect(DrawerGeometry.openSides(of: Self.builtIn, among: [Self.builtIn]) == [])
        #expect(open(Self.builtIn, Self.beside) == .right)
        #expect(open(Self.beside, Self.builtIn) == .left)
        #expect(open(Self.builtIn, Self.above) == .top)
        #expect(open(Self.above, Self.builtIn) == .bottom)
        // To the left and below, where the numbers are less than 0.
        #expect(open(Self.builtIn, CGRect(x: -1_280, y: -700, width: 1_280, height: 720)) == .left)
        #expect(open(Self.builtIn, CGRect(x: -300, y: -800, width: 1_280, height: 800)) == .bottom)
        // Only a corner, and a gap.
        #expect(open(Self.builtIn, CGRect(x: 1_470, y: 956, width: 800, height: 600)) == [])
        #expect(open(Self.builtIn, CGRect(x: 1_480, y: 0, width: 800, height: 600)) == [])
    }

    @Test func severalSidesCanBeOpen() {
        let screens = [Self.builtIn, Self.above, CGRect(x: 1_470, y: 0, width: 800, height: 600)]
        #expect(DrawerGeometry.openSides(of: Self.builtIn, among: screens) == [.top, .right])
    }

    /// A new arrangement has to be noticed.
    @Test func openSidesMakeAnotherGeometry() {
        #expect(DrawerGeometry(screen: Self.builtIn, menuBar: 32) != DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: .right))
    }

    @Test func thePointerIsOnOneScreen() {
        let screens = [Self.builtIn, Self.above]
        #expect(DrawerGeometry.screen(at: CGPoint(x: 700, y: 500), among: screens) == 0)
        // The top row of the lower one, and the lowest of the upper one.
        #expect(DrawerGeometry.screen(at: CGPoint(x: 700, y: 956), among: screens) == 0)
        #expect(DrawerGeometry.screen(at: CGPoint(x: 700, y: 957), among: screens) == 1)
        #expect(DrawerGeometry.screen(at: CGPoint(x: 1_469.5, y: 9), among: [Self.builtIn, Self.beside]) == 0)
        #expect(DrawerGeometry.screen(at: CGPoint(x: 1_470, y: 9), among: [Self.builtIn, Self.beside]) == 1)
        #expect(DrawerGeometry.screen(at: CGPoint(x: -100, y: 500), among: screens) == nil)
    }

    // MARK: Dragging over an open side

    @Test func nothingHoldsItAtAnOpenSide() {
        let start = panel(1_000, 300)
        let right = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: .right)
        // At the margin, where it would snap, and far past the side.
        #expect(right.moved(start, x: 165, y: 0).minX == 1_165)
        #expect(right.moved(start, x: 900, y: 0).minX == 1_900)
        let top = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: .top)
        #expect(top.moved(start, x: 0, y: 386).minY == 686)
        #expect(top.moved(start, x: 0, y: 900).minY == 1_200)
        let others = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: [.left, .bottom])
        #expect(others.moved(start, x: -2_000, y: -900).origin == CGPoint(x: -1_000, y: -600))
        #expect(others.moved(start, x: -990, y: -290).origin == CGPoint(x: 10, y: 10))
    }

    @Test func itNeverFoldsByAPushThroughAnOpenSide() {
        let start = panel(600, 300)
        let right = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: .right)
        #expect(!right.isPushedOut(panel(1_400, 300), from: start))
        #expect(right.isPushedOut(panel(-51, 300), from: start))
        let left = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: .left)
        #expect(!left.isPushedOut(panel(-200, 300), from: start))
        #expect(left.isPushedOut(panel(1_221, 300), from: start))
    }

    /// Each side for itself: with one open, the others hold and snap as they do without.
    @Test(arguments: [DrawerEdges.left, .right, .top, .bottom])
    func theOtherSidesStayAsTheyAre(open: DrawerEdges) {
        let closed = DrawerGeometry(screen: Self.builtIn, menuBar: 32)
        let geometry = DrawerGeometry(screen: Self.builtIn, menuBar: 32, open: open)
        let start = panel(600, 400), tab = CGRect(x: 600, y: 400, width: 20, height: 56)
        let ways: [DrawerEdges: CGPoint] = [
            .left: CGPoint(x: -1, y: 0), .right: CGPoint(x: 1, y: 0), .top: CGPoint(x: 0, y: 1), .bottom: CGPoint(x: 0, y: -1),
        ]
        for (side, way) in ways where side != open {
            for far in stride(from: CGFloat(0), through: 1_500, by: 7) {
                let x = way.x * far, y = way.y * far
                let moved = geometry.moved(start, x: x, y: y)
                #expect(moved == closed.moved(start, x: x, y: y))
                #expect(geometry.isPushedOut(moved, from: start) == closed.isPushedOut(moved, from: start))
                #expect(geometry.movedTab(tab, x: x, y: y) == closed.movedTab(tab, x: x, y: y))
            }
        }
    }

    /// The rules from before there were open sides, written out.
    @Test func withoutOpenSidesNothingIsNew() {
        let geometry = DrawerGeometry(screen: Self.above, menuBar: 32)
        let area = CGRect(x: -193, y: 964, width: 1_904, height: 1_032)
        func snapped(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if value > low - 24, value < low + 16 {
                return low
            }
            return value > high - 16 && value < high + 24 ? high : value
        }
        for start in [panel(-193, 964), panel(500, 1_300), panel(1_411, 1_764)] {
            for x in stride(from: CGFloat(-2_500), through: 2_500, by: 13) {
                for y in stride(from: CGFloat(-1_200), through: 1_200, by: 57) {
                    let wantedX = (start.minX + x).clamped(-471, 1_689)
                    let wantedY = (start.minY + y).clamped(area.minY, area.maxY - 232)
                    let moved = geometry.moved(start, x: x, y: y)
                    #expect(moved == panel(snapped(wantedX, -193, 1_411), snapped(wantedY, area.minY, area.maxY - 232)))
                    #expect(geometry.isPushedOut(moved, from: start) == (moved.minX < -251 || moved.maxX > 1_769))
                    #expect(geometry.visible(moved, on: [Self.above]) == moved)
                }
            }
        }
    }

    // MARK: On the next screen

    /// The screen on the right is higher: at its top the panel is above all that the built-in one has.
    @Test func itGoesOnFromWhereItIs() {
        let geometry = Self.geometry(of: Self.builtIn, among: [Self.builtIn, Self.beside])
        let high = panel(1_300, 800)
        #expect(geometry.moved(high, x: 0, y: 0) == high)
        #expect(geometry.moved(high, x: -50, y: 40) == panel(1_250, 800))
        #expect(geometry.moved(high, x: -50, y: -40) == panel(1_250, 760))
        #expect(geometry.moved(high, x: 0, y: -300) == panel(1_300, 500))
        let tab = CGRect(x: 1_460, y: 1_000, width: 20, height: 56)
        #expect(geometry.movedTab(tab, x: 0, y: 0) == tab)
        #expect(geometry.movedTab(tab, x: -30, y: 10) == tab.offsetBy(dx: -30, dy: 0))
    }

    /// The screen above is wider. From its right margin straight down, the panel arrives far past the side of the
    /// built-in one, where nobody pushed it.
    @Test func whereItArrivesItIsNotPushedOut() {
        let geometry = Self.geometry(of: Self.builtIn, among: [Self.builtIn, Self.above])
        let right = panel(1_411, 800), left = panel(-193, 800)
        for start in [right, left] {
            #expect(!geometry.isPushedOut(start, from: start))
            // No hand goes straight down.
            for x in [CGFloat(-16), 16] {
                #expect(!geometry.isPushedOut(geometry.moved(start, x: x, y: -300), from: start))
            }
        }
        // Pushed on from there it folds.
        #expect(geometry.isPushedOut(geometry.moved(right, x: 25, y: 0), from: right))
        #expect(geometry.isPushedOut(geometry.moved(left, x: -25, y: 0), from: left))
        // A new drag, from inside, folds where it always did.
        let inside = panel(1_100, 500)
        #expect(!geometry.isPushedOut(geometry.moved(inside, x: 120, y: 0), from: inside))
        #expect(geometry.isPushedOut(geometry.moved(inside, x: 121, y: 0), from: inside))
    }

    @Test func theTabCrossesAndHangsOnTheNearerSide() {
        let first = Self.geometry(of: Self.builtIn, among: [Self.builtIn, Self.beside])
        let second = Self.geometry(of: Self.beside, among: [Self.builtIn, Self.beside])
        let tab = CGRect(x: 1_450, y: 400, width: 20, height: 56)
        let moved = first.movedTab(tab, x: 40, y: 10)
        #expect(moved == tab.offsetBy(dx: 40, dy: 10))
        #expect(second.tab(at: second.place(ofTab: moved, size: DrawerGeometry.usual)) == CGRect(x: 1_470, y: 410, width: 20, height: 56))
        let far = second.movedTab(moved, x: 1_500, y: 0)
        #expect(second.tab(at: second.place(ofTab: far, size: DrawerGeometry.usual)).maxX == Self.beside.maxX)
    }

    /// Let go of anywhere, also half on another screen, it ends with all of it inside, and its place is a part
    /// of that screen.
    @Test(arguments: arrangements)
    func letGoItIsInsideItsScreen(screens: [CGRect]) {
        for screen in screens {
            let geometry = Self.geometry(of: screen, among: screens)
            let room = CGRect(x: screen.minX + 8, y: screen.minY + 8, width: screen.width - 16, height: screen.height - 48)
            for x in [screen.minX - 150, screen.midX - 150, screen.maxX - 150] {
                for y in [screen.minY - 116, screen.midY - 116, screen.maxY - 116] {
                    let place = geometry.place(of: geometry.inside(panel(x, y)))
                    let end = geometry.panel(at: place)
                    #expect(room.contains(end))
                    #expect(end == geometry.inside(panel(x, y)))
                    #expect(DrawerPlace(stored: place.stored) == place)
                    // The way out of it stays the own screen's, and so does what the window shows.
                    #expect(!end.offsetBy(dx: geometry.way(of: end), dy: 0).intersects(screen))
                    #expect(screen.contains(geometry.onScreen(DrawerState(part: .panel).canvas(around: end))))
                }
            }
        }
    }

    @Test func resizingStaysOnItsScreen() {
        let geometry = Self.geometry(of: Self.builtIn, among: [Self.builtIn, Self.beside, Self.above])
        let resized = geometry.resized(panel(1_000, 600), [.top, .right], x: 900, y: 900)
        #expect(resized == CGRect(x: 1_000, y: 600, width: 462, height: 316))
    }

    // MARK: Where no screen is

    /// The left side of the higher screen is open, but above 956 nothing is there.
    @Test func pastTheRestOfAnOpenSideSomeOfItStays() {
        let screens = [Self.builtIn, Self.beside]
        let geometry = Self.geometry(of: Self.beside, among: screens)
        #expect(geometry.visible(panel(1_160, 400), on: screens) == panel(1_160, 400))
        #expect(geometry.visible(panel(1_160, 980), on: screens) == panel(1_200, 980))
        #expect(geometry.visible(panel(1_300, 980), on: screens) == panel(1_300, 980))
        // A tab is narrower than what stays of a panel: all of its width does.
        let tab = CGRect(x: 1_440, y: 1_000, width: 20, height: 56)
        #expect(geometry.visible(tab, on: screens).minX == 1_470)
    }

    /// Long drags back and forth, as the controller does them. Some of the panel can always be seen, and it
    /// never moves much further than the pointer.
    @Test(arguments: arrangements)
    func itIsNeverLost(screens: [CGRect]) {
        var random = Steps()
        for _ in 0 ..< 40 {
            var index = 0
            var geometry = Self.geometry(of: screens[0], among: screens)
            var frame = panel(600, 400)
            var start = frame
            // On the bar, beside the panel, or on the panel.
            var pointer = CGPoint(x: 585 + random.next(315), y: 401 + random.next(230))
            var from = pointer
            for _ in 0 ..< 300 {
                let next = CGPoint(x: pointer.x + random.next(240) - 120, y: pointer.y + random.next(240) - 120)
                guard let on = DrawerGeometry.screen(at: next, among: screens) else {
                    continue
                }
                let before = frame
                frame = geometry.visible(geometry.moved(start, x: next.x - from.x, y: next.y - from.y), on: screens)
                let seen = screens.map { $0.intersection(frame) }
                #expect(seen.contains { $0.width >= 30 && $0.height >= 30 })
                // Its own way, and at most a margin it snaps to or leaves, or what was held back.
                #expect(abs(frame.minX - before.minX) <= abs(next.x - pointer.x) + 80)
                pointer = next
                if on != index {
                    index = on
                    geometry = Self.geometry(of: screens[on], among: screens)
                    from = next
                    start = frame
                }
            }
        }
    }
}

/// The same steps each time.
private struct Steps {
    private var state: UInt64 = 7

    mutating func next(_ range: CGFloat) -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (CGFloat(state >> 33) / CGFloat(UInt64(1) << 31) * range).rounded(.down)
    }
}
