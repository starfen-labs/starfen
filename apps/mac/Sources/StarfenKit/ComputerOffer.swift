import Foundation

/// How large a computer of the Personal Agent's own is: what it may use of the one that runs Starfen.
public struct ComputerSize: Sendable, Hashable {
    public var cpus: Int
    public var memoryGB: Int
    /// The most that its disk can hold. It takes only as much room as what is on it.
    public var diskGB: Int

    public init(cpus: Int, memoryGB: Int, diskGB: Int) {
        self.cpus = cpus
        self.memoryGB = memoryGB
        self.diskGB = diskGB
    }

    /// As a server tells a size. Nil if a part of it is missing.
    public init?(_ json: JSON) {
        guard let cpus = json["cpus"].int, let memory = json["memory_gb"].int, let disk = json["disk_gb"].int else { return nil }
        self.init(cpus: cpus, memoryGB: memory, diskGB: disk)
    }

    /// As a server takes it.
    public var json: JSON {
        ["cpus": .number(Double(cpus)), "memory_gb": .number(Double(memoryGB)), "disk_gb": .number(Double(diskGB))]
    }

    /// In a few words: “4 cores · 4 GB”.
    public var words: String { "\(cpus) core\(cpus == 1 ? "" : "s") · \(memoryGB) GB" }
}

/// What a computer of the Personal Agent's own can be where Starfen runs: what it begins with, what a new one gets, and
/// how small and how large one can be.
public struct ComputerOffer: Sendable, Equatable {
    /// What it begins with, and a line about that, in the server's words.
    public var system: String
    public var about: String
    /// What a new one gets, unless the user says otherwise.
    public var new: ComputerSize
    public var smallest: ComputerSize
    public var largest: ComputerSize

    public init(system: String = "", about: String = "", new: ComputerSize, smallest: ComputerSize, largest: ComputerSize) {
        self.system = system
        self.about = about
        self.new = new
        self.smallest = smallest
        self.largest = largest
    }

    /// From what a server says about its machine, and the images it has: the first is what most people want. Nil for
    /// a server that says nothing about sizes.
    public init?(machine: JSON, images: [JSON]) {
        let told = machine["computers"]
        guard let new = ComputerSize(told["size"]), let smallest = ComputerSize(told["smallest"]), let largest = ComputerSize(told["largest"]) else { return nil }
        self.init(system: images.first?["name"].text ?? "", about: images.first?["description"].text ?? "", new: new, smallest: smallest, largest: largest)
    }

    /// One of a few sizes to choose at a glance.
    public struct Step: Identifiable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let size: ComputerSize
    }

    /// Cores and GB of memory: a little, what most do well with, and room for heavy pages and programs.
    private static let wanted: [(id: String, title: String, cpus: Int, memoryGB: Int)] = [
        ("light", "Light", 2, 2), ("standard", "Standard", 4, 4), ("large", "Large", 6, 8),
    ]

    /// A few sizes to choose at a glance, each with the smallest disk. One that this computer has no room for is as
    /// large as it can be here, and left out if that is a size that is among them already.
    public var steps: [Step] {
        var steps: [Step] = []
        for one in Self.wanted {
            let size = fit(ComputerSize(cpus: one.cpus, memoryGB: one.memoryGB, diskGB: smallest.diskGB))
            if !steps.contains(where: { $0.size == size }) { steps.append(Step(id: one.id, title: one.title, size: size)) }
        }
        return steps
    }

    /// The step that a size is. One that is none of them is the user's own.
    public func step(of size: ComputerSize) -> Step? { steps.first { $0.size == size } }

    /// The size nearest to one that this computer has room for.
    public func fit(_ size: ComputerSize) -> ComputerSize {
        ComputerSize(
            cpus: min(max(size.cpus, smallest.cpus), max(smallest.cpus, largest.cpus)),
            memoryGB: min(max(size.memoryGB, smallest.memoryGB), max(smallest.memoryGB, largest.memoryGB)),
            diskGB: min(max(size.diskGB, smallest.diskGB), max(smallest.diskGB, largest.diskGB))
        )
    }

    /// What a disk can be chosen to hold: each twice the one before, and the largest.
    public var disks: [Int] {
        var all: [Int] = [], next = max(1, smallest.diskGB)
        while next < largest.diskGB {
            all.append(next)
            next *= 2
        }
        return all + [max(smallest.diskGB, largest.diskGB)]
    }
}

extension ComputerOffer {
    /// What one that is there already can become: its disk can only grow.
    public func from(_ size: ComputerSize) -> ComputerOffer {
        var offer = self
        offer.smallest.diskGB = max(smallest.diskGB, size.diskGB)
        return offer
    }
}

extension Computer {
    /// How large it is, or is once it starts again.
    public var size: ComputerSize {
        get { ComputerSize(cpus: cpus, memoryGB: memoryGB, diskGB: diskGB) }
        set { (cpus, memoryGB, diskGB) = (newValue.cpus, newValue.memoryGB, newValue.diskGB) }
    }
}

/// When all that Starfen copies is copied each night, and for how long the copies are kept.
public struct CopyPlan: Sendable, Hashable {
    public var isOn: Bool
    /// The minute of the day, where the user is.
    public var minute: Int
    public var days: Int

    public init(isOn: Bool = true, minute: Int = 180, days: Int = 7) {
        self.isOn = isOn
        self.minute = minute
        self.days = days
    }

    /// As a server tells it. Nil if a part of it is missing, or its time is none.
    public init?(_ json: JSON) {
        let time = json["at"].text.split(separator: ":").map { Int($0) }
        guard let isOn = json["on"].bool, let days = json["keep_days"].int, time.count == 2, let hour = time[0], let minute = time[1] else { return nil }
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        self.init(isOn: isOn, minute: hour * 60 + minute, days: days)
    }

    /// The time of day as a clock shows it: “03:00”.
    public var at: String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// As a server takes it.
    public var json: JSON { ["on": .bool(isOn), "at": .string(at), "keep_days": .number(Double(days))] }

    /// For how many days copies can be kept, to choose from: a few, and what is kept now.
    public var choices: [Int] { Set([3, 7, 14, 30, 90, days]).sorted() }
}
