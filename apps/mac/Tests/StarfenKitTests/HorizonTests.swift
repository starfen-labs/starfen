import Foundation
import StarfenKit
import Testing

/// Day comes up over a window of any shape without a jump: nothing of it is seen before, and nothing of the night is left after.
@Suite struct HorizonTests {
    @Test(arguments: [CGSize(width: 1010, height: 664), CGSize(width: 1280, height: 832), CGSize(width: 5120, height: 1440), CGSize(width: 1010, height: 2100)])
    func beginsBelowTheWindowAndEndsAboveIt(size: CGSize) {
        let horizon = Horizon(size: size)
        for x in [0, size.width / 2, size.width] {
            for y in [0, size.height] {
                let away = hypot(x - horizon.center.x, y - horizon.center.y)
                #expect(away > horizon.down)
                #expect(away < horizon.up - Horizon.edge)
            }
        }
    }

    @Test func itsEdgeStaysWithinTheLargestCircle() {
        let horizon = Horizon(size: CGSize(width: 1280, height: 832))
        for radius in [0, horizon.down, horizon.up] {
            for parts in [horizon.stops(at: radius), horizon.glow(at: radius)] {
                #expect(parts == parts.sorted() && parts.allSatisfy { (0...1).contains($0) })
            }
        }
    }
}
