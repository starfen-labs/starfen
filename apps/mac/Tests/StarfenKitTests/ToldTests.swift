import Observation
import StarfenKit
import Testing

/// Whoever looks again while it is told of a change has to see what it became.
@Suite struct ToldTests {
    private nonisolated final class Seen: @unchecked Sendable { var values: [Int] = [] }

    private func look(at told: Told<Int>, _ seen: Seen) {
        nonisolated(unsafe) let told = told
        withObservationTracking { _ = told.wrappedValue } onChange: { seen.values.append(told.wrappedValue) }
    }

    @Test func whatIsToldIsAlreadySo() {
        let told = Told(wrappedValue: 1), seen = Seen()
        look(at: told, seen)
        told.wrappedValue = 2
        #expect(seen.values == [2])
    }

    @Test func nobodyIsToldOfWhatStaysTheSame() {
        let told = Told(wrappedValue: 1), seen = Seen()
        look(at: told, seen)
        told.wrappedValue = 1
        #expect(seen.values.isEmpty)
        told.wrappedValue = 3
        #expect(seen.values == [3])
    }

    @Observable nonisolated final class Lamp: @unchecked Sendable {
        @ObservationIgnored private let _$observationRegistrar = Registrar()
        var light = 1
        var shade = [1]
    }

    @Test func whatAnObservableTellsIsAlreadySo() {
        let lamp = Lamp(), seen = Seen()
        withObservationTracking { _ = lamp.light } onChange: { seen.values.append(lamp.light) }
        lamp.shade = [2]
        #expect(seen.values.isEmpty)
        lamp.light = 1
        #expect(seen.values.isEmpty)
        lamp.light = 2
        #expect(seen.values == [2])
        withObservationTracking { _ = lamp.shade } onChange: { seen.values.append(lamp.shade.count) }
        lamp.shade.append(3)
        #expect(seen.values == [2, 2])
    }

    /// As SwiftUI does it at times: it looks again while it is told, and trusts that it is told of whatever comes after.
    @Test func whoeverLooksWhileItIsToldMissesNothing() {
        let lamp = Lamp(), seen = Seen()
        withObservationTracking { _ = lamp.light } onChange: {
            withObservationTracking { seen.values.append(lamp.light) } onChange: { seen.values.append(-lamp.light) }
        }
        lamp.light = 2
        #expect(seen.values == [2])
        lamp.light = 3
        #expect(seen.values == [2, -3])
    }

    @Test func whoeverOnlyReadsHowItIsIsNotTold() {
        let told = Told(wrappedValue: 1), seen = Seen()
        nonisolated(unsafe) let read = told
        withObservationTracking { _ = read.projectedValue } onChange: { seen.values.append(0) }
        told.wrappedValue = 2
        #expect(seen.values.isEmpty)
        #expect(told.projectedValue == 2)
    }
}
