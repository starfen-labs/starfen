import Foundation
import StarfenDemo
import StarfenKit
import Testing

@Suite struct ComputerGlanceTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func theGlanceSaysWhoIsAtTheComputer() {
        var computer = demo.computer(at: .working)
        #expect(ComputerGlance(computer, isAtIt: true) == .using)
        // It stays on for a while after the agent is done there: that is when its user looks at what came of it.
        #expect(ComputerGlance(computer, isAtIt: false) == .idle)
        computer.turn = .user
        #expect(ComputerGlance(computer, isAtIt: true) == .yours)
    }

    @Test func betweenTwoStepsItHasNotLeftItsComputer() {
        let there = Step(type: "computer", about: "Look at the screen"), elsewhere = Step(type: "execute", about: demo.command)
        var isThere = ComputerGlance.stays(false, step: there, isBusy: true)
        #expect(isThere)
        // The step is over and the next one has not begun: the sign in the talk must not flicker.
        isThere = ComputerGlance.stays(isThere, step: nil, isBusy: true)
        #expect(isThere)
        // Another kind of step, and it is somewhere else.
        #expect(!ComputerGlance.stays(isThere, step: elsewhere, isBusy: true))
        // Its turn is over: whatever it thinks about next, it does not begin at its computer.
        isThere = ComputerGlance.stays(isThere, step: nil, isBusy: false)
        #expect(!isThere && !ComputerGlance.stays(isThere, step: nil, isBusy: true))
    }

    @Test func whatTheAgentAsksCountsMoreThanItsStep() {
        var computer = demo.computer(at: .handover)
        #expect(ComputerGlance(computer, isAtIt: true) == .asks && ComputerGlance(computer, isAtIt: false) == .asks)
        // Once the user is there, the pointer is theirs, whatever was asked.
        computer.turn = .user
        #expect(ComputerGlance(computer, isAtIt: false) == .yours)
    }

    @Test(arguments: [Computer.Power.off, .preparing, .starting, .stopping, .failed])
    func aComputerThatIsNotOnHasNothingToLookAt(power: Computer.Power) {
        var computer = demo.computer(at: .handover)
        computer.power = power
        #expect(ComputerGlance(computer, isAtIt: true) == nil)
        #expect(TurnKey(computer, isInSight: true) == nil)
    }

    @Test func itsWordsNameTheAgent() {
        let name = demo.scenario["agent.name"]
        for glance in ComputerGlance.allCases {
            let (words, told) = (glance.words(for: name), glance.told(for: name))
            #expect(!words.isEmpty && !told.isEmpty && words != told)
            // Only the agent's own doing is told by its name.
            #expect(words.contains(name) == (glance == .using || glance == .asks))
        }
    }

    @Test func nobodyTakesThePointerWithoutSeeingTheScreen() {
        var computer = demo.computer(at: .working)
        #expect(TurnKey(computer, isInSight: false) == .takeOver(opens: true))
        #expect(TurnKey(computer, isInSight: true) == .takeOver(opens: false))
        // Giving it back needs no look.
        computer.turn = .user
        #expect(TurnKey(computer, isInSight: false) == .giveBack && TurnKey(computer, isInSight: true) == .giveBack)
    }
}
