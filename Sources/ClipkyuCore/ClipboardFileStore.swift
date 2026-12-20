import Foundation

public enum LoadOutcome: Equatable, Sendable {
    case loaded(ClipboardStore)
    case createdNew(ClipboardStore)
    /// The previous file could not be decoded. When `backupURL` is set, the bytes were moved aside.
    case resetAfterCorruptFile(ClipboardStore, backupURL: URL?)
}

/// JSON file in Application Support. Local only; permissions are owner-read/write.
public struct ClipboardFileStore {
    /// Version 2 also stores `snippets`. The key is optional so files written
    /// before registered snippets still load; a missing or unreadable value means none.
    public static let currentFileVersion = 2

    public let url: URL
    private let fileManager: FileManager

    public init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
    }

    /// `~/Library/Application Support/Clipkyu/store.json` on macOS.
    public static func defaultURL(fileManager: FileManager = .default) -> URL {
        let base: URL
        if let support = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            base = support
        } else {
            base = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        }
        let directory = base.appendingPathComponent("Clipkyu", isDirectory: true)
        try? fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        return directory.appendingPathComponent("store.json")
    }

    public func load() -> LoadOutcome {
        guard fileManager.fileExists(atPath: url.path) else {
            return .createdNew(ClipboardStore())
        }
        do {
            let data = try Data(contentsOf: url)
            let decoder = Self.makeDecoder()
            let header = try decoder.decode(FileHeader.self, from: data)
            switch header.version {
            case 1:
                let legacy = try decoder.decode(LegacyClipboard.self, from: data)
                return .loaded(ClipboardStore(
                    mode: legacy.mode,
                    maxHistory: legacy.maxHistory,
                    history: legacy.history,
                    queue: legacy.queue,
                    stagedID: legacy.stagedID
                ))
            case Self.currentFileVersion:
                let persisted = try decoder.decode(PersistedClipboard.self, from: data)
                return .loaded(ClipboardStore(persisted: persisted))
            default:
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch {
            let backup = quarantine()
            return .resetAfterCorruptFile(ClipboardStore(), backupURL: backup)
        }
    }

    public func save(_ store: ClipboardStore) throws {
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let data = try Self.makeEncoder().encode(PersistedClipboard(store: store))
        try data.write(to: url, options: [.atomic])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func quarantine() -> URL? {
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("store.json.corrupt-\(UUID().uuidString)")
        do {
            try fileManager.moveItem(at: url, to: backup)
            return backup
        } catch {
            return nil
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.timeIntervalSince1970)
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let interval = try container.decode(Double.self)
            return Date(timeIntervalSince1970: interval)
        }
        return decoder
    }
}

private struct FileHeader: Decodable {
    let version: Int
}

private struct LegacyClipboard: Decodable {
    let mode: ClipMode
    let maxHistory: Int
    let history: [ClipItem]
    let queue: [ClipItem]
    let stagedID: UUID?
}

struct PersistedClipboard: Codable, Equatable {
    var version: Int
    var mode: ClipMode
    var maxHistory: Int
    var history: [ClipItem]
    var fifo: PasteQueue
    var lifo: PasteQueue
    var stagedID: UUID?
    var isAccessibilityGuideDismissed: Bool?
    var ignoreRemoteClipboard: Bool?
    var shortcuts: ShortcutSettings?
    /// Missing from saves written before snippets existed. Empty when the field is absent or unreadable.
    var snippets: [Snippet]

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(Int.self, forKey: .version)
        mode = try fields.decode(ClipMode.self, forKey: .mode)
        maxHistory = try fields.decode(Int.self, forKey: .maxHistory)
        history = try fields.decode([ClipItem].self, forKey: .history)
        fifo = try fields.decode(PasteQueue.self, forKey: .fifo)
        lifo = try fields.decode(PasteQueue.self, forKey: .lifo)
        stagedID = try fields.decodeIfPresent(UUID.self, forKey: .stagedID)
        isAccessibilityGuideDismissed = try fields.decodeIfPresent(Bool.self, forKey: .isAccessibilityGuideDismissed)
        ignoreRemoteClipboard = try? fields.decode(Bool.self, forKey: .ignoreRemoteClipboard)
        shortcuts = try? fields.decode(ShortcutSettings.self, forKey: .shortcuts)
        // A bad snippets value must not quarantine history and the queues.
        snippets = (try? fields.decode([Snippet].self, forKey: .snippets)) ?? []
    }

    init(store: ClipboardStore) {
        version = ClipboardFileStore.currentFileVersion
        mode = store.mode
        maxHistory = store.maxHistory
        history = store.history
        fifo = store.queueState(for: .fifo)
        lifo = store.queueState(for: .filo)
        stagedID = store.stagedID
        isAccessibilityGuideDismissed = store.isAccessibilityGuideDismissed
        ignoreRemoteClipboard = store.ignoreRemoteClipboard
        shortcuts = store.shortcuts
        snippets = store.snippets
    }
}

extension ClipboardStore {
    init(persisted: PersistedClipboard) {
        self.init(
            mode: persisted.mode,
            maxHistory: persisted.maxHistory,
            history: persisted.history,
            fifo: persisted.fifo,
            lifo: persisted.lifo,
            stagedID: persisted.stagedID,
            snippets: persisted.snippets
        )
        isAccessibilityGuideDismissed = persisted.isAccessibilityGuideDismissed ?? false
        ignoreRemoteClipboard = persisted.ignoreRemoteClipboard ?? true
        if let shortcuts = persisted.shortcuts, shortcuts.isValid {
            self.shortcuts = shortcuts
        }
    }
}
