import Foundation

extension String {
    /// The first sentence, and the next one with it when the first says next to nothing: "Done."
    public var brief: String {
        let lines = opening.plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let text = lines.filter { !$0.isEmpty }.joined(separator: " ")
        var sentences: [Substring] = []
        var (start, at, saysSomething) = (text.startIndex, text.startIndex, false)
        while at < text.endIndex, sentences.count < 2 {
            let letter = text[at]
            at = text.index(after: at)
            // A mark with no word before it ends nothing: "! ls site" is one thing.
            saysSomething = saysSomething || letter.isLetter || letter.isNumber
            let isWide = letter.endsWideSentence
            guard saysSomething, isWide || ".!?".contains(letter) && (at == text.endIndex || text[at].isWhitespace) else { continue }
            // After a wide mark comes no space, and what closes a quote belongs to what was said in it.
            while isWide, at < text.endIndex, text[at].endsWideSentence || text[at].closes { at = text.index(after: at) }
            sentences.append(text[start..<at])
            while at < text.endIndex, text[at].isWhitespace { at = text.index(after: at) }
            (start, saysSomething) = (at, false)
        }
        guard let first = sentences.first else { return text }
        let long = first.unicodeScalars.reduce(0) { $0 + ($1.isWide ? 2 : 1) }
        guard long < 12, sentences.count > 1 else { return String(first) }
        return first + (first.unicodeScalars.contains(where: \.isWide) ? "" : " ") + sentences[1]
    }

    /// How a text begins, without Markdown's marks, for a place that has room for a few lines of it.
    public var gist: String {
        opening.plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// As much of a long text as its first sentences can take, down to where a line ends.
    private var opening: String {
        let some = prefix(800)
        guard some.endIndex < endIndex else { return self }
        guard let end = some.lastIndex(where: \.isNewline), some[..<end].contains(where: { !$0.isWhitespace }) else { return String(some) }
        return String(some[..<end])
    }
}

extension Character {
    /// Whether a sentence ends with it, in any script: ".", "!" and "?", and what other scripts have for them.
    var endsSentence: Bool { unicodeScalars.first?.properties.isSentenceTerminal == true }

    /// Whether it ends a sentence in a script of wide letters, where no space comes after it.
    var endsWideSentence: Bool { endsSentence && unicodeScalars.first?.isWide == true }

    /// Whether it closes a quote or a bracket, in any script.
    var closes: Bool {
        let kind = unicodeScalars.first?.properties.generalCategory
        return kind == .closePunctuation || kind == .finalPunctuation
    }

    /// The sign of a keyboard that this is the wide form of, such as ":" for the colon of Chinese. Else itself.
    var narrow: Character {
        guard let wide = unicodeScalars.first?.value, (0xFF01...0xFF5E).contains(wide), let sign = Unicode.Scalar(wide - 0xFEE0) else { return self }
        return Character(sign)
    }
}
