import AVFoundation
import AppKit
import PDFKit
import QuickLookThumbnailing
import StarfenKit
import SwiftUI

/// The letters of a file, as far as they are shown.
nonisolated struct Letters: Equatable, Sendable {
    var text: String
    var language: String
    /// Whether the file goes on after this.
    var isCut = false

    /// Nobody reads more than this in a preview, and an app of its own is a press away.
    static let most = 1_500_000
    private static let mostInLine = 4000

    /// The letters of a file. Nil if what is in it are none.
    static func read(_ url: URL) async -> Letters? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: most + 1), !data.contains(0) else { return nil }
        let isCut = data.count > most
        guard var text = String(data: data, encoding: .utf8) ?? (isCut ? String(decoding: data.dropLast(4), as: UTF8.self) : String(data: data, encoding: .isoLatin1)) else { return nil }
        if isCut, let end = text.lastIndex(of: "\n") { text = String(text[..<end]) }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        var letters = Letters(text: text, language: Code.language(of: url.lastPathComponent), isCut: isCut)
        letters.cutLines()
        return letters
    }

    /// A page of code that was made smaller by a program is one line of a million letters. No one reads that, and it takes long.
    private mutating func cutLines() {
        guard text.utf8.count > Self.mostInLine else { return }
        var isLong = false
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            guard line.utf8.count > Self.mostInLine else { return line }
            isLong = true
            return line.prefix(Self.mostInLine) + "…"
        }
        if isLong { (text, isCut) = (lines.joined(separator: "\n"), true) }
    }
}

/// What a file shows of itself. It is read beside the main thread, and is there once all of it is ready.
@Observable final class FileShow {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    enum Look {
        /// It isn't read yet.
        case waits
        case picture(PictureFile)
        case page(URL)
        case letters(Letters)
        /// Words with headings and lists, set as such.
        case words(String)
        case table(SheetRows)
        case pdf(PDFDocument)
        case video(VideoFile)
        case sound(SoundFile)
        /// What the system knows how to show, such as a letter or a table of another app.
        case system(URL)
        /// What lies in a folder or in an archive.
        case inside([Inside])
        /// It lies on another computer and is large: the user says whether it is brought.
        case far
        /// Nothing can be seen of it. Its sign stands for it, with a word about that.
        case sign(String)
    }

    private(set) var piece: Showpiece?
    private(set) var look = Look.waits
    /// Counts the looks, for one to go over into the next.
    private(set) var turn = 0
    /// The small picture that is there until the real look is, and that gives the light behind it.
    private(set) var small: CGImage?
    /// How large a picture is, known before it is read.
    private(set) var size: CGSize?
    /// What only the file itself tells: how large a picture is, how many pages or minutes it has.
    private(set) var extra = ""
    /// The letters of what can be looked at both ways, once they were asked for.
    private(set) var letters: Letters?
    /// Whether the letters show, of what is more than those.
    private(set) var showsLetters = false
    private(set) var isComing = false
    /// Whether there is something to see of the look. What another program paints takes a moment until then.
    private(set) var isPainted = true
    @ObservationIgnored private weak var desk: FileDesk?
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var wish: Thumbs.Wish?

    /// Whether it is both something to look at and something that is written in letters.
    var hasLetters: Bool {
        guard let entry = piece?.entry else { return false }
        return entry.kind == .page || entry.isMarkdown || entry.ending == "svg" || ["csv", "tsv"].contains(entry.ending)
    }

    /// What another program paints, such as the browser engine: as long as this stays the same, its view does too.
    private var painter: AnyHashable? {
        switch look {
        case .page(let url), .system(let url): showsLetters ? nil : url
        case .video(let video): ObjectIdentifier(video.player)
        default: nil
        }
    }

    /// The small picture, as long as it stands for the look. That of a sound is only a sign, and has nothing to tell.
    var standsIn: CGImage? {
        guard !showsLetters, piece?.entry.kind != .image, piece?.entry.kind != .sound else { return nil }
        if case .waits = look { return small }
        return isPainted ? nil : small
    }

    /// For whoever has the look painted: from now on there is something to see.
    func isSeen(_ painted: some Hashable) { if painter == AnyHashable(painted) { isPainted = true } }

    /// Shows at once what is known of a file: its small picture, where it will be.
    func turn(to piece: Showpiece, on desk: FileDesk) {
        let (isFirst, isOther) = (self.piece == nil, piece.id != self.piece?.id)
        guard isOther else { return self.piece = piece }
        // The first one comes along with the pane that it is in. From then on, one goes over into the next.
        withTransaction(\.disablesAnimations, isFirst) {
            (self.piece, self.desk) = (piece, desk)
            wish?.end()
            (extra, letters, showsLetters, isWanted) = ("", nil, false, false)
            small = Thumbs.shared.picture(of: piece, .whole, orAny: true)
            size = piece.entry.kind == .image ? desk.url(of: piece).flatMap(PictureFile.size) : nil
            put(.waits)
        }
    }

    func open(_ piece: Showpiece, on desk: FileDesk) async {
        turn(to: piece, on: desk)
        if case .waits = look {
            // Whoever goes through the list with the arrow keys isn't held up by what they only pass.
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
        }
        await read(piece, on: desk)
    }

    /// A picture, small until it is read: it stays where it is then, and only gets sharp.
    var picture: (image: CGImage, file: PictureFile?)? {
        switch look {
        case .picture(let file): (file.image, file)
        case .waits where piece?.entry.kind == .image: small.map { ($0, nil) }
        default: nil
        }
    }

    /// The user wants a large file of another computer.
    func bring() async {
        guard let piece, let desk else { return }
        isWanted = true
        put(.waits)
        await read(piece, on: desk)
    }

    func turnToLetters(_ showsLetters: Bool) {
        guard showsLetters != self.showsLetters else { return }
        turns { self.showsLetters = showsLetters }
        guard showsLetters, letters == nil, let piece, let desk else { return }
        Task {
            guard let file = try? await desk.bring(piece) else { return }
            let letters = await Letters.read(file)
            if self.piece == piece { self.letters = letters }
        }
    }

    private func put(_ look: Look) { turns { self.look = look } }

    private func turns(_ change: () -> Void) {
        let before = painter
        change()
        turn += 1
        if painter == nil || painter != before { isPainted = painter == nil }
    }

    private func read(_ piece: Showpiece, on desk: FileDesk) async {
        let isHere = desk.url(of: piece) != nil
        if piece.entry.kind == .folder { return await readFolder(piece, on: desk) }
        if !isHere, piece.attachment == nil, piece.entry.kind != .page, piece.entry.bytes > FileEntry.mostToLookAt, !isWanted { return put(.far) }
        if !isHere, piece.entry.kind == .page, let page = FarPage.address(of: piece.address) { return put(.page(page)) }
        isComing = !isHere
        defer { isComing = false }
        do {
            let file = try await desk.bring(piece)
            guard !Task.isCancelled else { return }
            askSmall(piece, on: desk)
            let (look, extra) = await Self.look(at: file, piece.entry)
            guard !Task.isCancelled, self.piece == piece else { return }
            if letters != nil { letters = await Letters.read(file) }
            self.extra = extra
            put(look)
        } catch {
            guard !Task.isCancelled, self.piece == piece else { return }
            put(.sign(LiveSource.words(for: error, isLocal: isHere)))
        }
    }

    private func readFolder(_ piece: Showpiece, on desk: FileDesk) async {
        let things = await desk.inside(piece)
        guard !Task.isCancelled, self.piece == piece else { return }
        extra = things.isEmpty ? "" : things.count == 1 ? "1 item" : "\(things.count) items"
        put(things.isEmpty ? .sign("Nothing is in it yet.") : .inside(things))
    }

    /// What takes a while to be shown has its small picture until then. A picture itself is as quick as that.
    private func askSmall(_ piece: Showpiece, on desk: FileDesk) {
        guard small == nil, [.pdf, .page, .document, .sheet, .video].contains(piece.entry.kind) else { return }
        wish = Thumbs.shared.ask(for: piece, .card, on: desk) { [weak self] image in
            if let image, let self, self.piece == piece, self.small == nil { self.small = image }
        }
    }

    // MARK: What there is to see

    private static func look(at file: URL, _ entry: FileEntry) async -> (Look, String) {
        switch entry.kind {
        case .image:
            if entry.ending == "svg" {
                guard let picture = PictureFile.drawn(file) else { break }
                return (.picture(picture), "")
            }
            if let picture = await PictureFile.read(file) { return (.picture(picture), "\(Int(picture.size.width)) × \(Int(picture.size.height))") }
            return (.sign("This picture can’t be opened."), "")
        case .page: return (.page(file), "")
        case .pdf:
            guard let pages = PDFDocument(url: file), pages.pageCount > 0 else { return (.sign("This PDF can’t be opened."), "") }
            return (.pdf(pages), pages.pageCount == 1 ? "1 page" : "\(pages.pageCount) pages")
        case .video:
            guard let video = await VideoFile.read(file) else { return (.sign("This Mac can’t play this kind of video."), "") }
            return (.video(video), SoundFile.time(video.seconds))
        case .sound:
            guard let sound = await SoundFile.read(file) else { return (.sign("This Mac can’t play this kind of sound."), "") }
            return (.sound(sound), SoundFile.time(sound.seconds))
        case .sheet where ["csv", "tsv"].contains(entry.ending):
            if let letters = await Letters.read(file) {
                let rows = await Task.detached { SheetRows(letters.text) }.value
                return (.table(rows), "\(rows.rows.count) rows")
            }
        case .text, .code, .style, .data:
            if let letters = await Letters.read(file) {
                // What is very long is quicker to read as it is written.
                if entry.isMarkdown, letters.text.utf8.count < 200_000 { return (.words(letters.text), "") }
                return (.letters(letters), "")
            }
        case .other:
            if let letters = await Letters.read(file), !letters.text.isEmpty { return (.letters(letters), "") }
        case .archive:
            let things = await Task.detached { Packed.list(file) }.value ?? []
            let files = things.count { !$0.isFolder }
            if files > 0 { return (.inside(things.filter { !$0.isFolder }), files == 1 ? "1 file" : "\(files) files") }
        case .sheet, .document, .folder: break
        }
        // What has a small picture of its own is something that the system can show.
        if await Thumbs.hasLook(file) { return (.system(file), "") }
        return (.sign("This kind of file has no preview."), "")
    }
}
