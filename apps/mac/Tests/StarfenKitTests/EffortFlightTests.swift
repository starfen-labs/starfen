import Foundation
import Metal
import Testing

@testable import StarfenKit

@Suite struct EffortFlightTests {
    /// Every model has levels of its own. Whatever they are, the least sets off and the most is at the end.
    @Test func theMostThereIsIsAlwaysTheEnd() {
        func stages(_ ids: String...) -> [Double] { EffortLevel.levels(ids).map(\.stage) }
        #expect(stages("low", "medium", "high", "xhigh", "max") == [0, 1, 2, 3, 4])
        #expect(stages("low", "medium", "high", "xhigh") == [0, 1, 3, 4])
        #expect(stages("low", "medium", "high") == [0, 2, 4])
        #expect(stages("low", "high") == [0, 4])
        #expect(stages("high") == [4])
        // What hardly thinks comes before that, and never takes a place from the others.
        #expect(stages("none", "minimal", "low", "medium", "high") == [-2, -1, 0, 2, 4])
        #expect(stages("none", "low", "medium", "high", "xhigh") == [-2, 0, 1, 3, 4])
        #expect(stages().isEmpty)
    }

    @Test func levelsComeInOrderAndSayWhatTheyMean() {
        let levels = EffortLevel.levels(["max", "low", "somethingNew", "xhigh"])
        #expect(levels.map(\.id) == ["low", "xhigh", "max"])
        #expect(levels.map(\.title) == ["Low", "X-high", "Max"])
        #expect(EffortLevel.levels(Thinking.allEfforts).allSatisfy { !$0.about.isEmpty })
        #expect(EffortLevel.levels(Effort.allCases.map(\.rawValue)).map(\.title) == Effort.allCases.map(\.title))
    }

    @Test func theFlightGoesThroughWhatIsBetweenTwoLevels() {
        let stages = [-1.0, 0, 2, 4]
        #expect(EffortFlight.stage(at: 0, among: stages) == -1)
        #expect(abs(EffortFlight.stage(at: 1.0 / 3, among: stages)) < 1e-9)
        #expect(abs(EffortFlight.stage(at: 0.5, among: stages) - 1) < 1e-9)
        #expect(EffortFlight.stage(at: 1, among: stages) == 4)
        #expect(EffortFlight.stage(at: 1.4, among: stages) == 4)
        #expect(EffortFlight.stage(at: 0.7, among: [4]) == 4)
        #expect(EffortFlight.stage(at: 0.7, among: []) == 0)
    }

    /// It comes to rest where it is wanted, whatever the pace of the screen, and hardly overshoots.
    @Test(arguments: [1.0 / 120, 1.0 / 60, 1.0 / 30, 0.05]) func theLightComesToRest(every step: Double) {
        for isHeld in [true, false] {
            var flight = EffortFlight(at: 0), farthest = 0.0, time = 0.0
            while !flight.isThere(0.5), time < 5 {
                _ = flight.fly(to: 0.5, isHeld: isHeld, for: step)
                farthest = max(farthest, flight.place)
                time += step
            }
            #expect(flight.place == 0.5 && flight.speed == 0)
            #expect(farthest < 0.52)
            #expect(time < (isHeld ? 0.7 : 1.4))
        }
    }

    /// The burst at the end comes once for each time that it gets there.
    @Test func itArrivesOnce() {
        var flight = EffortFlight(at: 0.75)
        func fly(to goal: Double, _ frames: Int) -> Int { (0..<frames).count { _ in flight.fly(to: goal, isHeld: false, for: 1.0 / 60) } }
        #expect(flight.arrived == EffortFlight.longAgo)
        #expect(fly(to: 1, 120) == 1)
        #expect(flight.arrived > 1 && flight.arrived < 2)
        #expect(fly(to: 1, 120) == 0)
        #expect(fly(to: 0.75, 60) == 0)
        #expect(flight.arrived == EffortFlight.longAgo)
        #expect(fly(to: 1, 120) == 1)
        // One that begins there is there already.
        var still = EffortFlight(at: 1)
        let comes = still.fly(to: 1, isHeld: false, for: 1.0 / 60)
        #expect(!comes && still.arrived == EffortFlight.longAgo)
    }

    /// The app compiles it only once it runs, so a mistake in it would only show there.
    @Test func theShaderCompiles() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/shaders/flight.metal")
        let source = try String(contentsOf: file, encoding: .utf8)
        // A computer that only builds may have no graphics chip.
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try device.makeLibrary(source: source, options: nil)
        #expect(Set(library.functionNames) == ["whole", "flight"])
    }
}
