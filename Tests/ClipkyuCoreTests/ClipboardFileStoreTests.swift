import XCTest
@testable import ClipkyuCore

final class ClipboardFileStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("clipkyu-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        super.tearDown()
    }

    func testIgnoreRemoteClipboardDefaultsOnAndPersistsOptOut() throws {
        let url = directory.appendingPathComponent("store.json")
        let files = ClipboardFileStore(url: url)
        var store = ClipboardStore()
        XCTAssertTrue(store.ignoreRemoteClipboard)
        store.ignoreRemoteClipboard = false
        try files.save(store)
        XCTAssertEqual(files.load(), .loaded(store))

        var previous = PersistedClipboard(store: store)
        previous.ignoreRemoteClipboard = nil
        try JSONEncoder().encode(previous).write(to: url)
        store.ignoreRemoteClipboard = true
        XCTAssertEqual(files.load(), .loaded(store))
    }

    func testShortcutSettingsRoundTripAndFallbackPreserveHistory() throws {
        let url = directory.appendingPathComponent("store.json")
        let files = ClipboardFileStore(url: url)
        var store = ClipboardStore()
        _ = store.ingest(
            PasteboardSnapshot(text: "Existing clip", types: []),
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
        store.shortcuts.history = .chord([.control, .shift], " ")
        store.shortcuts.fifo = .doubleTap(.option)
        try files.save(store)
        XCTAssertEqual(files.load(), .loaded(store))

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        store.shortcuts = ShortcutSettings()
        json.removeValue(forKey: "shortcuts")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertEqual(files.load(), .loaded(store))

        json["shortcuts"] = ["history": "unrecognized format"]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertEqual(files.load(), .loaded(store))
    }

    func testRoundTripPreservesHistoryQueueModeAndStage() throws {
        let url = directory.appendingPathComponent("store.json")
        let files = ClipboardFileStore(url: url)
        var fixture = ClipboardStore(mode: .fifo, maxHistory: 25)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        _ = fixture.ingest(PasteboardSnapshot(text: "A", types: ["public.utf8-plain-text"]), now: t0)
        _ = fixture.ingest(
            PasteboardSnapshot(text: "B", types: ["public.utf8-plain-text"]),
            now: Date(timeIntervalSince1970: 1_700_000_001)
        )
        fixture.setMode(.filo)
        _ = fixture.ingest(PasteboardSnapshot(text: "C", types: []), now: t0)
        fixture.setClearsQueueOnExit(true, for: .fifo)
        fixture.setMode(.fifo)

        try files.save(fixture)
        guard case .loaded(let loaded) = files.load() else {
            return XCTFail("expected a loaded store")
        }
        XCTAssertEqual(loaded, fixture)

        let data = try Data(contentsOf: url)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 2)
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(raw.contains("\"fifo\""))
        XCTAssertTrue(raw.contains("25"))
        XCTAssertFalse(raw.contains("secret-should-not-be-here"))

        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)
        let mode = (permissions[.posixPermissions] as? NSNumber)?.intValue ?? -1
        XCTAssertEqual(mode & 0o777, 0o600)
    }

    func testVersionOneQueueMigratesToItsSavedModeOrFIFOFromNormal() throws {
        let files = ClipboardFileStore(url: directory.appendingPathComponent("store.json"))
        let id = "11111111-1111-1111-1111-111111111111"
        for mode in ClipMode.allCases {
            let raw = """
                {
                  "version": 1,
                  "mode": "\(mode.rawValue)",
                  "maxHistory": 25,
                  "history": [{"id":"22222222-2222-2222-2222-222222222222","text":"History","createdAt":1700000000}],
                  "queue": [{"id":"\(id)","text":"Saved clip","createdAt":1700000000}],
                  "stagedID": \(mode == .normal ? "null" : "\"\(id)\"")
                }
                """
            try Data(raw.utf8).write(to: files.url)
            guard case .loaded(let loaded) = files.load() else {
                return XCTFail("expected legacy data to load in mode \(mode)")
            }
            XCTAssertEqual(loaded.mode, mode)
            XCTAssertEqual(loaded.maxHistory, 25)
            XCTAssertEqual(loaded.history.map(\.text), ["History"])
            XCTAssertEqual(loaded.queue(in: .fifo).map(\.text), mode == .filo ? [] : ["Saved clip"])
            XCTAssertEqual(loaded.queue(in: .filo).map(\.text), mode == .filo ? ["Saved clip"] : [])
            XCTAssertEqual(loaded.stagedID, mode == .normal ? nil : UUID(uuidString: id))
            XCTAssertTrue(loaded.snippets.isEmpty)
            XCTAssertFalse(loaded.clearsQueueOnExit(.fifo))
            XCTAssertFalse(loaded.clearsQueueOnExit(.filo))

            try files.save(loaded)
            XCTAssertEqual(files.load(), .loaded(loaded))
        }
    }

    func testMissingFileCreatesANewStore() {
        let url = directory.appendingPathComponent("missing.json")
        let outcome = ClipboardFileStore(url: url).load()
        guard case .createdNew(let store) = outcome else {
            return XCTFail("expected a new store")
        }
        XCTAssertEqual(store, ClipboardStore())
    }

    func testAccessibilityGuideDefaultsToVisibleAndSavesDismissal() throws {
        let files = ClipboardFileStore(url: directory.appendingPathComponent("store.json"))
        var previous = PersistedClipboard(store: ClipboardStore())
        previous.isAccessibilityGuideDismissed = nil
        try ClipboardFileStore.makeEncoder().encode(previous).write(to: files.url)

        guard case .loaded(var store) = files.load() else {
            return XCTFail("expected a store without the accessibility preference to load")
        }
        XCTAssertFalse(store.isAccessibilityGuideDismissed)

        store.isAccessibilityGuideDismissed = true
        try files.save(store)
        XCTAssertEqual(files.load(), .loaded(store))

        store.isAccessibilityGuideDismissed = false
        try files.save(store)
        XCTAssertEqual(files.load(), .loaded(store))
    }

    func testHistoryDeletionsStayDeletedAfterReloadWithoutChangingQueue() throws {
        for mode in ClipMode.allCases {
            let url = directory.appendingPathComponent("\(mode.rawValue).json")
            let files = ClipboardFileStore(url: url)
            var store = ClipboardStore(mode: .fifo, maxHistory: 25)
            for (index, text) in ["A", "B", "A"].enumerated() {
                _ = store.ingest(
                    PasteboardSnapshot(text: text, types: ["public.utf8-plain-text"]),
                    now: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
                )
            }
            store.setMode(mode)
            let before = store
            try files.save(store)

            let deletedID = store.history[0].id
            store.deleteHistoryItem(id: deletedID)
            try files.save(store)
            guard case .loaded(let afterDelete) = ClipboardFileStore(url: url).load() else {
                return XCTFail("expected a loaded store after individual deletion")
            }
            XCTAssertEqual(afterDelete, store)
            XCTAssertNil(afterDelete.historyItem(id: deletedID))
            XCTAssertEqual(afterDelete.history, Array(before.history.dropFirst()))
            XCTAssertEqual(afterDelete.queue, before.queue)
            XCTAssertEqual(afterDelete.stagedID, before.stagedID)

            store = afterDelete
            store.clearHistory()
            try files.save(store)
            guard case .loaded(var afterClear) = ClipboardFileStore(url: url).load() else {
                return XCTFail("expected a loaded store after clearing history")
            }
            XCTAssertEqual(afterClear, store)
            XCTAssertTrue(afterClear.history.isEmpty)
            XCTAssertEqual(afterClear.queue, before.queue)
            XCTAssertEqual(afterClear.stagedID, before.stagedID)
            XCTAssertEqual(afterClear.mode, before.mode)
            XCTAssertEqual(afterClear.maxHistory, before.maxHistory)

            // Startup restaging and internal pasteboard writes cannot restore deleted history.
            if let staged = afterClear.restage() {
                _ = afterClear.ingest(PasteboardSnapshot(
                    text: staged.text,
                    types: [ClipboardStore.internalTypeIdentifier]
                ))
            }
            XCTAssertTrue(afterClear.history.isEmpty)
            XCTAssertEqual(afterClear.queue, before.queue)
        }
    }

    func testCorruptFileIsMovedAsideAndReset() throws {
        let url = directory.appendingPathComponent("store.json")
        try Data("not json".utf8).write(to: url)
        let outcome = ClipboardFileStore(url: url).load()
        guard case .resetAfterCorruptFile(let store, let backup) = outcome else {
            return XCTFail("expected a reset")
        }
        XCTAssertEqual(store, ClipboardStore())
        let backupURL = try XCTUnwrap(backup)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try String(contentsOf: backupURL, encoding: .utf8), "not json")
    }

    func testLoadTrimsHistoryToTheSavedMaximum() throws {
        let url = directory.appendingPathComponent("store.json")
        let items = (0..<4).map {
            ClipItem(id: UUID(), text: "n\($0)", createdAt: Date(timeIntervalSince1970: Double($0)))
        }
        let oversized = ClipboardStore(maxHistory: 4, history: items)
        var persisted = PersistedClipboard(store: oversized)
        persisted.maxHistory = 2
        let data = try ClipboardFileStore.makeEncoder().encode(persisted)
        try data.write(to: url)
        guard case .loaded(let loaded) = ClipboardFileStore(url: url).load() else {
            return XCTFail("expected a loaded store")
        }
        XCTAssertEqual(loaded.maxHistory, 2)
        XCTAssertEqual(loaded.history.map(\.text), ["n0", "n1"])
    }

    func testSnippetsRoundTripAndSurviveClearingHistory() throws {
        let url = directory.appendingPathComponent("store.json")
        let files = ClipboardFileStore(url: url)
        var store = ClipboardStore(mode: .fifo, maxHistory: 2)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for (offset, text) in ["A", "B", "C"].enumerated() {
            _ = store.ingest(
                PasteboardSnapshot(text: text, types: ["public.utf8-plain-text"]),
                now: now.addingTimeInterval(TimeInterval(offset))
            )
        }
        let body = "名前\n部署"
        let snippet = try XCTUnwrap(store.addSnippet(title: " 署名 ", text: body, now: now))
        XCTAssertEqual(snippet.title, "署名")
        XCTAssertEqual(store.history.map(\.text), ["C", "B"])

        try files.save(store)
        guard case .loaded(let loaded) = files.load() else {
            return XCTFail("expected snippets to load")
        }
        XCTAssertEqual(loaded, store)
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(raw.contains("\"snippets\""))
        XCTAssertTrue(raw.contains("名前\\n部署"))
        XCTAssertEqual(loaded.snippets.map(\.text), [body])

        var cleared = loaded
        cleared.clearHistory()
        cleared.setMaxHistory(1)
        try files.save(cleared)
        guard case .loaded(let afterClear) = ClipboardFileStore(url: url).load() else {
            return XCTFail("expected a reload after clearing history")
        }
        XCTAssertEqual(afterClear, cleared)
        XCTAssertTrue(afterClear.history.isEmpty)
        XCTAssertEqual(afterClear.snippets, loaded.snippets)
        XCTAssertEqual(afterClear.queue, loaded.queue)
        XCTAssertEqual(afterClear.stagedID, loaded.stagedID)
        XCTAssertEqual(afterClear.maxHistory, 1)

        var reordered = afterClear
        let second = try XCTUnwrap(reordered.addSnippet(title: "挨拶", text: "こんにちは", now: now))
        reordered.moveSnippet(id: second.id, to: 0)
        try files.save(reordered)
        guard case .loaded(let afterMove) = ClipboardFileStore(url: url).load() else {
            return XCTFail("expected a reload after reordering snippets")
        }
        XCTAssertEqual(afterMove.snippets.map(\.title), ["挨拶", "署名"])
    }

    func testMissingOrUnreadableSnippetsDoNotDropHistory() throws {
        let url = directory.appendingPathComponent("store.json")
        let files = ClipboardFileStore(url: url)
        var store = ClipboardStore(mode: .filo)
        let now = Date(timeIntervalSince1970: 1_700_000_100)
        _ = store.ingest(PasteboardSnapshot(text: "残る履歴", types: ["public.utf8-plain-text"]), now: now)
        _ = store.addSnippet(title: "消える読み", text: "本文", now: now)
        try files.save(store)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json.removeValue(forKey: "snippets")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        guard case .loaded(let missing) = files.load() else {
            return XCTFail("expected a file without snippets to load")
        }
        XCTAssertTrue(missing.snippets.isEmpty)
        XCTAssertEqual(missing.history.map(\.text), ["残る履歴"])
        XCTAssertEqual(missing.queue.map(\.text), ["残る履歴"])
        XCTAssertEqual(missing.mode, .filo)

        json["snippets"] = "not-an-array"
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        guard case .loaded(let unreadable) = files.load() else {
            return XCTFail("expected a bad snippets field to be ignored")
        }
        XCTAssertTrue(unreadable.snippets.isEmpty)
        XCTAssertEqual(unreadable.history.map(\.text), ["残る履歴"])
        XCTAssertEqual(unreadable.queue(in: .filo).map(\.text), ["残る履歴"])
        XCTAssertEqual(unreadable.stagedID, missing.stagedID)
    }
}
