import ClipCore
import CoreGraphics
import Testing

/// A 14 inch built-in display: 1512 x 982 with a 190 x 32 notch (its auxiliary areas are 661 wide).
let builtIn = ScreenInfo(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                         auxiliaryLeftWidth: 661, auxiliaryRightWidth: 661)
/// An external display to the right of it, higher up.
let external = ScreenInfo(frame: CGRect(x: 1512, y: 200, width: 2560, height: 1440))

@Suite struct NotchGeometryTests {
    @Test func notch() throws {
        let g = NotchGeometry(builtIn)
        #expect(g.notch == CGRect(x: 661, y: 950, width: 190, height: 32))
        #expect(g.hoverArea == g.notch)
        #expect(g.restingPill == nil)
        #expect(g.copied(pillWidth: 170) == g.copied)
        #expect(g.copied == CGRect(x: 581, y: 950, width: 350, height: 32))
        #expect(g.stack == CGRect(x: 591, y: 950, width: 330, height: 32))
        #expect(g.panel(height: 548) == CGRect(x: 406, y: 434, width: 700, height: 548))
        #expect(g.panel(width: NotchGeometry.previewWidth, height: 564) == CGRect(x: 306, y: 418, width: 900, height: 564))
    }

    @Test func noNotch() {
        let g = NotchGeometry(external)
        #expect(g.notch == nil && !g.hasNotch)
        // Top centre: the screen's middle is at 2792 and its top at 1640.
        #expect(g.restingPill == CGRect(x: 2756, y: 1617, width: 72, height: 18))
        #expect(g.hoverArea == CGRect(x: 2756, y: 1617, width: 72, height: 23))
        // The copied pill covers the resting one.
        #expect(g.copied.contains(g.restingPill!))
        #expect(g.copied == CGRect(x: 2737, y: 1611, width: 110, height: 24))
        #expect(g.stack == g.copied)
        #expect(g.copied(pillWidth: 170) == CGRect(x: 2707, y: 1611, width: 170, height: 24))
        #expect(g.panel(height: 548) == CGRect(x: 2442, y: 1084, width: 700, height: 548))
    }

    /// Each display gets its own frames in global coordinates.
    @Test func twoDisplays() {
        let a = NotchGeometry(builtIn), b = NotchGeometry(external)
        #expect(a.panel(height: 548).maxX <= builtIn.frame.maxX)
        #expect(b.panel(height: 548).minX >= external.frame.minX)
        #expect(b.panel(height: 548).maxY == external.frame.maxY - NotchGeometry.panelDrop)
    }

    /// A rotated built-in display reports no top safe area, and so no notch.
    @Test func rotated() {
        let g = NotchGeometry(ScreenInfo(frame: CGRect(x: 0, y: 0, width: 982, height: 1512)))
        #expect(g.notch == nil)
        #expect(g.hoverArea.midX == 491 && g.hoverArea.maxY == 1512)
    }

    @Test func incompleteInsetsAreNoNotch() {
        let frame = builtIn.frame
        #expect(NotchGeometry(ScreenInfo(frame: frame, safeAreaTop: 32)).notch == nil)
        #expect(NotchGeometry(ScreenInfo(frame: frame, safeAreaTop: 32, auxiliaryLeftWidth: 661)).notch == nil)
        #expect(NotchGeometry(ScreenInfo(frame: frame, safeAreaTop: 0, auxiliaryLeftWidth: 661, auxiliaryRightWidth: 661)).notch == nil)
        #expect(NotchGeometry(ScreenInfo(frame: frame, safeAreaTop: 32, auxiliaryLeftWidth: 756, auxiliaryRightWidth: 756)).notch == nil)
    }

    @Test func panelFitsASmallScreen() {
        let g = NotchGeometry(ScreenInfo(frame: CGRect(x: 0, y: 0, width: 600, height: 400)))
        let panel = g.panel(height: 548)
        #expect(panel.width == 600)
        #expect(panel.height == 400 - NotchGeometry.panelDrop)
        #expect(g.screen.contains(panel))
    }
}
