/// Letters as wide as they are high and their signs, as Chinese and Japanese are written with. The sources are in
/// English, so a test names them by number.
enum Wide {
    static let letter = "\u{4E00}"
    static let (stop, bang, colon) = ("\u{3002}", "\u{FF01}", "\u{FF1A}")
    static let (open, close) = ("\u{300C}", "\u{300D}")

    static func letters(_ count: Int) -> String { String(repeating: letter, count: count) }
}
