import Foundation
import Synchronization

/// The answers that a server gave last, each with the tag that the server knows it by. Who asks for one again sends
/// the tag along, and if it is still the same, that is all that comes back.
final class Answers: Sendable {
    struct Answer: Sendable {
        var tag: String
        var body: JSON
        /// How many bytes came for it.
        var size: Int
    }

    private struct Kept {
        var answers: [String: (answer: Answer, usedAt: Int)] = [:]
        var size = 0
        /// Counts what was asked, to tell which answer was of no use for the longest time.
        var turn = 0
    }

    private let kept = Mutex(Kept())
    /// How many answers are kept, and how many bytes came for all of them together.
    private let most: Int
    private let room: Int

    init(most: Int = 256, room: Int = 16 * 1024 * 1024) {
        self.most = most
        self.room = room
    }

    /// The last answer that a path gave.
    subscript(path: String) -> Answer? {
        kept.withLock { kept in
            kept.turn += 1
            kept.answers[path]?.usedAt = kept.turn
            return kept.answers[path]?.answer
        }
    }

    func keep(_ answer: Answer, of path: String) {
        kept.withLock { kept in
            kept.size -= kept.answers.removeValue(forKey: path)?.answer.size ?? 0
            // One that would push out most of the others isn't worth it.
            guard answer.size <= room / 4 else { return }
            kept.turn += 1
            kept.answers[path] = (answer, kept.turn)
            kept.size += answer.size
            while kept.answers.count > most || kept.size > room, let oldest = kept.answers.min(by: { $0.value.usedAt < $1.value.usedAt }) {
                kept.answers[oldest.key] = nil
                kept.size -= oldest.value.answer.size
            }
        }
    }

    var count: Int { kept.withLock { $0.answers.count } }

    /// All of them, for keeping some from one launch to the next. The one that was of use last stands at the end.
    var all: [(path: String, answer: Answer)] {
        kept.withLock { $0.answers.sorted { $0.value.usedAt < $1.value.usedAt }.map { ($0.key, $0.value.answer) } }
    }
}

/// The list that was read last, page after page. Its first page tells the version of the whole list, so as long as that
/// is the same, none of the others is asked for.
final class LastList: Sendable {
    private struct Whole {
        var path: String
        var version: String
        var entries: [JSON]
    }

    private let kept = Mutex<Whole?>(nil)
    private let long = Mutex(false)

    /// Whether the server gives long pages of short entries, for any of its lists. One that told a version of one does.
    var hasLongPages: Bool {
        get { long.withLock { $0 } }
        set { long.withLock { $0 = newValue } }
    }

    func entries(of path: String, at version: String) -> [JSON]? {
        kept.withLock { $0?.path == path && $0?.version == version ? $0?.entries : nil }
    }

    /// The version of a list that was read last, or of its first page if that was all of it that was asked for.
    func version(of path: String) -> String? { kept.withLock { $0?.path == path ? $0?.version : nil } }

    func keep(_ entries: [JSON], of path: String, at version: String) {
        kept.withLock { $0 = Whole(path: path, version: version, entries: entries) }
    }
}

/// The folders that were listed last. One is asked for again and again while it is looked at, and most times nothing in
/// it is new: whoever sends the tag of the list along hears only that.
final class LastFolders: Sendable {
    struct Listed: Sendable {
        var path: String
        var entries: [DavEntry]
        /// What the server knows the list by. An older one has no name for it: then all that it said tells it from another.
        var tag: String?
        var body: Data?
    }

    /// The one that was listed last stands at the end.
    private let kept = Mutex<[Listed]>([])
    private let most: Int
    /// How many files may be in all but the last one of them.
    private let room: Int

    init(most: Int = 24, room: Int = 20_000) { (self.most, self.room) = (most, room) }

    subscript(path: String) -> Listed? { kept.withLock { $0.last { $0.path == path } } }

    /// What is in a folder, by what the server said. If it says the same as the last time, that isn't read again.
    func entries(of path: String, in body: Data, tag: String?) -> [DavEntry] {
        if tag == nil, let last = self[path], last.body == body { return last.entries }
        // The folder itself is listed too.
        let own = path.hasSuffix("/") ? String(path.dropLast()) : path
        let entries = DavReader.entries(in: body).filter { $0.path != own && $0.path != own + "/" }
        kept.withLock { kept in
            kept.removeAll { $0.path == path }
            kept.append(Listed(path: path, entries: entries, tag: tag, body: tag == nil ? body : nil))
            while kept.count > 1, kept.count > most || kept.dropLast().reduce(0, { $0 + $1.entries.count }) > room { kept.removeFirst() }
        }
        return entries
    }
}
