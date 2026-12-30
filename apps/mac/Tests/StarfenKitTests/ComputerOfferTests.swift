import Foundation
import StarfenDemo
import StarfenKit
import Testing

@Suite struct ComputerOfferTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    private func size(_ cpus: Int, _ memory: Int, _ disk: Int = 40) -> ComputerSize { ComputerSize(cpus: cpus, memoryGB: memory, diskGB: disk) }

    /// What a server says about its machine, with a computer of so many cores and so much memory at most.
    private func machine(largest: ComputerSize, new: ComputerSize) -> JSON {
        ["computers": ["size": new.json, "smallest": size(1, 1).json, "largest": largest.json, "backups": ["on": true]]]
    }

    @Test func whatTheServerOffersIsRead() throws {
        let images: [JSON] = [
            ["id": "debian-desktop", "name": .string(demo.offer.system), "description": .string(demo.offer.about)],
            ["id": "debian", "name": "Another one", "description": ""],
        ]
        let offer = try #require(ComputerOffer(machine: machine(largest: size(10, 24, 2000), new: size(4, 4)), images: images))
        // The first image is what most people want, and the only one that is shown.
        #expect(offer.system == demo.offer.system && offer.about == demo.offer.about)
        #expect(offer.new == size(4, 4) && offer.smallest == size(1, 1) && offer.largest == size(10, 24, 2000))
        #expect(offer.new.json == ["cpus": 4, "memory_gb": 4, "disk_gb": 40])
        // A server that says nothing about sizes offers nothing, and one without images still offers its sizes.
        #expect(ComputerOffer(machine: ["computers": ["backups": ["on": true]]], images: images) == nil)
        #expect(ComputerOffer(machine: machine(largest: size(10, 24, 2000), new: size(4, 4)), images: [])?.system == "")
    }

    @Test func theSizesAtAGlanceFitTheComputer() {
        let large = demo.offer
        #expect(large.steps.map(\.size) == [size(2, 2), size(4, 4), size(6, 8)])
        #expect(large.steps.map(\.size.words) == ["2 cores · 2 GB", "4 cores · 4 GB", "6 cores · 8 GB"])
        // A small computer has no room for the largest: what is left of it is the same as the one before, and left out.
        let small = ComputerOffer(new: size(2, 2), smallest: size(1, 1), largest: size(2, 3, 2000))
        #expect(small.steps.map(\.size) == [size(2, 2), size(2, 3)])
        let least = ComputerOffer(new: size(1, 1), smallest: size(1, 1), largest: size(1, 1, 40))
        #expect(least.steps.map(\.size) == [size(1, 1)] && size(1, 1).words == "1 core · 1 GB")
    }

    @Test func aSizeIsOneOfThemOrTheUsersOwn() {
        let offer = demo.offer
        #expect(offer.step(of: offer.new)?.id == "standard")
        #expect(offer.step(of: size(6, 8))?.id == "large")
        // The same numbers with more room on the disk are the user's own.
        #expect(offer.step(of: size(4, 4, 80)) == nil)
        #expect(offer.step(of: size(3, 5)) == nil)
        #expect(offer.fit(size(64, 64, 9000)) == offer.largest && offer.fit(size(0, 0, 0)) == offer.smallest)
    }

    @Test func aDiskIsTwiceTheOneBeforeUpToTheLargest() {
        #expect(demo.offer.disks == [40, 80, 160, 320, 640, 1280, 2000])
        #expect(ComputerOffer(new: size(1, 1), smallest: size(1, 1), largest: size(1, 1, 40)).disks == [40])
    }

    @Test func theDiskOfOneThatIsThereOnlyGrows() {
        var computer = Computer(id: "computer_1", name: "Computer", cpus: 4, memoryGB: 4, diskGB: 160)
        let offer = demo.offer.from(computer.size)
        #expect(offer.disks == [160, 320, 640, 1280, 2000])
        // The sizes at a glance leave its disk as it is, so one of them is still what it has.
        #expect(offer.steps.map(\.size) == [size(2, 2, 160), size(4, 4, 160), size(6, 8, 160)])
        #expect(offer.step(of: computer.size)?.id == "standard" && demo.offer.step(of: computer.size) == nil)
        // One with the smallest disk can become all that a new one can.
        #expect(demo.offer.from(size(4, 4)) == demo.offer)
        computer.size = size(6, 8, 320)
        #expect((computer.cpus, computer.memoryGB, computer.diskGB) == (6, 8, 320))
    }

    @Test func thePlanOfTheCopiesIsReadAndTold() throws {
        let plan = try #require(CopyPlan(["on": true, "at": "03:00", "keep_days": 7]))
        #expect(plan == CopyPlan() && plan.minute == 180 && plan.at == "03:00")
        #expect(plan.json == ["on": true, "at": "03:00", "keep_days": 7])
        let late = CopyPlan(isOn: false, minute: 23 * 60 + 5, days: 10)
        #expect(late.at == "23:05" && late.json == ["on": false, "at": "23:05", "keep_days": 10])
        #expect(CopyPlan(late.json) == late)
        // What is kept now is among the choices, whatever it is.
        #expect(plan.choices == [3, 7, 14, 30, 90] && late.choices == [3, 7, 10, 14, 30, 90])
        for wrong: JSON in [["on": true, "at": "noon", "keep_days": 7], ["on": true, "at": "25:00", "keep_days": 7], ["on": true, "keep_days": 7], ["at": "03:00"]] {
            #expect(CopyPlan(wrong) == nil)
        }
    }
}
