import Foundation

/// Something that a message can begin with, after a slash.
public struct Command: Identifiable, Equatable, Sendable {
    public var name: String
    /// Other names for it.
    public var aliases: [String]
    /// What can come after it, such as `[name]`, or must, such as `<question>`.
    public var hint: String
    public var about: String
    /// Whether the app does it itself. The rest is sent to the agent as it was written.
    public var isOurs: Bool

    public var id: String { name }

    public init(_ name: String, aliases: [String] = [], hint: String = "", about: String = "", isOurs: Bool = false) {
        self.name = name
        self.aliases = aliases
        self.hint = hint
        self.about = about
        self.isOurs = isOurs
    }

    /// Whether it can't run without more words after it.
    public var needsMore: Bool { hint.hasPrefix("<") && !hint.hasPrefix("<optional") }
}

public enum Commands {
    /// What the app does itself for a conversation. A Personal Agent has no folder, and its models are set
    /// once in its mind: what is only for work in a folder is left out for it.
    public static func ours(isPersonal: Bool) -> [Command] {
        all.filter { !(isPersonal ? works : personal).contains($0.name) }.map { command in
            // A Working Agent keeps the old talk as a session. The Personal Agent keeps what it wrote down.
            guard command.name == "clear", isPersonal else { return command }
            var command = command
            command.about = "Start over with an empty mind. What it wrote down stays"
            return command
        }
    }

    private static let all: [Command] = [
        Command("clear", aliases: ["new", "reset"], about: "Start over with an empty mind. The old conversation stays in /resume", isOurs: true),
        Command("rename", aliases: ["title"], hint: "[name]", about: "Call this work something else", isOurs: true),
        Command("btw", hint: "<question>", about: "Ask something on the side, in a bubble of its own. The conversation won’t remember it", isOurs: true),
        Command("model", hint: "[name]", about: "Choose its model", isOurs: true),
        Command("effort", hint: "[low|medium|high|xhigh|max]", about: "Choose how much it thinks", isOurs: true),
        Command("permissions", aliases: ["allowed-tools"], about: "Choose what it may do without asking", isOurs: true),
        Command("plan", hint: "[what]", about: "Make a plan before it changes anything", isOurs: true),
        Command("resume", aliases: ["continue"], about: "Go on with a session from another app", isOurs: true),
        Command("rewind", aliases: ["checkpoint", "undo"], about: "Go back to before something you said", isOurs: true),
        Command("diff", about: "See what it changed in this conversation", isOurs: true),
        Command("files", about: "See the files in its folder", isOurs: true),
        Command("add-dir", hint: "[folder]", about: "Let it use one more folder", isOurs: true),
        Command("usage", aliases: ["cost", "stats"], about: "See how much of your plan is left, and what used it up", isOurs: true),
        Command("status", about: "See its model, its folders, and how far it may go", isOurs: true),
        Command("memory", about: "Read and change what it knows", isOurs: true),
        Command("copy", about: "Copy its last answer", isOurs: true),
        Command("theme", about: "Day or night", isOurs: true),
        Command("help", about: "See every command", isOurs: true),
    ]

    /// Those that only make sense for work in a folder.
    private static let works: Set<String> = ["rename", "model", "effort", "permissions", "plan", "resume", "rewind", "diff", "files", "add-dir", "status", "usage"]
    /// Those that only make sense for the Personal Agent.
    private static let personal: Set<String> = ["memory"]

    /// What most people reach for, best first. Whatever isn't here comes after, and a plugin's own after that.
    public static let useful = "clear compact resume rewind btw model effort plan permissions context usage files diff add-dir init review code-review branch rename memory mcp skills tasks copy export status"
        .split(separator: " ").map(String.init)

    /// What was typed after `/btw` and a space: from there on it is said on the side. Nil for anything else.
    public static func aside(_ typed: String) -> String? {
        guard let space = typed.firstIndex(where: \.isWhitespace), typed[..<space].lowercased() == "/btw" else { return nil }
        return String(typed[typed.index(after: space)...])
    }

    /// Whether what was typed so far is the beginning of a command: a slash, and no space yet.
    public static func opens(_ typed: String) -> Bool {
        typed.hasPrefix("/") && !typed.contains(where: \.isWhitespace)
    }

    /// The commands for what was typed, the best match first and then the most useful. The app's own come
    /// before an agent's of the same name.
    public static func list(ours: [Command], agents: [Command], typed: String) -> [Command] {
        let wanted = (typed.hasPrefix("/") ? String(typed.dropFirst()) : typed).lowercased()
        let taken = Set(ours.flatMap { [$0.name] + $0.aliases })
        let all = ours + agents.filter { !taken.contains($0.name) }
        func fit(_ command: Command) -> Int {
            if command.name.lowercased().hasPrefix(wanted) { return 0 }
            if command.aliases.contains(where: { $0.lowercased().hasPrefix(wanted) }) { return 1 }
            if command.name.lowercased().contains(wanted) { return 2 }
            return 9
        }
        func place(_ command: Command) -> Int {
            useful.firstIndex(of: command.name) ?? (command.name.contains(":") ? 999 : 99)
        }
        return all.enumerated()
            .filter { fit($0.element) < 9 }
            .sorted { one, other in
                let (a, b) = (fit(one.element), fit(other.element))
                if a != b { return a < b }
                let (c, d) = (place(one.element), place(other.element))
                return c != d ? c < d : one.offset < other.offset
            }
            .map(\.element)
    }

    /// The command that a message begins with, and what comes after it. nil for a message that isn't one.
    public static func parse(_ text: String) -> (name: String, more: String)? {
        guard text.hasPrefix("/") else { return nil }
        let rest = text.dropFirst()
        let name = rest.prefix { !$0.isWhitespace }
        guard !name.isEmpty else { return nil }
        return (String(name), rest.dropFirst(name.count).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The one of the app's own that a message asks for, by its name or another name of it.
    public static func ours(_ name: String, in ours: [Command]) -> Command? {
        ours.first { $0.name == name || $0.aliases.contains(name) }
    }

    /// An agent's own commands, as the server tells them.
    public static func agents(_ json: JSON) -> [Command] {
        json.array.compactMap { command in
            let name = command["name"].text
            guard !name.isEmpty else { return nil }
            return Command(
                name, aliases: command["aliases"].array.compactMap(\.string),
                hint: command["hint"].text, about: command["description"].text
            )
        }
    }
}
