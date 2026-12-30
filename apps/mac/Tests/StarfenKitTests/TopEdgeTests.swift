import CoreGraphics
import Foundation
import Testing
import StarfenKit

/// A window that fills a screen, with the pointer at its top and on its way from there.
@Suite struct TopEdgeTests {
    let screen = CGRect(x: 0, y: 0, width: 1280, height: 832)
    /// Beside a notch, the menu bar has a strip of its own over the window.
    let window = CGRect(x: 0, y: 0, width: 1280, height: 803)

    private func shows(_ isOut: Bool, _ x: CGFloat, _ y: CGFloat, rested: TimeInterval = 0, over full: CGRect? = nil) -> Bool {
        TopEdge.showsRow(isOut, pointer: CGPoint(x: x, y: y), rested: rested, menuBar: 24, window: full ?? window, screen: full ?? screen)
    }

    @Test func itComesAtTheTopAndGoesWithThePointer() {
        #expect(!shows(false, 640, 400) && !shows(false, 60, 777))
        #expect(shows(false, 640, 832) && shows(false, 5, 810) && shows(false, 640, 803))
        // It is as wide as the window, and the pointer can rest on it.
        #expect(shows(true, 60, 780, rested: 60) && shows(true, 1200, 775, rested: 60))
        #expect(!shows(true, 640, 700) && !shows(true, 60, 700))
    }

    @Test func aTabUnderItStaysWhereItIsUntilThePointerRests() {
        #expect(shows(true, 640, 746) && shows(true, 640, 746, rested: 0.5))
        #expect(!shows(true, 640, 746, rested: 1) && !shows(false, 640, 746))
    }

    @Test func anotherScreenHasNothingToDoWithIt() {
        #expect(!shows(false, 640, 900) && !shows(true, 640, 900) && !shows(true, -20, 820) && !shows(false, 1300, 832))
        let second = CGRect(x: 1280, y: -200, width: 1920, height: 1080)
        #expect(shows(false, 2000, 880, over: second) && !shows(false, 640, 832, over: second))
    }

    @Test func aMenuBarWithoutAStripLiesOverTheWindow() {
        #expect(TopEdge.covered(by: 33, window: window, screen: screen) == 0)
        #expect(TopEdge.covered(by: 24, window: screen, screen: screen) == 24)
        // The row is under the menu bar there, so the way down to it is longer.
        #expect(shows(true, 60, 780, rested: 60, over: screen) && !shows(true, 60, 773, rested: 60, over: screen))
    }
}
