import Foundation

/// What a server said last, kept on this Mac from one launch to the next. With it the window can show at once how things
/// were, as if the app had never been away, while the server is started or reached behind it.
public struct Recollection: Sendable, Equatable {
    /// An answer as it was, and the tag that the server knows it by.
    struct Answer: Sendable, Equatable {
        var tag: String?
        var body: JSON
        /// How many bytes came for it.
        var size = 0
    }

    /// Whose answers these are. A server with another home, or at another address, has others.
    public let whose: String
    var answers: [String: Answer]
    /// The piece of work that was open, for the user to go on where they were.
    public var open: String?
    /// How large the pictures are that the user gave, by their files: each has its room before it is here itself.
    public var pictures: [String: CGSize]

    init(whose: String, answers: [String: Answer], open: String? = nil, pictures: [String: CGSize] = [:]) {
        (self.whose, self.answers, self.open, self.pictures) = (whose, answers, open, pictures)
    }

    /// Without what the first look at a server needs, there is nothing to show.
    public var isWhole: Bool { answers[Self.machine] != nil && answers[Self.work] != nil }

    static let machine = "/v1/machine"
    /// The first page of what there is to do.
    static let work = StarfenClient.path("/v1/conversations", [("limit", "\(StarfenClient.page)")])
    /// The Personal Agent. While the calendar is looked at, the path has the days in it that it shows.
    private static let personal = "/v1/models/personal", usual = StarfenClient.path(personal, [("notifies", "true")])
    /// The other things that the first look asks for.
    private static let first = [machine, work, "/v1/models", "/v1/keys", "/v1/connections", "/v1/providers", "/v1/computers"]
    /// How many bytes came for all of it, at most: what is kept has to be read in a moment.
    static let room = 3_000_000

    /// What to keep of the answers that a client has, the one that was of use last at the end: what the first look needs,
    /// and then what was said last in some conversations, the first of them first.
    init(whose: String, of all: [(path: String, answer: Answers.Answer)], conversations: [String]) {
        var kept: [String: Answer] = [:], room = Self.room
        let answers = Dictionary(all.map { ($0.path, $0.answer) }, uniquingKeysWith: { $1 })
        if let (path, answer) = all.last(where: { $0.path.hasPrefix(Self.personal + "?") }) {
            kept[Self.usual] = Answer(tag: path == Self.usual ? answer.tag : nil, body: answer.body, size: answer.size)
        }
        let own = conversations.flatMap { id in
            let start = "/v1/conversations/\(id)"
            return answers.keys.filter { $0 == start || $0.hasPrefix(start + "/items?") && !$0.contains("after=") }.sorted()
        }
        for path in Self.first + own where kept[path] == nil {
            guard let answer = answers[path], answer.size <= room else { continue }
            room -= answer.size
            kept[path] = Answer(tag: answer.tag, body: answer.body, size: answer.size)
        }
        self.init(whose: whose, answers: kept)
    }

    // MARK: As it is shown

    /// How things were, but at rest: whoever worked or waited then may be done by now, and what they asked may be answered.
    /// What this changed has no tag, so the server is asked for all of it.
    public var atRest: Recollection {
        Recollection(whose: whose, answers: answers.mapValues { answer in
            let calm = Self.calm(answer.body)
            return calm == answer.body ? answer : Answer(tag: nil, body: calm, size: answer.size)
        }, open: open, pictures: pictures)
    }

    private static func calm(_ body: JSON) -> JSON {
        guard case .object(var all) = body else { return body }
        if case .array(let entries) = body["data"] { all["data"] = .array(entries.map(calm)) }
        if case .object(var agent) = body["agent"], let status = agent["status"]?.string {
            if status == "working" || status == "waiting" { agent["status"] = "idle" }
            for doing in ["response", "background"] where agent[doing] != nil { agent[doing] = .null }
            all["agent"] = .object(agent)
        }
        return .object(all)
    }

    // MARK: As a file

    public init?(data: Data) {
        guard let all = try? JSON(data: data), let whose = all["whose"].string else { return nil }
        let answers = all["answers"].object.mapValues { Answer(tag: $0["tag"].string, body: $0["body"], size: $0["size"].int ?? 0) }
        let pictures = all["pictures"].object.compactMapValues { size -> CGSize? in
            guard let width = size[0].double, let height = size[1].double, width > 0, height > 0 else { return nil }
            return CGSize(width: width, height: height)
        }
        self.init(whose: whose, answers: answers, open: all["open"].string, pictures: pictures)
    }

    public var data: Data {
        JSON.object([
            "whose": .string(whose), "open": open.map(JSON.string) ?? .null,
            "answers": .object(answers.mapValues { ["tag": $0.tag.map(JSON.string) ?? .null, "body": $0.body, "size": .number(Double($0.size))] }),
            "pictures": .object(pictures.mapValues { .array([.number($0.width), .number($0.height)]) }),
        ]).data
    }
}
