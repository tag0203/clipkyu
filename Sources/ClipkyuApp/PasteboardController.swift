import AppKit
import ClipkyuCore

/// Polls the general pasteboard and writes clips this app owns.
/// Writes include `ClipboardStore.internalTypeIdentifier` so the watcher does not
/// treat queue staging as a user copy.
final class PasteboardController {
    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private let markerType = NSPasteboard.PasteboardType(ClipboardStore.internalTypeIdentifier)

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        self.lastChangeCount = pasteboard.changeCount
    }

    var changeCount: Int {
        pasteboard.changeCount
    }

    var hasUnobservedChange: Bool {
        pasteboard.changeCount != lastChangeCount
    }

    /// Check the Universal Clipboard marker before requesting text from another device.
    func snapshot(ignoreRemote: Bool) -> PasteboardSnapshot? {
        let count = pasteboard.changeCount
        guard let types = pasteboard.types,
              !ignoreRemote || !types.contains(NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")) else {
            return nil
        }
        let text = pasteboard.string(forType: .string)
        // Discard a read if the clipboard changed between checking types and fetching text.
        guard pasteboard.changeCount == count else { return nil }
        return PasteboardSnapshot(text: text, types: types.map(\.rawValue))
    }

    func poll(ignoreRemote: Bool) -> PasteboardSnapshot? {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return nil }
        lastChangeCount = count
        return snapshot(ignoreRemote: ignoreRemote)
    }

    func writeInternal(_ text: String, shareable: Bool = false) {
        let item = NSPasteboardItem()
        _ = item.setString(text, forType: .string)
        _ = item.setString("1", forType: markerType)
        pasteboard.prepareForNewContents(with: shareable ? [] : .currentHostOnly)
        _ = pasteboard.writeObjects([item])
        lastChangeCount = pasteboard.changeCount
    }
}
