import Foundation

/// Where models come from: a ChatGPT account, or an address that has some.
public struct Provider: Identifiable, Sendable, Equatable {
    /// A model that it has, by what it calls that.
    public struct Offer: Identifiable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var about: String
        public var efforts: [String]

        public init(id: String, name: String, about: String = "", efforts: [String] = []) {
            self.id = id
            self.name = name
            self.about = about
            self.efforts = efforts
        }
    }

    /// Whose mark it goes by.
    public enum Maker: Sendable { case openAI, anthropic, other }

    public var id: String
    public var name: String
    /// A ChatGPT account, whose plan pays. Anything else has an address, and maybe a key.
    public var isPlan: Bool
    /// Who is signed in there.
    public var account: String?
    public var url: String
    public var hasKey: Bool
    public var isSignedOut: Bool
    /// Why it doesn't work, in the server's words.
    public var problem: String?
    public var offers: [Offer]

    public init(id: String, name: String, isPlan: Bool = false, account: String? = nil, url: String = "", hasKey: Bool = false, isSignedOut: Bool = false, problem: String? = nil, offers: [Offer] = []) {
        self.id = id
        self.name = name
        self.isPlan = isPlan
        self.account = account
        self.url = url
        self.hasKey = hasKey
        self.isSignedOut = isSignedOut
        self.problem = problem
        self.offers = offers
    }

    public init(_ json: JSON) {
        self.init(
            id: json["id"].text, name: json["name"].text, isPlan: json["kind"].text == "chatgpt", account: json["account"].string,
            url: json["url"].text, hasKey: json["has_key"].bool ?? false, isSignedOut: json["status"].text == "signed-out",
            problem: json["problem"].string,
            offers: json["models"].array.map { one in
                Offer(id: one["id"].text, name: one["name"].string ?? one["id"].text, about: one["about"].text, efforts: one["efforts"].array.compactMap(\.string))
            }
        )
    }

    /// What the user reads: what they chose it by, for as long as it has no name of its own. The server calls an account after its maker.
    public var title: String {
        let maker = "ChatGPT", rest = name.dropFirst(maker.count)
        guard isPlan, name.hasPrefix(maker), rest.isEmpty || Int(rest.dropFirst()) != nil else { return name }
        return KnownPlace.subscription.name + rest
    }

    private var host: String { URL(string: url)?.host?.lowercased() ?? "" }

    /// Whether its models run on the computer that Starfen runs on.
    public var isHere: Bool { ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) }

    public var maker: Maker { isPlan || host == "api.openai.com" ? .openAI : host == "api.anthropic.com" ? .anthropic : .other }

    /// Its address as people say it, without how it is reached.
    public var place: String { url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "") }
}

/// What the Personal Agent thinks with: where its models come from, which of them it may use, and who answers.
public struct Thinking: Sendable, Equatable {
    /// A model that it may use.
    public struct Model: Identifiable, Sendable, Equatable {
        /// Its provider, and what that calls it, such as `chatgpt/gpt-9`.
        public var id: String
        public var name: String
        public var about: String
        public var provider: String
        /// What the provider calls it.
        public var model: String
        public var efforts: [String]
        /// Whether it can be asked. One of an account that is signed out can't.
        public var isReady: Bool

        public init(provider: String, _ offer: Provider.Offer, isReady: Bool = true) {
            self.init(id: Thinking.id(offer.id, of: provider), name: offer.name, about: offer.about, provider: provider, model: offer.id, efforts: offer.efforts, isReady: isReady)
        }

        public init(id: String, name: String, about: String = "", provider: String, model: String, efforts: [String] = [], isReady: Bool = true) {
            self.id = id
            self.name = name
            self.about = about
            self.provider = provider
            self.model = model
            self.efforts = efforts
            self.isReady = isReady
        }
    }

    /// Who answers, and after them whoever takes over: one line for the user, and one for what it does by itself.
    public enum Line: Sendable, CaseIterable { case strong, fast }

    /// How many a line can have.
    public static let most = 3
    /// For how many minutes a model may be silent, as it can be chosen.
    public static let waits = [1, 2, 5, 10, 15, 30, 60]
    /// How much a model can think, by the names that servers have for it, the least first.
    static let allEfforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

    public var providers: [Provider]
    /// All that it may use. It never takes another one.
    public var models: [Model]
    /// The lines, by the IDs of their models.
    public var strong: [String]
    public var fast: [String]
    /// How much it thinks at first, in the server's word for that.
    public var effort: String
    /// After so many minutes without a word from a model, the next one takes over.
    public var patience: Int
    /// Why a ChatGPT account couldn't be added the last time.
    public var problem: String?
    /// Whether anybody told this yet. Until then it isn't known that there is none.
    public var isKnown = false

    public init(providers: [Provider] = [], models: [Model] = [], strong: [String] = [], fast: [String] = [], effort: String = "medium", patience: Int = 10) {
        self.providers = providers
        self.models = models
        self.strong = strong
        self.fast = fast
        self.effort = effort
        self.patience = patience
    }

    /// As the Personal Agent's own route tells it, with the providers from theirs.
    public init(_ json: JSON, providers: JSON) {
        let settings = json["settings"]
        self.init(
            providers: providers["data"].array.map(Provider.init),
            models: json["models"].array.map { one in
                Model(
                    id: one["id"].text, name: one["name"].string ?? one["id"].text, about: one["about"].text, provider: one["provider"].text,
                    model: one["model"].text, efforts: one["efforts"].array.compactMap(\.string), isReady: one["ready"].bool ?? true
                )
            },
            strong: settings["strong"].array.compactMap(\.string), fast: settings["fast"].array.compactMap(\.string),
            effort: settings["effort"].string ?? "medium", patience: settings["patience"].int ?? 10
        )
        problem = providers["problem"].string
        isKnown = true
    }

    /// What a model of a provider goes by, among all that there are.
    public static func id(_ model: String, of provider: String) -> String { "\(provider)/\(model)" }

    public subscript(line: Line) -> [String] {
        get { line == .strong ? strong : fast }
        set { if line == .strong { strong = newValue } else { fast = newValue } }
    }

    /// Whether there is anyone to ask.
    public var canThink: Bool { models.contains(where: \.isReady) }
    /// Whether the user has to give it a model first.
    public var needsModel: Bool { isKnown && !canThink }

    /// Whether the server took nothing of what was said, as nobody can think for the agent. Its code tells, never its words.
    public static func isMissing(_ error: any Error) -> Bool {
        guard case WireError.refused(_, let code, _) = error else { return false }
        return code == "model_missing" || code == "model_signed_out"
    }
    /// Who has models of which the user still has to pick the first: nobody said which one that should be.
    public var unpicked: Provider? { isKnown && models.isEmpty ? offers().first?.provider : nil }

    public func model(_ id: String) -> Model? { models.first { $0.id == id } }

    public func provider(_ id: String) -> Provider? { providers.first { $0.id == id } }

    /// What a model is called. If another provider has one with the same name, the name of its own comes after it.
    public func label(_ id: String) -> String {
        guard let one = model(id) else { return id.split(separator: "/", maxSplits: 1).last.map(String.init) ?? id }
        guard models.contains(where: { $0.name == one.name && $0.provider != one.provider }) else { return one.name }
        return "\(one.name) · \(provider(one.provider)?.title ?? one.provider)"
    }

    /// How much it can think: whatever one of those who answer knows, and what is set.
    public var efforts: [String] {
        let known = Set((strong + fast).compactMap { model($0)?.efforts }.joined())
        return Self.allEfforts.filter { $0 == effort || known.contains($0) }
    }

    /// What can be picked, by whose it is: of one provider or of all who can be asked, and only what is called like that.
    public func offers(of only: String? = nil, called words: String = "") -> [(provider: Provider, offers: [Provider.Offer])] {
        let words = words.trimmingCharacters(in: .whitespaces)
        return providers.filter { !$0.isSignedOut && (only == nil || $0.id == only) }.compactMap { provider in
            let found = words.isEmpty ? provider.offers : provider.offers.filter {
                $0.name.localizedCaseInsensitiveContains(words) || $0.id.localizedCaseInsensitiveContains(words)
            }
            return found.isEmpty ? nil : (provider, found)
        }
    }

    // MARK: What the user changes

    /// Lets it use a model of a provider, or no longer. One that it may not use anymore leaves the lines too.
    public mutating func allow(_ offer: Provider.Offer, of provider: Provider, _ isAllowed: Bool) {
        let id = Self.id(offer.id, of: provider.id)
        if isAllowed {
            if model(id) == nil { models.append(Model(provider: provider.id, offer, isReady: !provider.isSignedOut)) }
        } else if models.count > 1 {
            models.removeAll { $0.id == id }
            for line in Line.allCases {
                self[line].removeAll { $0 == id }
                // Someone has to answer. Who that is instead, the server knows best, so this is only until it says so.
                if self[line].isEmpty, let other = models.first { self[line] = [other.id] }
            }
        }
    }

    /// Puts a model into a line, at a place or behind all others. One that stands there already changes places.
    public mutating func put(_ id: String, at place: Int, in line: Line) {
        if model(id) == nil {
            guard let (provider, offer) = offer(id) else { return }
            allow(offer, of: provider, true)
        }
        var ids = self[line]
        guard place < ids.count else {
            if !ids.contains(id), ids.count < Self.most { self[line].append(id) }
            return
        }
        if let old = ids.firstIndex(of: id) { ids[old] = ids[place] }
        ids[place] = id
        self[line] = ids
    }

    /// Takes a model out of a line. The last one stays.
    public mutating func take(_ id: String, outOf line: Line) {
        if self[line].count > 1 { self[line].removeAll { $0 == id } }
    }

    /// The offer behind an ID, and who makes it.
    private func offer(_ id: String) -> (Provider, Provider.Offer)? {
        for provider in providers {
            if let offer = provider.offers.first(where: { Self.id($0.id, of: provider.id) == id }) { return (provider, offer) }
        }
        return nil
    }

    /// What is different from how it was, as the server takes it. Nil if nothing is.
    public func changes(since old: Thinking) -> JSON? {
        var settings: [String: JSON] = [:]
        // The server takes a list whole.
        if models.map(\.id) != old.models.map(\.id) {
            settings["models"] = .array(models.map { ["id": .string($0.id), "name": .string($0.name), "about": .string($0.about), "provider": .string($0.provider), "model": .string($0.model)] })
        }
        if strong != old.strong { settings["strong"] = .array(strong.map(JSON.string)) }
        if fast != old.fast { settings["fast"] = .array(fast.map(JSON.string)) }
        if effort != old.effort { settings["effort"] = .string(effort) }
        if patience != old.patience { settings["patience"] = .number(Double(patience)) }
        return settings.isEmpty ? nil : ["settings": .object(settings)]
    }
}

/// A place that models can come from, to choose from when one is added.
public struct KnownPlace: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var url = ""
    /// The page where its keys are, and how one begins.
    public var keys: URL?
    public var begins = ""
    public var takesKey = true

    /// A ChatGPT account: the user signs in to that, and its plan pays.
    public static let subscription = KnownPlace(id: "chatgpt", name: "OpenAI subscription", takesKey: false)
    /// Any address that answers as OpenAI's does, also one on the user's own computer.
    public static let compatible = KnownPlace(id: "compatible", name: "OpenAI-compatible API")

    public static let all = [
        subscription,
        KnownPlace(id: "openai", name: "OpenAI API", url: "https://api.openai.com/v1", keys: URL(string: "https://platform.openai.com/api-keys"), begins: "sk-"),
        KnownPlace(id: "anthropic", name: "Anthropic API", url: "https://api.anthropic.com/v1", keys: URL(string: "https://console.anthropic.com/settings/keys"), begins: "sk-ant-"),
        compatible,
    ]

    /// Whether its address is known, and only the key is missing.
    public var needsOnlyKey: Bool { keys != nil }

    /// Whose key that is, as far as it says so itself.
    public static func owner(ofKey key: String) -> KnownPlace? {
        guard key.count > 20 else { return nil }
        return all.last { !$0.begins.isEmpty && key.hasPrefix($0.begins) }
    }
}

/// An address with models that the user adds.
public struct NewProvider: Sendable, Equatable {
    public var name = ""
    public var url = ""
    public var key = ""
    /// Whether it may have signed its certificate itself.
    public var isInsecure = false

    /// One whose address isn't known yet is called after that, by the server.
    public init(_ place: KnownPlace = .compatible) {
        url = place.url
        name = place.url.isEmpty ? "" : place.name
    }

    public var body: JSON {
        ["name": .string(name), "url": .string(url.trimmingCharacters(in: .whitespacesAndNewlines)), "key": .string(key.trimmingCharacters(in: .whitespacesAndNewlines)), "insecure": .bool(isInsecure)]
    }
}
