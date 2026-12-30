import AppKit
import StarfenKit
import UniformTypeIdentifiers

/// Pictures and files that go with the next message: they are given to the server as they come, and the
/// message that is sent later only names them.
extension AppModel {
    /// The name of the Personal Agent's box. A piece of work's box has the work's id.
    static let fenBox = "fen"

    func attachments(in box: String) -> [Attachment] { attached[box] ?? [] }

    /// Whether something for this box is still on its way to the server. A message waits for that.
    func isGiving(in box: String) -> Bool {
        attachments(in: box).contains { $0.state == .giving }
    }

    /// Takes files of this Mac for the next message of a box.
    func attach(_ files: [URL], to box: String) {
        for file in files {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder) else { continue }
            guard !isFolder.boolValue else {
                tell("“\(file.lastPathComponent)” is a folder. Give the files in it.")
                continue
            }
            attach(named: file.lastPathComponent, to: box) { try Data(contentsOf: file, options: .mappedIfSafe) }
        }
    }

    /// Takes a picture that has no file, such as one from the clipboard or from a web page.
    func attach(picture: Data, to box: String) {
        attach(named: Attachment.pastedName(at: Date()), to: box) { picture }
    }

    func detach(_ id: String, from box: String) {
        attached[box]?.removeAll { $0.id == id }
        if attached[box]?.isEmpty == true { attached[box] = nil }
    }

    private func attach(named name: String, to box: String, read: @escaping @Sendable () throws -> Data) {
        let id = "given_\(UUID().uuidString.prefix(8))"
        let isPicture = Attachment.isPicture(name)
        attached[box, default: []].append(Attachment(id: id, name: name, isPicture: isPicture, state: .giving))
        Task {
            do {
                // Off the main thread: a photo is read, made smaller, and written again.
                let ready = try await Task.detached { () -> (data: Data, name: String, small: CGImage?) in
                    let data = try read()
                    guard isPicture else { return (data, name, nil) }
                    let fitted = Pictures.fitted(data, name: name)
                    return (fitted.data, fitted.name, Pictures.small(fitted.data, most: 720))
                }.value
                if let small = ready.small { pictures[id] = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height)) }
                guard let source else { throw CocoaError(.fileReadUnknown) }
                let file = try await source.keep(ready.data, name: ready.name)
                // It may have been taken off again while it was on its way.
                guard let index = attached[box]?.firstIndex(where: { $0.id == id }) else { return }
                attached[box]?[index].file = file
                attached[box]?[index].name = ready.name
                attached[box]?[index].state = .kept
                if let picture = pictures[id] { (pictures[file], pictureSizes[file]) = (picture, picture.size) }
            } catch {
                detach(id, from: box)
                let why = LiveSource.words(for: error, isLocal: reach == nil)
                tell("“\(name)” can’t be given. \(why)")
            }
        }
    }

    /// Files for an agent, from the Island or from Files. They wait for the sentence that goes with them.
    func hand(_ files: [URL], to place: DropPlace) {
        switch place {
        case .personal:
            attach(files, to: AppModel.fenBox)
            (tab, fenView, focus) = (.fen, .today, AppModel.fenBox)
            AppDelegate.shared?.showMain()
        case .work(let id):
            attach(files, to: id)
            open(id)
            focus = id
            AppDelegate.shared?.showMain()
        case .agent(let agent):
            // New work begins with a sentence: the panel for that takes the files.
            AskPanelHost.shared.show(model: self, target: .agent(agent), files: files)
        case .link:
            if let file = files.first { perform(.link(to: file)) }
        }
    }

    /// Says something with files of this Mac, as one message: they are given first, and then it is sent.
    func say(_ words: String, with files: [URL], to work: String?) {
        guard !files.isEmpty, let source else { return send(words, to: work) }
        Task {
            var given: [Attachment] = []
            for file in files {
                let name = file.lastPathComponent
                do {
                    let isPicture = Attachment.isPicture(name)
                    let ready = try await Task.detached { () -> (data: Data, name: String) in
                        let data = try Data(contentsOf: file, options: .mappedIfSafe)
                        return isPicture ? Pictures.fitted(data, name: name) : (data, name)
                    }.value
                    let kept = try await source.keep(ready.data, name: ready.name)
                    given.append(Attachment(id: kept, file: kept, name: ready.name, isPicture: isPicture))
                } catch {
                    tell("“\(name)” can’t be given. \(LiveSource.words(for: error, isLocal: reach == nil))")
                }
            }
            if let work { perform(.say(work: work, text: words, files: given)) } else { perform(.tell(words, files: given)) }
        }
    }

    /// Says something to the user in passing.
    func tell(_ words: String) {
        word = Word(id: "told.\(Date().timeIntervalSince1970)", text: words, detail: "Starfen")
    }

    /// The picture to show for something that was given. One that isn't here yet is asked of the server, once.
    func picture(of file: Attachment) -> NSImage? {
        if let own = pictures[file.id] { return own }
        guard let name = file.file else { return nil }
        if let kept = pictures[name] { return kept }
        guard file.isPicture, !askedPictures.contains(name), source != nil else { return nil }
        askedPictures.insert(name)
        Task { [weak self] in
            // While nobody can be asked for it, it keeps its room, and comes as soon as the server is there.
            let data = try? await untilAnswered {
                guard let source = self?.source else { throw CancellationError() }
                return try await source.kept(name)
            }
            let small = await Task.detached { data.flatMap { Pictures.small($0, most: 720) } }.value
            guard let self else { return }
            pictures[name] = small.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
            pictureSizes[name] = pictures[name]?.size
        }
        return nil
    }

    /// What was dropped on a talk goes with its next message: files as they are, and a picture without a file as one.
    func take(_ providers: [NSItemProvider], for box: String) {
        Task {
            var files: [URL] = []
            for provider in providers {
                if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                    if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                        files.append(url)
                    } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil) {
                        files.append(url)
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let data: Data? = await withCheckedContinuation { done in
                        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data) }
                    }
                    if let data { attach(picture: data, to: box) }
                }
            }
            attach(files, to: box)
            focus = box
        }
    }

    /// Takes what is on the clipboard for a box, if that is files or a picture. False if it is text, which the field pastes.
    @discardableResult
    func paste(into box: String) -> Bool { take(from: pasteboard, into: box) }

    /// Whether the clipboard holds files or a picture, which Paste gives to the box that is typed in.
    var canPasteFiles: Bool {
        let files = pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return files || (pasteboard.string(forType: .string) == nil && pasteboard.availableType(from: [.png, .tiff]) != nil)
    }

    /// Takes the files or the picture of a clipboard, or of a drag, for a box. False if there are none.
    @discardableResult
    func take(from board: NSPasteboard, into box: String) -> Bool {
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty {
            attach(files, to: box)
            return true
        }
        // A picture that was copied, as from a screenshot. With words beside it, the words are what is meant.
        guard board.string(forType: .string) == nil else { return false }
        if let png = board.data(forType: .png) {
            attach(picture: png, to: box)
            return true
        }
        if let tiff = board.data(forType: .tiff), let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            attach(picture: png, to: box)
            return true
        }
        return false
    }
}
