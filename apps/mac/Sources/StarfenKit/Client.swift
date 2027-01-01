import Foundation

/// Talks to a Starfen server: every route by its name, over whatever gets there.
public struct StarfenClient: Sendable {
    public var transport: Transport
    /// What a request carries to say who asks. The owner socket takes nothing: who can open it is the owner.
    public var signs: (@Sendable (_ method: String, _ path: String) -> [String: String])?
    /// What was asked for last, so that looking again whether something is new costs next to nothing.
    private let answers = Answers()
    /// How the server speaks, as its last answer said it. Nil until one said so.
    public var speaking: Speaking? { heard.speaking }
    private let heard = Heard()
    private var lists = LastList()
    private let folders = LastFolders()
    /// What was said when the app was last open. A client that has it asks nobody, and knows nothing else.
    private var past: Recollection?

    public init(transport: Transport, signs: (@Sendable (_ method: String, _ path: String) -> [String: String])? = nil) {
        self.transport = transport
        self.signs = signs
    }

    /// A client that sends a script's key with every request.
    public init(transport: Transport, key: String) {
        self.init(transport: transport) { _, _ in ["Authorization": "Bearer \(key)"] }
    }

    /// A client that is a device: every request carries a new proof that it has the device's key pair.
    /// Without a key it can only ask to be let in.
    public init(transport: SocketTransport, device: DeviceKey, key: String? = nil) {
        let origin = transport.origin
        self.init(transport: transport) { method, path in
            // A proof names where the request goes, without what is asked after the question mark.
            let place = origin + (path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? path)
            guard let proof = try? device.proof(method: method, url: place, key: key) else { return [:] }
            var headers = ["DPoP": proof]
            if let key { headers["Authorization"] = "DPoP \(key)" }
            return headers
        }
    }

    // MARK: Requests

    /// The languages that the user reads on this Mac, the first one the best: the Personal Agent greets them in that.
    public static let languages = accepting(Locale.preferredLanguages)

    public static func accepting(_ all: [String]) -> String {
        all.prefix(4).enumerated().map { $0 == 0 ? $1 : "\($1);q=0.\(10 - $0)" }.joined(separator: ", ")
    }

    private func wire(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]) -> WireRequest {
        var all = signs?(method, path) ?? [:]
        all["Accept-Language"] = StarfenClient.languages
        all.merge(headers) { _, new in new }
        return WireRequest(method, path, headers: all, body: body)
    }

    /// Sends a request, and gives back the bytes of a good answer. Any other answer is thrown as what the server said.
    public func raw(_ method: String, _ path: String, body: Data? = nil, headers: [String: String] = [:]) async throws -> WireResponse {
        let response = try await transport.send(wire(method, path, body: body, headers: headers))
        heard.note(response.headers)
        guard response.isOK else { throw StarfenClient.refusal(response.status, response.body) }
        return response
    }

    @discardableResult
    public func call(_ method: String, _ path: String, _ body: JSON? = nil) async throws -> JSON {
        StarfenClient.read(try await raw(method, path, body: body?.data))
    }

    /// What a path has right now. If that is what it had the last time, the very same comes back, read already.
    public func get(_ path: String) async throws -> JSON {
        if let past {
            guard let answer = past.answers[path] else { throw NoTransport.nobody }
            return answer.body
        }
        let before = answers[path]
        let response = try await transport.send(wire("GET", path, headers: before.map { ["If-None-Match": $0.tag] } ?? [:]))
        heard.note(response.headers)
        if response.status == 304, let before { return before.body }
        guard response.isOK else { throw StarfenClient.refusal(response.status, response.body) }
        let body = StarfenClient.read(response)
        if let tag = response.headers["etag"] { answers.keep(Answers.Answer(tag: tag, body: body, size: response.body.count), of: path) }
        return body
    }

    // MARK: From one launch to the next

    /// What to keep of all that was asked for, for the server that is named. Some conversations matter more than others.
    public func recollection(of whose: String, conversations: [String]) -> Recollection {
        Recollection(whose: whose, of: answers.all, conversations: conversations)
    }

    /// The same client, but one that only knows how things were. Nothing it is asked to do gets anywhere.
    public func remembering(_ past: Recollection) -> StarfenClient {
        var client = self
        client.transport = NoTransport()
        client.past = past.atRest
        client.lists = LastList()
        return client
    }

    /// Begins with what was said last. Of what is still so, the server then only says that it is.
    public func begin(with past: Recollection) {
        for (path, answer) in past.answers {
            if let tag = answer.tag { answers.keep(Answers.Answer(tag: tag, body: answer.body, size: answer.size), of: path) }
        }
    }

    private static func read(_ response: WireResponse) -> JSON {
        response.body.isEmpty ? .null : ((try? JSON(data: response.body)) ?? .null)
    }

    /// The server's own words for why it refused, as an error.
    public static func refusal(_ status: Int, _ body: Data) -> WireError { WireError.refusal(status, body) }

    /// A path with what is asked after the question mark, each part encoded.
    public static func path(_ path: String, _ query: [(String, String?)] = []) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let parts = query.compactMap { name, value in
            value.map { "\(name)=\($0.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
        }
        return parts.isEmpty ? path : "\(path)?\(parts.joined(separator: "&"))"
    }

    /// A path of files, with each of its parts encoded.
    public static func encoded(_ path: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
            .joined(separator: "/")
    }

    /// Everything of a list that comes in pages, up to a number of entries, or what follows the `first` ones that were just
    /// read. A server that tells versions gives as many short ones on a page as it is asked for: all but the first page at once.
    public func list(_ path: String, _ query: [(String, String?)] = [], most: Int = 200, isShort: Bool = false, after first: [JSON] = []) async throws -> [JSON] {
        let whole = StarfenClient.path(path, query + [("most", "\(most)")])
        var version = first.isEmpty ? nil : lists.version(of: StarfenClient.path(path, query + [("most", "\(first.count)")]))
        var all = first
        var after = first.last?["id"].string
        while all.count < most {
            let limit = after != nil && isShort && lists.hasLongPages ? max(StarfenClient.page, most - all.count) : StarfenClient.page
            let page: JSON
            do {
                page = try await get(StarfenClient.path(path, query + [("limit", "\(limit)"), ("after", after)]))
            } catch WireError.refused(400, _, _) where limit > StarfenClient.page {
                // By now it is an older server.
                lists.hasLongPages = false
                continue
            }
            // A page may tell the version of all of them. If that was read already, the others are as they were.
            let told = page["version"].string
            if told != nil { lists.hasLongPages = true }
            if after == nil {
                version = told
                if let told, let known = lists.entries(of: whole, at: told) { return known }
            }
            // Pages of two versions aren't one list, so whoever asks next reads them again.
            if told != version { version = nil }
            all += page["data"].array
            // A page that brings nothing is the end, whatever it says of more: else a list could be asked for without end.
            guard page["has_more"].bool == true, !page["data"].array.isEmpty, let last = page["last_id"].string, last != after else { break }
            after = last
        }
        if let version { lists.keep(all, of: whole, at: version) }
        return all
    }

    // MARK: Agents and this computer

    /// The agents that are installed and switched on, the Personal Agent among them.
    public func models() async throws -> [JSON] { try await get("/v1/models")["data"].array }

    public func model(_ agent: String, models: Bool = false, workspace: String? = nil) async throws -> JSON {
        try await get(StarfenClient.path("/v1/models/\(agent)", [("include", models ? "models" : nil), ("workspace", workspace)]))
    }

    /// How much of the user's plan an agent has used up. No conversation is needed for that, nor is one woken.
    public func quota(of agent: String) async throws -> JSON {
        try await get(StarfenClient.path("/v1/models/\(agent)", [("include", "quota")]))["quota"]
    }

    public func machine() async throws -> JSON { try await get("/v1/machine") }

    /// Changes what is named, and leaves the rest. A null puts a value back to what it is by itself.
    public func setMachine(_ patch: JSON) async throws -> JSON { try await call("POST", "/v1/machine", patch) }

    /// The folders that conversations got from Starfen, the one that was used last first. Each goes by its conversation.
    public func ownFolders() async throws -> [JSON] { try await list("/v1/workspaces", most: 1_000) }
    public func keepOwnFolder(of work: String, _ isKept: Bool) async throws { try await call("POST", "/v1/workspaces/\(work)", ["kept": .bool(isKept)]) }
    public func throwAwayOwnFolder(of work: String) async throws { try await call("DELETE", "/v1/workspaces/\(work)") }
    public func bringBackOwnFolder(of work: String) async throws { try await call("POST", "/v1/workspaces/\(work)/restore") }

    /// The Personal Agent. `notifies` tells the server that this client shows what it says. With some time to
    /// come, each of its plans tells when it comes in that.
    public func personal(notifies: Bool = false, in time: DateInterval? = nil) async throws -> JSON {
        let second = { (moment: Date?) in moment.map { String(Int($0.timeIntervalSince1970)) } }
        return try await get(StarfenClient.path("/v1/models/personal", [("notifies", notifies ? "true" : nil), ("from", second(time?.start)), ("to", second(time?.end))]))
    }

    public func setPersonal(_ patch: JSON) async throws -> JSON { try await call("POST", "/v1/models/personal", patch) }

    /// Whether the user and the Personal Agent met. With `begins`, this app introduces them, so the agent waits with its
    /// greeting. With `agents`, also which ones there are, and what each knows about the user.
    public func introduction(begins: Bool = false, agents: Bool = false) async throws -> JSON {
        try await get(StarfenClient.path("/v1/introduction", [("begins", begins ? "true" : nil), ("include", agents ? "agents" : nil)]))
    }

    /// Has the Personal Agent read what the user allows, and tells what it finds out while it does.
    public func getToKnow(_ sources: [String]) -> AsyncThrowingStream<ServerEvent, Error> {
        transport.events(wire("POST", "/v1/introduction", body: JSON.object(["sources": .array(sources.map(JSON.string))]).data))
    }

    /// Tells it what is right about the user. With nothing at all, the two begin as strangers.
    public func introduce(_ lines: [Introduction.Line]) async throws {
        let lines = lines.map { JSON.object(["about": .string(($0.about == .also ? .you : $0.about).rawValue), "text": .string($0.text)]) }
        try await call("PUT", "/v1/introduction", ["lines": .array(lines)])
    }

    /// What the user's apps remember at the server for each other: the version of each, by its name there.
    public func states() async throws -> [String: Int] {
        let all = try await list("/v1/states")
        return all.reduce(into: [:]) { known, state in known[state["id"].text] = state["version"].int }
    }

    public func state(_ name: String) async throws -> JSON { try await get("/v1/states/\(StarfenClient.encoded(name))") }

    /// Leaves something there for the user's other devices. With a `version`, only if it is still at that one, where 0 is none.
    @discardableResult
    public func setState(_ name: String, _ value: JSON, version: Int? = nil) async throws -> JSON {
        var body: [String: JSON] = ["value": value]
        if let version { body["version"] = .number(Double(version)) }
        return try await call("PUT", "/v1/states/\(StarfenClient.encoded(name))", .object(body))
    }

    public func connections() async throws -> [JSON] { try await get("/v1/connections")["data"].array }

    // MARK: Where the Personal Agent's models come from

    /// All of them under `data`, and under `problem` why the user couldn't sign in to a new account the last time.
    public func providers() async throws -> JSON { try await get("/v1/providers") }

    /// Adds an address. It has to answer with the models that it has.
    public func addProvider(_ new: NewProvider) async throws -> JSON { try await call("POST", "/v1/providers", new.body) }

    /// Calls it something else. Without a name, it's as at first again.
    public func renameProvider(_ id: String, to name: String) async throws { try await call("PATCH", "/v1/providers/\(id)", ["name": .string(name)]) }

    /// Forgets an address with its key, or signs out of an account. False if OpenAI couldn't be told of that.
    public func removeProvider(_ id: String) async throws -> Bool { try await call("DELETE", "/v1/providers/\(id)")["revoked"].bool != false }

    /// The page where the user signs in to an account that is there, or to another one. It sends them back to a `port` of their own Mac.
    public func signIn(to provider: String?, port: UInt16) async throws -> URL {
        let told = try await call("POST", "/v1/providers/\(provider ?? "chatgpt")/sign-in", ["another": .bool(provider == nil), "port": .number(Double(port))])
        guard let page = told["url"].string.flatMap(URL.init), page.scheme == "https" || page.host == "127.0.0.1" else { throw WireError.cutOff }
        return page
    }

    /// Hands over what the browser came back with. Whether that went well, the list of the providers says.
    public func signedIn(_ path: String) async throws {
        let response = try await transport.send(wire("GET", path))
        guard response.isOK || response.status == 303 else { throw StarfenClient.refusal(response.status, response.body) }
    }

    // MARK: What the Personal Agent knows how to do

    /// Its skills by name, and those that were put away, the newest first.
    public func skills() async throws -> (known: [Skill], away: [Skill]) {
        async let known = list("/v1/skills", most: 1_000)
        async let away = list("/v1/skills", [("put_away", "true")], most: 1_000)
        return (try await known.map(Skill.init).sorted(by: Skill.byName), try await away.map(Skill.init))
    }

    public func skill(_ id: String) async throws -> Skill.Page {
        let told = try await get("/v1/skills/\(StarfenClient.encoded(id))")
        return Skill.Page(text: told["text"].text, files: told["files"].array.compactMap(\.string), path: told["path"].text)
    }

    public func addSkill(_ folder: SkillFolder) async throws -> Skill {
        Skill(try await send("/v1/skills", folder.files.map { ("files[]", $0.path, $0.data) }))
    }

    /// Puts a skill away, or brings one back. It is called something else after that.
    public func putSkill(_ id: String, away isAway: Bool) async throws -> Skill {
        Skill(try await call("POST", "/v1/skills/\(StarfenClient.encoded(id))", ["put_away": .bool(isAway)]))
    }

    /// Deletes one that was put away, for good.
    public func deleteSkill(_ id: String) async throws { try await call("DELETE", "/v1/skills/\(StarfenClient.encoded(id))") }

    /// Forgets a service, and all that was decided about it.
    public func removeConnection(_ id: String) async throws { try await call("DELETE", "/v1/connections/\(id)") }

    // MARK: Work

    /// How many of a list come at once, and how much work is read in all.
    public static let page = 100
    public static let mostWork = 1000

    /// The user's conversations, the last one first. Whoever has just read the `first` of them only asks for the rest.
    public func conversations(most: Int = mostWork, after first: [JSON] = []) async throws -> [JSON] {
        try await list("/v1/conversations", most: most, isShort: true, after: first)
    }

    /// The sessions that people have open with agents outside of Starfen, in whatever app. Each looks like
    /// a conversation, and is read like one.
    public func sessions() async throws -> [JSON] { try await get("/v1/sessions")["data"].array }

    /// Whether an ID is of one of those sessions.
    static func isSession(_ id: String) -> Bool { id.hasPrefix("sess_") }

    /// Where a conversation is read, or one of those sessions.
    private static func place(_ id: String) -> String { (isSession(id) ? "/v1/sessions/" : "/v1/conversations/") + id }

    public func conversation(_ id: String, quota: Bool = false) async throws -> JSON {
        try await get(StarfenClient.path(StarfenClient.place(id), [("include", quota ? "agent.quota" : nil)]))
    }

    /// What agents' calls gave back is most of what their work weighs, and nothing here shows it. So it stays there.
    private static let light: (String, String?) = ("omit", "output")

    /// One page of a conversation's items, the newest first: its newest ones, or those before `item`.
    public func page(_ conversation: String, before item: String? = nil, size: Int = Pages.size) async throws -> (items: [JSON], hasMore: Bool) {
        let page = try await get(StarfenClient.path(StarfenClient.place(conversation) + "/items", [("limit", "\(size)"), StarfenClient.light, ("after", item)]))
        return (page["data"].array, page["has_more"].bool == true)
    }

    /// The page before `item`, for whoever reads further back. A list that no longer has `item` went on since, as a
    /// long session does: nothing of it comes before that, and asking again would be refused again.
    public func earlier(_ conversation: String, before item: String) async throws -> (items: [JSON], hasMore: Bool) {
        do {
            return try await page(conversation, before: item)
        } catch WireError.refused(400, "", _) {
            // Of what is asked here, only the item is refused without a code: any other refusal is tried again.
            return ([], false)
        }
    }

    /// The newest of a conversation's items, the newest first: one page,
    /// or as far back as it takes to reach what was read before.
    public func newest(_ conversation: String, toMeet kept: Pages = Pages()) async throws -> (items: [JSON], hasMore: Bool) {
        var fresh: [JSON] = []
        var hasMore = false
        var after: String?
        var size = Pages.size
        while true {
            let page = try await page(conversation, before: after, size: size)
            fresh += page.items
            hasMore = page.hasMore
            if kept.isMet(by: fresh) { break }
            // A page that brings nothing is the end, whatever it says of more: else a list could be asked for without end.
            guard hasMore, let last = page.items.last?["id"].string, last != after else { break }
            // So far back, and what was read before isn't there: the list is another one now.
            if fresh.count >= kept.items.count + 10 * Pages.size { break }
            after = last
            // Much that is new is caught up with by the biggest pages there are.
            size = 100
        }
        return (fresh, hasMore)
    }

    /// A conversation's items in the order they happened: its newest page. With what was read before,
    /// that is brought up to date, and what the reader went back to stays.
    public func latest(_ conversation: String, onto kept: Pages = Pages()) async throws -> Pages {
        let fresh = try await newest(conversation, toMeet: kept)
        return kept.joined(with: fresh.items, hasMore: fresh.hasMore)
    }

    /// What a turn did before `item`, the first of what was read: its calls, back to where the user last spoke.
    /// It is read by the biggest pages there are. Of a turn of more than `most` items, it is the latest part.
    public func turn(_ conversation: String, before item: String, most: Int = 1_000) async throws -> Turn {
        var found: [JSON] = []
        var after = item
        var read = 0
        while read < most {
            let page = try await page(conversation, before: after, size: 100)
            read += page.items.count
            if let said = page.items.firstIndex(where: Turn.isSaid) {
                found += page.items[...said].filter { Turn.isSaid($0) || Turn.isCall($0) }
                break
            }
            found += page.items.filter(Turn.isCall)
            guard page.hasMore, let last = page.items.last?["id"].string, last != after else { break }
            after = last
        }
        return Turn(from: item, items: found.reversed())
    }

    public func setConversation(_ id: String, metadata: [String: String]) async throws -> JSON {
        try await call("POST", "/v1/conversations/\(id)", ["metadata": .object(metadata.mapValues(JSON.string))])
    }

    public func newConversation(metadata: [String: String]) async throws -> JSON {
        try await call("POST", "/v1/conversations", ["metadata": .object(metadata.mapValues(JSON.string))])
    }

    public func deleteConversation(_ id: String) async throws {
        try await call("DELETE", "/v1/conversations/\(id)")
    }

    /// Goes back to before the user said something. The files stay as they are.
    public func goBack(_ conversation: String, to item: String) async throws -> JSON {
        try await call("DELETE", "/v1/conversations/\(conversation)/items/\(item)")
    }

    /// The files an agent changed since the user said something, and putting them back.
    public func changes(_ conversation: String, since item: String) async throws -> [String] {
        try await get("/v1/conversations/\(conversation)/items/\(item)/changes")["files"].array.compactMap(\.string)
    }

    public func putBack(_ conversation: String, since item: String) async throws -> [String] {
        try await call("DELETE", "/v1/conversations/\(conversation)/items/\(item)/changes")["files"].array.compactMap(\.string)
    }

    /// Something in the background, with what it wrote or did so far as its agent tells that.
    public func background(_ task: String, of conversation: String) async throws -> JSON {
        try await get("\(StarfenClient.place(conversation))/background/\(task)")
    }

    public func stopTask(_ task: String, of conversation: String) async throws {
        try await call("DELETE", "\(StarfenClient.place(conversation))/background/\(task)")
    }

    /// Gives an agent something to do or an answer. The turn goes on by itself, and the answer comes at once.
    /// `functions` is what this app does itself if the agent calls it. Only the Personal Agent takes any.
    public func respond(agent: String, conversation: String?, input: JSON, metadata: [String: String] = [:], effort: String? = nil, functions: [ClientFunction] = []) async throws -> JSON {
        var body: [String: JSON] = [
            "model": .string(agent), "input": input, "background": true,
            // The first says that this client can show a question with its choices.
            "tools": .array([["type": "function", "name": "ask_user"]] + functions.map(\.tool)),
        ]
        if let conversation { body["conversation"] = .string(conversation) }
        if !metadata.isEmpty { body["metadata"] = .object(metadata.mapValues(JSON.string)) }
        if let effort { body["reasoning"] = ["effort": .string(effort)] }
        return try await call("POST", "/v1/responses", .object(body))
    }

    public func response(_ id: String) async throws -> JSON { try await get(StarfenClient.path("/v1/responses/\(id)", [StarfenClient.light])) }

    /// A response's events from its start, or from after one of them, and on as long as it goes.
    public func follow(_ response: String, after: Int? = nil) -> AsyncThrowingStream<ServerEvent, Error> {
        let path = StarfenClient.path("/v1/responses/\(response)", [("stream", "true"), StarfenClient.light, ("starting_after", after.map(String.init))])
        return transport.events(wire("GET", path))
    }

    @discardableResult
    public func cancel(_ response: String) async throws -> JSON {
        try await call("POST", "/v1/responses/\(response)/cancel")
    }

    public func search(_ query: String, limit: Int = 20) async throws -> [JSON] {
        try await get(StarfenClient.path("/v1/search", [("query", query), ("limit", "\(limit)")]))["data"].array
    }

    // MARK: Keys and devices

    public func keys() async throws -> [JSON] { try await get("/v1/keys")["data"].array }

    public func removeKey(_ id: String) async throws { try await call("DELETE", "/v1/keys/\(id)") }

    /// A code for a new device, good for five minutes. `address` is where that device is to come in, of the addresses
    /// that the machine tells. Without one, the server takes the one that reaches furthest.
    public func invite(scopes: [String]?, address: String? = nil) async throws -> JSON {
        var asked: [String: JSON] = [:]
        if let scopes { asked["scopes"] = .array(scopes.map(JSON.string)) }
        if let address { asked["address"] = .string(address) }
        return try await call("POST", "/v1/pairings", .object(asked))
    }

    /// A link that lets a browser on the server's own computer in, good for a minute. Only the owner gets one.
    public func linkHere() async throws -> String { try await call("POST", "/v1/pairings", ["trusted": true])["link"].text }

    /// The pairing as it is, or as it becomes within some seconds.
    public func pairing(_ id: String, wait: Int? = nil) async throws -> JSON {
        try await get(StarfenClient.path("/v1/pairings/\(id)", [("wait", wait.map(String.init))]))
    }

    /// As a device that wants in: sends the code, and gets a number to compare and a claim to ask with.
    public func claim(code: String, name: String, platform: String) async throws -> JSON {
        try await call("POST", "/v1/pairings/claim", ["code": .string(code), "name": .string(name), "platform": .string(platform)])
    }

    /// The key of a claim, once the owner said yes. nil as long as they didn't.
    /// With `wait`, the server holds its answer back for up to that many seconds, so that few requests are enough.
    public func key(for claim: String, wait: Int? = nil) async throws -> JSON? {
        let path = StarfenClient.path("/v1/pairings/claim/key", [("wait", wait.map(String.init))])
        let response = try await raw("POST", path, body: JSON.object(["claim": .string(claim)]).data)
        guard response.status != 202 else { return nil }
        return try? JSON(data: response.body)
    }

    public func approvePairing(_ id: String) async throws { try await call("POST", "/v1/pairings/\(id)/approve") }
    public func denyPairing(_ id: String) async throws { try await call("DELETE", "/v1/pairings/\(id)") }

    // MARK: Files

    /// What a folder holds, as `/shared/trip` or `/host/Users/mia`.
    public func folder(_ path: String) async throws -> [DavEntry] {
        let before = folders[path]
        var headers = ["Depth": "1"]
        headers["If-None-Match"] = before?.tag
        let response = try await transport.send(wire("PROPFIND", StarfenClient.encoded(path), headers: headers))
        // Of a folder, that is how the server says that nothing in it changed.
        if response.status == 412, let before { return before.entries }
        guard response.isOK else { throw StarfenClient.refusal(response.status, response.body) }
        return folders.entries(of: path, in: response.body, tag: response.headers["etag"])
    }

    /// The same as the app shows it: folders first, and with each file its size and how long ago it was changed.
    public func files(in path: String, clock: Clock) async throws -> [FileEntry] {
        Live.entries(try await folder(path), clock: clock)
    }

    public func file(_ path: String) async throws -> Data {
        try await raw("GET", StarfenClient.encoded(path)).body
    }

    /// The beginning of a file, up to a number of bytes: all of it, if it is no bigger.
    public func file(_ path: String, most: Int) async throws -> Data {
        try await raw("GET", StarfenClient.encoded(path), headers: ["Range": "bytes=0-\(max(1, most) - 1)"]).body
    }

    /// Makes a file where there is none yet. False if there is one: nothing takes the place of what is there.
    public func add(_ data: Data, at path: String) async throws -> Bool {
        do {
            _ = try await raw("PUT", StarfenClient.encoded(path), body: data, headers: ["Content-Type": "application/octet-stream", "If-None-Match": "*"])
            return true
        } catch WireError.refused(412, _, _) {
            return false
        }
    }

    /// Whether things can be put into a folder and changed there. The rest of the computer is only to look at.
    public func mayChange(in folder: String) async throws -> Bool {
        let answer = try await raw("OPTIONS", StarfenClient.encoded(folder + "/new"))
        return answer.headers["allow"]?.contains("PUT") ?? false
    }

    /// Makes a folder. False if something is called that already.
    public func makeFolder(_ path: String) async throws -> Bool {
        do {
            _ = try await raw("MKCOL", StarfenClient.encoded(path))
            return true
        } catch WireError.refused(405, _, _) {
            return false
        }
    }

    /// Gives a file or a folder another name or place. False if something is there already: that stays.
    public func move(_ path: String, to place: String) async throws -> Bool {
        do {
            _ = try await raw("MOVE", StarfenClient.encoded(path), headers: ["Destination": StarfenClient.encoded(place), "Overwrite": "F"])
            return true
        } catch WireError.refused(412, _, _) {
            return false
        }
    }

    /// Takes away a file, or a folder with nothing in it.
    public func remove(_ path: String) async throws { _ = try await raw("DELETE", StarfenClient.encoded(path)) }

    /// An address that shows a file to anyone who has it, until the server stops or a key is removed.
    public func link(to file: String) async throws -> String {
        try await call("POST", "/v1/links", ["file": .string(file)])["url"].text
    }

    /// Gives the server a file to keep, for an agent to read. The answer has its ID and where it is.
    public func upload(_ data: Data, name: String) async throws -> JSON {
        try await send("/v1/files", [("purpose", nil, Data("user_data".utf8)), ("file", name, data)])
    }

    /// Sends a form: each field with its name, what the file is called if it is one, and what is in it.
    private func send(_ path: String, _ fields: [(name: String, file: String?, data: Data)]) async throws -> JSON {
        let edge = "starfen-\(UUID().uuidString)"
        var body = Data()
        for field in fields {
            // What a name can't have in there is written as something close to it.
            let file = field.file?.replacingOccurrences(of: "\"", with: "'").components(separatedBy: .newlines).joined(separator: " ")
            let about = file.map { "; filename=\"\($0)\"\r\nContent-Type: application/octet-stream" } ?? ""
            body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(field.name)\"\(about)\r\n\r\n".utf8))
            body.append(field.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(edge)--\r\n".utf8))
        return StarfenClient.read(try await raw("POST", path, body: body, headers: ["Content-Type": "multipart/form-data; boundary=\(edge)"]))
    }

    /// The files that were given to agents, the newest first.
    public func uploads() async throws -> [JSON] { try await list("/v1/files", most: 1000, isShort: true) }

    public func removeUpload(_ id: String) async throws { try await call("DELETE", "/v1/files/\(id)") }

    /// What a file holds that was given to agents, such as a picture to show beside what was said.
    public func content(of file: String) async throws -> Data { try await raw("GET", "/v1/files/\(file)/content").body }

    // MARK: Its computer

    public func computers() async throws -> [JSON] { try await get("/v1/computers")["data"].array }
    /// What a computer can begin with. The first is what most people want.
    public func images() async throws -> [JSON] { try await get("/v1/images")["data"].array }
    /// Makes the Personal Agent's own computer and begins to start it: it gets what new ones get. The answer comes at
    /// once, the computer in minutes. The server refuses if it has one already.
    public func makeComputer() async throws -> JSON { try await call("POST", "/v1/computers", ["agent": "personal"]) }
    public func computer(_ id: String, _ verb: String, _ body: JSON? = nil) async throws -> JSON {
        try await call("POST", "/v1/computers/\(id)/\(verb)", body)
    }
    public func setComputer(_ id: String, _ patch: JSON) async throws -> JSON { try await call("POST", "/v1/computers/\(id)", patch) }
    /// Takes a computer away, with all that is in it and its copies.
    public func deleteComputer(_ id: String) async throws { try await call("DELETE", "/v1/computers/\(id)") }
    public func picture(of computer: String) async throws -> Data { try await raw("GET", "/v1/computers/\(computer)/picture").body }

    /// The screen of a computer, live: VNC both ways. Everyone may watch. The mouse and keys count in the user's turn.
    public func screen(of computer: String) -> WireLine {
        transport.line(wire("GET", "/v1/computers/\(computer)/screen"))
    }
}

/// One file or folder, as WebDAV lists it.
public struct DavEntry: Sendable, Equatable {
    /// The whole path, as the server names it: `/shared/trip/plan.txt`.
    public var path: String
    public var isFolder: Bool
    public var size: Int
    public var changed: Date?
    /// What the server tells a version of the file by. It changes whenever the file does.
    public var tag = ""

    public var name: String {
        (path.hasSuffix("/") ? String(path.dropLast()) : path).split(separator: "/").last.map(String.init) ?? path
    }

    public init(path: String, isFolder: Bool = false, size: Int = 0, changed: Date? = nil) {
        self.path = path
        self.isFolder = isFolder
        self.size = size
        self.changed = changed
    }
}

/// Reads the list that a PROPFIND answers with.
public final class DavReader: NSObject, XMLParserDelegate {
    private var entries: [DavEntry] = []
    private var current: DavEntry?
    private var text = ""

    public static func entries(in data: Data) -> [DavEntry] {
        let reader = DavReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        parser.parse()
        return reader.entries
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "response" { current = DavEntry(path: "") }
        if name == "collection" { current?.isFolder = true }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": current?.path = value.removingPercentEncoding ?? value
        case "getcontentlength": current?.size = Int(value) ?? 0
        case "getlastmodified": current?.changed = try? Date(value, strategy: .http)
        case "getetag": current?.tag = value
        case "response":
            if let current, !current.path.isEmpty { entries.append(current) }
            current = nil
        default: break
        }
        text = ""
    }
}
