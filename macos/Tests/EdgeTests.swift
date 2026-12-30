import CoreGraphics
import Testing

struct EdgeTests {
    private let main = CGRect(x: 0, y: 0, width: 1500, height: 900)
    private let second = CGRect(x: 1500, y: 100, width: 1000, height: 600)

    @Test func opensOnlyAtTheChosenEdge() {
        let right = CGPoint(x: 1499.5, y: 450)
        #expect(EdgeGeometry.touchedScreen(mouse: right, screens: [main], side: .right) == 0)
        #expect(EdgeGeometry.touchedScreen(mouse: right, screens: [main], side: .left) == nil)
        #expect(EdgeGeometry.touchedScreen(mouse: right, screens: [main], side: .off) == nil)
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 0, y: 450), screens: [main], side: .left) == 0)
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 1400, y: 450), screens: [main], side: .right) == nil)
    }

    @Test func leavesCornersAlone() {
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 1499.5, y: 899), screens: [main], side: .right) == nil)
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 1499.5, y: 2), screens: [main], side: .right) == nil)
    }

    @Test func ignoresEdgeBetweenScreens() {
        let screens = [main, second]
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 1499.5, y: 450), screens: screens, side: .right) == nil)
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 1499.5, y: 800), screens: screens, side: .right) == 0)
        #expect(EdgeGeometry.touchedScreen(mouse: CGPoint(x: 2499.5, y: 450), screens: screens, side: .right) == 1)
    }

    @Test func widthFollowsContentWithinTheScreen() {
        #expect(EdgeGeometry.fittedWidth(content: 100, visible: main) == EdgeGeometry.minWidth)
        #expect(EdgeGeometry.fittedWidth(content: 700.2, visible: main) == 701)
        #expect(EdgeGeometry.fittedWidth(content: 5000, visible: main) == 1200)
        #expect(EdgeGeometry.fittedWidth(content: 5000, visible: second) == 920)
    }

    @Test func followsTheDraggedEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 900)
        func width(_ mouse: CGFloat, _ side: EdgeSide, grab: CGFloat = 0) -> CGFloat {
            EdgeGeometry.draggedWidth(mouse: mouse, grab: grab, screen: screen, visible: screen, side: side)
        }
        #expect(width(890, .right) == 700)
        #expect(width(893, .right, grab: 3) == 700) // つかんだ場所のずれで、幅が飛ばない
        #expect(width(710, .left) == 700)
        #expect(width(1500, .right) == EdgeGeometry.minWidth)
        #expect(width(0, .right) == EdgeGeometry.maxWidth)
        let wide = EdgeGeometry.panelFrame(visible: main, screen: main, side: .right, width: 700)
        #expect(wide.maxX == 1500 && wide.width == 700 + EdgeGeometry.margin * 2)
    }

    @Test func panelHugsTheEdge() {
        let visible = CGRect(x: 0, y: 70, width: 1500, height: 800)
        let right = EdgeGeometry.panelFrame(visible: visible, screen: main, side: .right)
        #expect(right.maxX == 1500 && right.minY == 70 && right.height == 800)
        #expect(EdgeGeometry.panelFrame(visible: visible, screen: main, side: .left).minX == 0)
        #expect(EdgeGeometry.keepsOpen(mouse: CGPoint(x: right.minX - 10, y: 400), panel: right))
        #expect(!EdgeGeometry.keepsOpen(mouse: CGPoint(x: right.minX - 40, y: 400), panel: right))
    }

    @Test func dropsUnderTheMenuBarIcon() {
        let visible = CGRect(x: 0, y: 70, width: 1500, height: 800)
        // アイコンの真下に、真ん中をそろえて置く
        let right = EdgeGeometry.dropRight(icon: 1000, width: 480, visible: visible)
        let area = EdgeGeometry.dropArea(right: right, visible: visible, screen: main)
        let frame = EdgeGeometry.panelFrame(visible: area.visible, screen: area.screen, side: .right, width: 480)
        #expect(frame.midX == 1000 && frame.width == 500 && frame.maxY == 870 && frame.height == EdgeGeometry.dropHeight)
        // 画面の端に近い時や、アイコンの場所が分からない時も、画面からはみ出さない
        #expect(EdgeGeometry.dropRight(icon: 1480, width: 480, visible: visible) == 1500)
        #expect(EdgeGeometry.dropRight(icon: 20, width: 480, visible: visible) == 500)
        #expect(EdgeGeometry.dropRight(icon: nil, width: 480, visible: visible) == 1500)
        // 幅を変えても、右の縁は動かない
        let wider = EdgeGeometry.panelFrame(visible: area.visible, screen: area.screen, side: .right, width: 700)
        #expect(wider.maxX == frame.maxX && wider.minX >= 0)
        // 低い画面では、画面の高さに収める
        #expect(EdgeGeometry.dropArea(right: 2500, visible: second, screen: second).visible.height == 600)
    }
}
