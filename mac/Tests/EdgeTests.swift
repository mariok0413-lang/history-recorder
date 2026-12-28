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

    @Test func panelHugsTheEdge() {
        let visible = CGRect(x: 0, y: 70, width: 1500, height: 800)
        let right = EdgeGeometry.panelFrame(visible: visible, screen: main, side: .right)
        #expect(right.maxX == 1500 && right.minY == 70 && right.height == 800)
        #expect(EdgeGeometry.panelFrame(visible: visible, screen: main, side: .left).minX == 0)
        #expect(EdgeGeometry.keepsOpen(mouse: CGPoint(x: right.minX - 10, y: 400), panel: right))
        #expect(!EdgeGeometry.keepsOpen(mouse: CGPoint(x: right.minX - 40, y: 400), panel: right))
    }
}
