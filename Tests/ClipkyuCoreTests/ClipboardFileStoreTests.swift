import XCTest
@testable import ClipkyuCore

// CryptoKit integration is tested by ClipkyuAppTests. This fixture also runs on Linux.
private struct FixtureCipher: HistoryCipher {
    func seal(_ data: Data) throws -> Data { Data(data.reversed()) }
    func open(_ data: Data) throws -> Data { Data(data.reversed()) }
}

final class ClipboardFileStoreTests: XCTestCase {
    private var directory: URL!
    private var files: ClipboardFileStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        files = ClipboardFileStore(directory: directory) { _ in FixtureCipher() }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func testFreshStoreAndPreferences() throws {
        var store = files.load()
        XCTAssertEqual(store, ClipboardStore())
        XCTAssertTrue(files.notices.isEmpty)
        store.ignoreRemoteClipboard = false
        store.isAccessibilityGuideDismissed = true
        store.fifoCopiesSkipHistory = true
        store.shortcuts.history = .chord([.control, .shift], " ")
        store.shortcuts.fifo = .doubleTap(.option)
        store.setClearsQueueOnExit(true, for: .fifo)
        store.setMaxHistory(25)
        try files.save(store)
        XCTAssertEqual(files.load(), store)
        for name in ["history.enc", "snippets.json", "settings.json"] {
            let attrs = try FileManager.default.attributesOfItem(atPath: url(name).path)
            XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        }
    }

    func testBothQueuesStageAndHistoryDeletionRoundTrip() throws {
        var store = files.load()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for mode in [ClipMode.fifo, .filo] {
            store.setMode(mode)
            for text in ["first", "second", "second"] {
                _ = store.ingest(PasteboardSnapshot(text: text, types: []), now: now)
            }
        }
        try files.save(store)
        XCTAssertEqual(files.load(), store)
        store.deleteHistoryItem(id: store.history[0].id)
        try files.save(store)
        XCTAssertEqual(files.load(), store)
        store.clearHistory()
        try files.save(store)
        XCTAssertEqual(files.load(), store)
        XCTAssertEqual(store.queue.count, 3)
    }

    func testSnippetsCanBeSharedWithoutHistoryOrSettings() throws {
        var store = files.load()
        store.setMode(.fifo)
        _ = store.ingest(PasteboardSnapshot(text: "private clip", types: []))
        _ = store.addSnippet(title: "署名", text: "名前\n部署")
        let second = try XCTUnwrap(store.addSnippet(title: "挨拶", text: "こんにちは"))
        store.moveSnippet(id: second.id, to: 0)
        try files.save(store)
        let bytes = try Data(contentsOf: url("snippets.json"))
        XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("こんにちは"))
        let other = url("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        try bytes.write(to: other.appendingPathComponent("snippets.json"))
        let copy = ClipboardFileStore(directory: other) { _ in FixtureCipher() }.load()
        XCTAssertEqual(copy.snippets, store.snippets)
        XCTAssertTrue(copy.history.isEmpty)
        XCTAssertTrue(copy.queue(in: .fifo).isEmpty)
        store.clearHistory()
        try files.save(store)
        XCTAssertEqual(files.load().snippets, store.snippets)
    }

    func testUnreadableSnippetFileRemainsUntouched() throws {
        let bad = Data("invalid".utf8)
        try bad.write(to: url("snippets.json"))
        var store = files.load()
        XCTAssertFalse(files.notices.isEmpty)
        _ = store.ingest(PasteboardSnapshot(text: "clip", types: []))
        try files.save(store)
        _ = store.addSnippet(title: "", text: "draft")
        XCTAssertThrowsError(try files.save(store))
        XCTAssertEqual(try Data(contentsOf: url("snippets.json")), bad)
        XCTAssertEqual(files.load().history.map(\.text), ["clip"])
    }

    func testLegacyCleanupIsNarrowAndRequiresNewSave() throws {
        let legacy = Data(#"{"version":2,"maxHistory":9,"fifo":{"clearsOnExit":true},"history":[{"text":"old"}],"snippets":[{"text":"old"}]}"#.utf8)
        let backup = "store.json.corrupt-" + UUID().uuidString
        for name in ["store.json", backup, "store.json.corrupt-other"] {
            try legacy.write(to: url(name))
        }
        let store = files.load()
        XCTAssertEqual(store.maxHistory, 9)
        XCTAssertTrue(store.clearsQueueOnExit(.fifo))
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertTrue(store.snippets.isEmpty)
        try files.discardLegacyFiles()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url("store.json").path))
        try files.save(store)
        try files.discardLegacyFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url("store.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url(backup).path))
        XCTAssertEqual(try Data(contentsOf: url("store.json.corrupt-other")), legacy)
    }

    func testUnavailableLimitPreservesHistoryAcrossStartupSaveAndRecovery() throws {
        var store = files.load()
        store.setMaxHistory(100)
        for index in 0..<80 {
            _ = store.ingest(PasteboardSnapshot(text: "clip \(index)", types: []))
        }
        try files.save(store)
        let settingsURL = url("settings.json")
        let original = try Data(contentsOf: settingsURL)
        let history = try Data(contentsOf: url("history.enc"))

        let cases: [String?] = [nil, "{", "{}", #"{"maxHistory":0}"#, #"{"maxHistory":"bad"}"#]
        for contents in cases {
            if let contents {
                try Data(contents.utf8).write(to: settingsURL)
            } else {
                try FileManager.default.removeItem(at: settingsURL)
            }
            let loaded = files.load()
            XCTAssertEqual(loaded.history.count, 80, contents ?? "missing")
            try files.save(loaded)
            XCTAssertEqual(try Data(contentsOf: url("history.enc")), history)
            if let contents, !files.notices.isEmpty {
                XCTAssertEqual(try Data(contentsOf: settingsURL), Data(contents.utf8))
            }
            try original.write(to: settingsURL)
            XCTAssertEqual(files.load().history, store.history)
        }
    }

    func testMissingFIFOSkipHistorySettingKeepsTraditionalRecording() throws {
        let store = files.load()
        XCTAssertFalse(store.fifoCopiesSkipHistory)
        try files.save(store)
        try Data(#"{"maxHistory":50}"#.utf8).write(to: url("settings.json"))
        var loaded = files.load()
        XCTAssertFalse(loaded.fifoCopiesSkipHistory)
        loaded.setMode(.fifo)
        _ = loaded.ingest(PasteboardSnapshot(text: "clip", types: []))
        XCTAssertEqual(loaded.history.map(\.text), ["clip"])
        XCTAssertEqual(loaded.queue.map(\.text), ["clip"])
    }

    func testFIFOSkipHistoryRoundTripsAndDoesNotWriteQueuedTextAsHistory() throws {
        var store = files.load()
        store.setMode(.fifo)
        _ = store.ingest(PasteboardSnapshot(text: "already recorded", types: []))
        store.fifoCopiesSkipHistory = true
        _ = store.ingest(PasteboardSnapshot(text: "queue only", types: []))
        try files.save(store)

        let loaded = files.load()
        XCTAssertTrue(loaded.fifoCopiesSkipHistory)
        XCTAssertEqual(loaded.history.map(\.text), ["already recorded"])
        XCTAssertEqual(loaded.queue(in: .fifo).map(\.text), ["already recorded", "queue only"])
        let settings = try String(contentsOf: url("settings.json"), encoding: .utf8)
        XCTAssertTrue(settings.contains("fifoCopiesSkipHistory"))
        XCTAssertFalse(settings.contains("queue only"))
    }

    func testSmallerSharedLimitTrimsLoadedHistory() throws {
        var store = files.load()
        for text in ["one", "two"] { _ = store.ingest(PasteboardSnapshot(text: text, types: [])) }
        try files.save(store)
        try Data(#"{"maxHistory":1}"#.utf8).write(to: url("settings.json"))
        let loaded = files.load()
        try files.save(loaded)
        XCTAssertEqual(files.load().history.map(\.text), ["two"])
    }

    func testDamagedHistoryPreventsLegacyCleanup() throws {
        try Data("{}".utf8).write(to: url("store.json"))
        let store = files.load()
        try files.save(store)
        let bad = Data("damaged".utf8)
        try bad.write(to: url("history.enc"))
        XCTAssertThrowsError(try files.discardLegacyFiles())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url("store.json").path))
        let newSession = files.load()
        XCTAssertFalse(files.notices.isEmpty)
        try files.save(newSession)
        XCTAssertEqual(try Data(contentsOf: url("history.enc")), bad)
    }

    func testNoKeyDoesNotWritePlaintextOrDiscardLegacy() throws {
        try Data("{}".utf8).write(to: url("store.json"))
        let locked = ClipboardFileStore(directory: directory) { create in
            XCTAssertTrue(create)
            throw CocoaError(.fileReadNoPermission)
        }
        var store = locked.load()
        _ = store.ingest(PasteboardSnapshot(text: "private clip", types: []))
        try locked.save(store)
        try locked.discardLegacyFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url("history.enc").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url("store.json").path))
        for name in ["settings.json", "snippets.json"] {
            XCTAssertFalse(try String(contentsOf: url(name), encoding: .utf8).contains("private clip"))
        }
    }
}
