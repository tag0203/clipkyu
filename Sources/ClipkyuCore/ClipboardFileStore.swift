import Foundation

/// The factory must not create a replacement key for an existing ciphertext.
public protocol HistoryCipher {
    func seal(_ data: Data) throws -> Data
    func open(_ data: Data) throws -> Data
}

private struct History: Codable, Equatable {
    var mode: ClipMode = .normal
    var history: [ClipItem] = []
    var fifo: [ClipItem] = []
    var lifo: [ClipItem] = []
    var stagedID: UUID?

    init() {}
    init(_ store: ClipboardStore) {
        mode = store.mode
        history = store.history
        fifo = store.queue(in: .fifo)
        lifo = store.queue(in: .filo)
        stagedID = store.stagedID
    }
}

private struct Settings: Codable, Equatable {
    var maxHistory: Int?
    var isAccessibilityGuideDismissed: Bool?
    var ignoreRemoteClipboard: Bool?
    var fifoCopiesSkipHistory: Bool?
    var shortcuts: ShortcutSettings?
    var clearFIFO: Bool?
    var clearLIFO: Bool?

    private struct LegacyQueues: Decodable {
        struct Queue: Decodable { let clearsOnExit: Bool? }
        let fifo: Queue?
        let lifo: Queue?
    }

    static func legacy(_ bytes: Data, decoder: JSONDecoder) throws -> Settings {
        var settings = try decoder.decode(Settings.self, from: bytes)
        if let queues = try? decoder.decode(LegacyQueues.self, from: bytes) {
            settings.clearFIFO = queues.fifo?.clearsOnExit
            settings.clearLIFO = queues.lifo?.clearsOnExit
        }
        return settings
    }

    init() {}

    init(_ store: ClipboardStore) {
        maxHistory = store.maxHistory
        isAccessibilityGuideDismissed = store.isAccessibilityGuideDismissed
        ignoreRemoteClipboard = store.ignoreRemoteClipboard
        fifoCopiesSkipHistory = store.fifoCopiesSkipHistory
        shortcuts = store.shortcuts
        clearFIFO = store.clearsQueueOnExit(.fifo)
        clearLIFO = store.clearsQueueOnExit(.filo)
    }
}

/// A session only writes files it successfully opened. Never reset a file on read failure.
public final class ClipboardFileStore {
    public private(set) var notices: [String] = []
    private let directory: URL
    private let makeCipher: (_ allowCreation: Bool) throws -> HistoryCipher
    private let fm = FileManager.default
    private var cipher: HistoryCipher?
    private var lastHistory: History?
    private var lastSettings: Settings?
    private var lastSnippets: [Snippet]?
    private var settingsReadable = false
    private var snippetsReadable = false
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return encoder
    }()
    private let decoder = JSONDecoder()

    public init(directory: URL, makeCipher: @escaping (Bool) throws -> HistoryCipher) {
        self.directory = directory
        self.makeCipher = makeCipher
    }

    public static var defaultDirectory: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Clipkyu", isDirectory: true)
    }

    private func read(_ name: String) throws -> Data? {
        do {
            return try Data(contentsOf: directory.appendingPathComponent(name))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    public func load() -> ClipboardStore {
        notices = []
        cipher = nil
        lastHistory = nil
        lastSnippets = nil
        lastSettings = nil
        settingsReadable = false
        snippetsReadable = false
        do {
            try checkDirectory()
            let bytes = try read("history.enc")
            let key = try makeCipher(bytes == nil)
            if let bytes {
                lastHistory = try decoder.decode(History.self, from: key.open(bytes))
            }
            cipher = key
        } catch {
            notices.append("鍵または暗号化履歴を開けません。履歴とキューは今回のみメモリで利用し、保存しません。")
        }
        do {
            if let bytes = try read("snippets.json") {
                let snippets = try decoder.decode([Snippet].self, from: bytes)
                guard Set(snippets.map(\.id)).count == snippets.count else { throw CocoaError(.fileReadCorruptFile) }
                lastSnippets = snippets
            }
            snippetsReadable = true
        } catch {
            notices.append("snippets.json を読み込めないため、定型文の保存を停止しました。")
        }
        var settings = Settings()
        do {
            if let bytes = try read("settings.json") {
                settings = try decoder.decode(Settings.self, from: bytes)
                lastSettings = settings
            } else if let legacy = try read("store.json"),
                      let previous = try? Settings.legacy(legacy, decoder: decoder) {
                settings = previous
            }
            settingsReadable = true
        } catch {
            notices.append("設定を読み込めないため、設定の保存を停止しました。")
        }
        let h = lastHistory ?? History()
        // ClipboardStore trims immediately. Only a valid, explicit limit may shrink saved history.
        let limit = settings.maxHistory.flatMap { $0 >= ClipboardStore.minimumMaxHistory ? $0 : nil }
            ?? max(ClipboardStore.defaultMaxHistory, h.history.count)
        var store = ClipboardStore(
            mode: h.mode, maxHistory: limit,
            history: h.history,
            fifo: PasteQueue(items: h.fifo, clearsOnExit: settings.clearFIFO ?? false),
            lifo: PasteQueue(items: h.lifo, clearsOnExit: settings.clearLIFO ?? false),
            stagedID: h.stagedID, snippets: lastSnippets ?? []
        )
        store.isAccessibilityGuideDismissed = settings.isAccessibilityGuideDismissed ?? false
        store.ignoreRemoteClipboard = settings.ignoreRemoteClipboard ?? true
        store.fifoCopiesSkipHistory = settings.fifoCopiesSkipHistory ?? false
        if let shortcuts = settings.shortcuts, shortcuts.isValid { store.shortcuts = shortcuts }
        // The recovery limit is not a user edit. Allow unrelated saves while settings are unreadable.
        if !settingsReadable { lastSettings = Settings(store) }
        return store
    }

    private func write(_ data: Data, to name: String) throws {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func checkDirectory() throws {
        if fm.fileExists(atPath: directory.path),
           try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    public func save(_ store: ClipboardStore) throws {
        try checkDirectory()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let history = History(store)
        if let cipher, history != lastHistory {
            try write(cipher.seal(encoder.encode(history)), to: "history.enc")
            lastHistory = history
        }
        let settings = Settings(store)
        if settingsReadable && settings != lastSettings {
            try write(encoder.encode(settings), to: "settings.json")
            lastSettings = settings
        } else if !settingsReadable && settings != lastSettings {
            throw CocoaError(.fileReadCorruptFile)
        }
        if snippetsReadable && store.snippets != lastSnippets {
            try write(encoder.encode(store.snippets), to: "snippets.json")
            lastSnippets = store.snippets
        } else if !snippetsReadable && !store.snippets.isEmpty {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    /// Only after a successful first save. unlink cannot recursively delete directories.
    public func discardLegacyFiles() throws {
        try checkDirectory()
        guard lastHistory != nil, lastSettings != nil, lastSnippets != nil else { return }
        let prefix = "store.json.corrupt-"
        let legacy = try fm.contentsOfDirectory(atPath: directory.path).filter { name in
            name == "store.json" ||
                (name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil)
        }
        guard !legacy.isEmpty else { return }
        guard let bytes = try read("history.enc"), let cipher,
              try decoder.decode(History.self, from: cipher.open(bytes)) == lastHistory
        else { throw CocoaError(.fileReadCorruptFile) }
        for name in legacy {
            let url = directory.appendingPathComponent(name)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            if unlink(url.path) != 0 { throw CocoaError(.fileWriteUnknown) }
        }
    }
}
