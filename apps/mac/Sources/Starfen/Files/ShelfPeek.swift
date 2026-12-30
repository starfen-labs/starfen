import AppKit
import QuickLookUI
import StarfenKit

/// The Mac's own Quick Look over the list: the space bar opens it out of the file's small picture, the arrow keys go on
/// through the list behind it, and the space bar puts it back.
final class ShelfPeek: NSObject {
    /// One file to look at. One of another computer has no place here until it was brought.
    final class Item: NSObject, QLPreviewItem {
        let piece: Showpiece
        var url: URL?

        init(_ piece: Showpiece, _ url: URL?) { (self.piece, self.url) = (piece, url) }

        var previewItemURL: URL! { url }
        var previewItemTitle: String! { piece.entry.name }
    }

    private weak var shelf: ShelfView?
    private var items: [Item] = []
    private var at = 0
    private var watch: NSKeyValueObservation?

    init(_ shelf: ShelfView) { self.shelf = shelf }

    static var isOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    /// Opens the look at one of the files, or closes it.
    func toggle(_ pieces: [Showpiece], at id: String) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible { return panel.orderOut(nil) }
        guard let desk = shelf?.desk else { return }
        items = pieces.map { Item($0, desk.url(of: $0)) }
        at = items.firstIndex { $0.piece.id == id } ?? 0
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
    }

    /// The panel is this list's from now on.
    func begin(_ panel: QLPreviewPanel) {
        (panel.dataSource, panel.delegate) = (self, self)
        panel.reloadData()
        panel.currentPreviewItemIndex = at
        bring(at)
        watch = panel.observe(\.currentPreviewItemIndex) { [weak self] panel, _ in
            MainActor.assumeIsolated { self?.goes(to: panel.currentPreviewItemIndex) }
        }
    }

    func end(_ panel: QLPreviewPanel) {
        watch = nil
        (panel.dataSource, panel.delegate) = (nil, nil)
    }

    /// The list goes along with what is looked at.
    private func goes(to index: Int) {
        guard items.indices.contains(index), index != at else { return }
        at = index
        shelf?.pick(piece: items[index].piece.id)
        bring(index)
    }

    private func bring(_ index: Int) {
        guard items.indices.contains(index), items[index].url == nil, let desk = shelf?.desk else { return }
        let item = items[index]
        Task { [weak self] in
            item.url = try? await desk.bring(item.piece)
            guard let self, self.at == index, QLPreviewPanel.shared()?.dataSource === self else { return }
            QLPreviewPanel.shared()?.refreshCurrentPreviewItem()
        }
    }
}

extension ShelfPeek: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        items.indices.contains(index) ? items[index] : nil
    }

    /// The arrow keys that go through the list go through it here too.
    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown, [125, 126].contains(event.keyCode), let shelf else { return false }
        shelf.keyDown(with: event)
        if let lead = shelf.desk.lead, let index = items.firstIndex(where: { $0.piece.entry.id == lead.id }) { panel.currentPreviewItemIndex = index }
        return true
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        (item as? Item).flatMap { shelf?.place(of: $0.piece.id)?.0 } ?? .zero
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: (any QLPreviewItem)!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        (item as? Item).flatMap { shelf?.place(of: $0.piece.id)?.1 }
    }
}

extension ShelfView {
    // The system asks these on the main thread, though it doesn't say so.
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { MainActor.assumeIsolated { peek != nil } }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        nonisolated(unsafe) let panel = panel
        MainActor.assumeIsolated { panel.map { peek?.begin($0) } }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        nonisolated(unsafe) let panel = panel
        MainActor.assumeIsolated { panel.map { peek?.end($0) } }
    }
}
