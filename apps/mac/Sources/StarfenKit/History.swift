import Foundation

/// A line of the history: work that the user archived, or what they had with an agent in another app.
public enum PastWork: Identifiable, Sendable, Equatable {
    case work(Work), session(PastSession)

    public var id: String {
        switch self {
        case .work(let work): work.id
        case .session(let session): session.id
        }
    }

    public var title: String {
        switch self {
        case .work(let work): work.title
        case .session(let session): session.title
        }
    }

    public var agent: String {
        switch self {
        case .work(let work): work.agent
        case .session(let session): session.agent
        }
    }

    /// Empty for one that Starfen made.
    public var folder: String {
        switch self {
        case .work(let work): work.project
        case .session(let session): session.folder
        }
    }

    public var at: Date {
        switch self {
        case .work(let work): work.latest
        case .session(let session): session.at
        }
    }

    /// Whether it is Starfen's to delete. What is another app's stays there.
    public var isOurs: Bool { if case .work(let work) = self { work.elsewhere == nil } else { false } }
}

extension World {
    /// All that isn't in the list, the latest first. Each word that the user looks for is in its name, its folder or its agent's name.
    public func history(_ archived: [String], words: String = "") -> [PastWork] {
        let away = Set(archived), words = words.split(whereSeparator: \.isWhitespace)
        let all = outlines { away.contains($0.id) }.map(PastWork.work) + sessions.map(PastWork.session)
        return all.filter { one in
            let about = [one.title, one.folder.isEmpty ? WorkFolders.temporary : one.folder, agent(one.agent)?.name ?? one.agent].joined(separator: "\n")
            return words.allSatisfy { about.localizedStandardContains($0) }
        }.sorted { $0.at > $1.at }
    }
}

/// What the user is asked before work is deleted for good, or stopped to be archived. Only a button is an answer.
public struct WorkAsk: Sendable, Equatable {
    public enum Act: Sendable { case archive, delete }

    public let act: Act
    public let works: [String]
    public let title: String, note: String

    /// Nil if there is nothing to do it to, or nothing to ask: what rests is archived without a word.
    public init?(_ act: Act, _ works: [Work]) {
        let busy = works.count(where: \.isBack), own = works.count(where: \.project.isEmpty)
        guard let first = works.first, act == .delete || busy > 0 else { return nil }
        (self.act, self.works) = (act, works.map(\.id))
        let isOne = works.count == 1, waits = first.state.need != nil
        switch act {
        case .archive:
            title = isOne ? "Stop “\(first.title)” and archive it?" : "Stop and archive all \(works.count)?"
            note = isOne ? waits ? "It’s waiting for you." : "It’s still working." : "\(busy) of them \(busy == 1 ? "isn’t" : "aren’t") done yet."
        case .delete:
            title = isOne ? "Delete “\(first.title)” for good?" : "Delete all \(works.count) for good?"
            let stops = busy == 0 ? "" : isOne ? "It isn’t done yet, and stops now.\n" : "\(busy) of them \(busy == 1 ? "isn’t done yet, and stops" : "aren’t done yet, and stop") now.\n"
            let files = own == works.count ? isOne ? "Its temporary folder goes to the Trash." : "Their temporary folders go to the Trash."
                : own > 0 ? "Temporary folders go to the Trash, and all your other files stay." : Set(works.map(\.project)).count == 1 ? "Your files in \(first.project) stay." : "Your files stay."
            note = "\(stops)You can’t get the conversation\(isOne ? "" : "s") back.\n\(files)"
        }
    }
}
