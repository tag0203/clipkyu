import XCTest
@testable import ClipkyuCore

final class SnippetTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func populatedFIFOStore() -> ClipboardStore {
        var store = ClipboardStore(mode: .fifo, maxHistory: 2)
        for (offset, text) in ["A", "B", "C"].enumerated() {
            _ = store.ingest(
                PasteboardSnapshot(text: text, types: ["public.utf8-plain-text"]),
                now: now.addingTimeInterval(TimeInterval(offset))
            )
        }
        return store
    }

    func testAddEditAndDeleteKeepRegistrationOrder() {
        var store = ClipboardStore()
        XCTAssertNil(store.addSnippet(title: "ignored", text: "", now: now))
        XCTAssertTrue(store.snippets.isEmpty)

        let first = store.addSnippet(title: "  挨拶 \n", text: "こんにちは", now: now)
        let second = store.addSnippet(title: "", text: "  余白  ", now: now.addingTimeInterval(5))
        let third = store.addSnippet(title: "署名", text: "名前\n部署", now: now.addingTimeInterval(9))
        XCTAssertEqual(first?.title, "挨拶")
        XCTAssertEqual(first?.text, "こんにちは")
        XCTAssertEqual(first?.createdAt, now)
        XCTAssertEqual(first?.updatedAt, now)
        XCTAssertEqual(second?.text, "  余白  ")
        XCTAssertEqual(store.snippets.map(\.title), ["挨拶", "", "署名"])
        XCTAssertEqual(store.snippets.map(\.id).count, Set(store.snippets.map(\.id)).count)

        let editedAt = now.addingTimeInterval(20)
        let edited = store.updateSnippet(id: first!.id, title: "\n朝の挨拶\n", text: "おはよう", now: editedAt)
        XCTAssertEqual(edited?.title, "朝の挨拶")
        XCTAssertEqual(edited?.text, "おはよう")
        XCTAssertEqual(edited?.createdAt, now)
        XCTAssertEqual(edited?.updatedAt, editedAt)
        XCTAssertEqual(edited?.id, first?.id)
        XCTAssertEqual(store.snippets.map(\.id), [first!.id, second!.id, third!.id])

        store.deleteSnippet(id: second!.id)
        XCTAssertEqual(store.snippets.map(\.text), ["おはよう", "名前\n部署"])
        store.deleteSnippet(id: second!.id)
        XCTAssertEqual(store.snippets.map(\.id), [first!.id, third!.id])
    }

    func testMoveReordersOnlySnippets() {
        var store = populatedFIFOStore()
        let ids = ["A", "B", "C", "D"].map { store.addSnippet(title: $0, text: $0, now: now)!.id }
        let history = store.history
        let queue = store.queue
        let updatedAt = store.snippets.map(\.updatedAt)

        XCTAssertTrue(store.moveSnippet(id: ids[0], to: 2))
        XCTAssertEqual(store.snippets.map(\.title), ["B", "C", "A", "D"])
        XCTAssertTrue(store.moveSnippet(id: ids[3], to: 0))
        XCTAssertEqual(store.snippets.map(\.title), ["D", "B", "C", "A"])
        XCTAssertTrue(store.moveSnippet(id: ids[1], to: 99))
        XCTAssertEqual(store.snippets.map(\.title), ["D", "C", "A", "B"])
        XCTAssertTrue(store.moveSnippet(id: ids[1], to: -3))
        XCTAssertEqual(store.snippets.map(\.title), ["B", "D", "C", "A"])
        XCTAssertTrue(store.moveSnippet(id: ids[2], to: 2))
        XCTAssertEqual(store.snippets.map(\.title), ["B", "D", "C", "A"])

        let before = store
        XCTAssertFalse(store.moveSnippet(id: UUID(), to: 0))
        XCTAssertEqual(store, before)
        XCTAssertEqual(store.history, history)
        XCTAssertEqual(store.queue, queue)
        XCTAssertEqual(Set(store.snippets.map(\.updatedAt)), Set(updatedAt))
    }

    func testRejectedEditsLeaveTheStoreUntouched() {
        var store = populatedFIFOStore()
        let kept = store.addSnippet(title: "残す", text: "本文", now: now)!
        let before = store

        XCTAssertNil(store.addSnippet(title: "空", text: "", now: now.addingTimeInterval(1)))
        XCTAssertNil(store.updateSnippet(id: kept.id, title: "新しい", text: "", now: now.addingTimeInterval(2)))
        XCTAssertNil(store.updateSnippet(id: UUID(), title: "無い", text: "本文", now: now.addingTimeInterval(3)))
        store.deleteSnippet(id: UUID())

        XCTAssertEqual(store, before)
    }

    func testWhitespaceOnlyBodyIsKeptAndBlankLabelIsExplicit() {
        var store = ClipboardStore()
        let blank = store.addSnippet(title: " \n\t", text: " \n\t ", now: now)!
        XCTAssertEqual(blank.title, "")
        XCTAssertEqual(blank.text, " \n\t ")
        XCTAssertEqual(blank.menuLabel, "（空白）")

        let titled = store.addSnippet(title: "一行目\n二行目", text: "本文", now: now)!
        XCTAssertEqual(titled.title, "一行目\n二行目")
        XCTAssertEqual(titled.menuLabel, "一行目 二行目")
        XCTAssertFalse(titled.menuLabel.contains("\n"))

        let long = String(repeating: "あ", count: 80)
        XCTAssertEqual(store.addSnippet(title: "", text: long, now: now)?.menuLabel.count, 60)
        XCTAssertTrue(store.snippets.last?.menuLabel.hasSuffix("…") == true)
        XCTAssertEqual(store.snippets.last?.text, long)
    }

    func testDuplicateBodiesAreSeparateFromHistoryAndFromEachOther() {
        var store = populatedFIFOStore()
        let sharedID = store.history[0].id
        let matching = store.addSnippet(title: "履歴と同じ", text: "C", now: now)!
        let again = store.addSnippet(title: "もう一つ", text: "C", now: now)!
        XCTAssertNotEqual(matching.id, again.id)
        XCTAssertNotEqual(matching.id, sharedID)

        store.deleteHistoryItem(id: sharedID)
        XCTAssertEqual(store.snippets.map(\.id), [matching.id, again.id])
        store.deleteSnippet(id: matching.id)
        XCTAssertEqual(store.history.map(\.text), ["B"])
        XCTAssertEqual(store.snippet(id: again.id)?.text, "C")
    }

    func testSameIdentityInHistoryAndSnippetsDeletesOnlyTheRequestedList() {
        let id = UUID()
        let when = now
        var store = ClipboardStore(
            history: [ClipItem(id: id, text: "共有", createdAt: when)],
            snippets: [Snippet(id: id, title: "定型", text: "共有", createdAt: when, updatedAt: when)]
        )
        store.deleteHistoryItem(id: id)
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertEqual(store.snippets.map(\.title), ["定型"])

        store = ClipboardStore(
            history: [ClipItem(id: id, text: "共有", createdAt: when)],
            snippets: [Snippet(id: id, title: "定型", text: "共有", createdAt: when, updatedAt: when)]
        )
        store.deleteSnippet(id: id)
        XCTAssertEqual(store.history.map(\.text), ["共有"])
        XCTAssertTrue(store.snippets.isEmpty)
    }

    func testHistoryLimitClearAndQueueEditsDoNotTouchSnippets() {
        var store = populatedFIFOStore()
        let snippets = [
            store.addSnippet(title: "1", text: "one", now: now)!,
            store.addSnippet(title: "2", text: "two", now: now)!,
            store.addSnippet(title: "3", text: "three", now: now)!,
        ]
        XCTAssertEqual(store.history.map(\.text), ["C", "B"])
        XCTAssertEqual(store.queue.map(\.text), ["A", "B", "C"])
        let staged = store.stagedID

        store.setMaxHistory(1)
        XCTAssertEqual(store.history.map(\.text), ["C"])
        XCTAssertEqual(store.snippets, snippets)

        store.deleteHistoryItem(id: store.history[0].id)
        store.clearHistory()
        XCTAssertTrue(store.history.isEmpty)
        XCTAssertEqual(store.snippets, snippets)
        XCTAssertEqual(store.stagedID, staged)

        store.clearQueue()
        XCTAssertTrue(store.queue.isEmpty)
        XCTAssertNil(store.stagedID)
        XCTAssertEqual(store.snippets, snippets)

        store.setMode(.filo)
        _ = store.ingest(PasteboardSnapshot(text: "Z", types: ["public.utf8-plain-text"]), now: now)
        _ = store.advanceAfterPaste()
        store.setMode(.normal)
        store.clearHistory()
        XCTAssertEqual(store.snippets, snippets)
        XCTAssertTrue(store.queue(in: .filo).isEmpty)
        XCTAssertTrue(store.history.isEmpty)
    }

    func testInitTrimDropsExtraHistoryButKeepsEverySnippet() {
        let history = (0..<4).map {
            ClipItem(id: UUID(), text: "h\($0)", createdAt: now.addingTimeInterval(TimeInterval($0)))
        }
        let snippets = (0..<3).map {
            Snippet(id: UUID(), title: "s\($0)", text: "body\($0)", createdAt: now, updatedAt: now)
        }
        let store = ClipboardStore(maxHistory: 2, history: history, snippets: snippets)
        XCTAssertEqual(store.history.map(\.text), ["h0", "h1"])
        XCTAssertEqual(store.snippets, snippets)
    }

    func testChoosingASnippetDoesNotMutateHistoryQueueOrSnippets() {
        var store = populatedFIFOStore()
        let snippet = store.addSnippet(title: "定型", text: "貼る文", now: now)!
        let before = store
        XCTAssertEqual(store.snippet(id: snippet.id)?.text, "貼る文")
        XCTAssertNil(store.snippet(id: UUID()))
        XCTAssertTrue(store.chosenPasteSuspendsQueue)
        XCTAssertEqual(store, before)

        store.setMode(.normal)
        XCTAssertFalse(store.chosenPasteSuspendsQueue)
        store.setMode(.fifo)
        store.clearQueue()
        XCTAssertFalse(store.chosenPasteSuspendsQueue)
        XCTAssertEqual(store.snippets, before.snippets)
    }

    func testSnippetPasteSuspendsFIFOAndLIFOEvenWhenTheTextMatchesTheStage() {
        for mode in [ClipMode.fifo, ClipMode.filo] {
            var store = ClipboardStore(mode: mode, maxHistory: 10)
            for (offset, text) in ["A", "B", "C"].enumerated() {
                _ = store.ingest(
                    PasteboardSnapshot(text: text, types: ["public.utf8-plain-text"]),
                    now: now.addingTimeInterval(TimeInterval(offset))
                )
            }
            let staged = store.stagedItem()
            let snippet = store.addSnippet(title: "", text: staged!.text, now: now)!
            let before = store
            XCTAssertTrue(store.chosenPasteSuspendsQueue)

            let ignored = store.ingest(PasteboardSnapshot(
                text: snippet.text,
                types: [ClipboardStore.internalTypeIdentifier, "public.utf8-plain-text"]
            ))
            XCTAssertEqual(ignored.skip, .internalWrite)
            XCTAssertFalse(ignored.historyInserted)
            XCTAssertFalse(ignored.enqueued)
            XCTAssertFalse(ignored.shouldPersist)
            XCTAssertNil(ignored.stage)
            XCTAssertEqual(store, before)

            XCTAssertEqual(
                QueuePastePolicy.decide(
                    mode: store.mode,
                    hasStagedItem: true,
                    stagedText: staged?.text,
                    pastedText: snippet.text,
                    oneShotOverride: store.chosenPasteSuspendsQueue,
                    hasUnobservedChange: false
                ),
                .resumeQueue
            )
            // The same characters without the one-shot would consume the staged item.
            XCTAssertEqual(
                QueuePastePolicy.decide(
                    mode: mode,
                    hasStagedItem: true,
                    stagedText: staged?.text,
                    pastedText: snippet.text,
                    oneShotOverride: false,
                    hasUnobservedChange: false
                ),
                .advance
            )
            XCTAssertEqual(store.queue, before.queue)
            XCTAssertEqual(store.stagedID, staged?.id)
            XCTAssertEqual(store.history, before.history)
            XCTAssertEqual(store.snippets, before.snippets)
        }
    }

    func testSnippetPasteInNormalModeOrAnEmptyQueueDoesNotCreateQueueItems() {
        var store = ClipboardStore(mode: .normal)
        _ = store.ingest(PasteboardSnapshot(text: "履歴", types: ["public.utf8-plain-text"]), now: now)
        let snippet = store.addSnippet(title: "定型", text: "本文\n続き", now: now)!
        XCTAssertFalse(store.chosenPasteSuspendsQueue)
        let ignored = store.ingest(PasteboardSnapshot(
            text: snippet.text,
            types: [ClipboardStore.internalTypeIdentifier]
        ))
        XCTAssertEqual(ignored.skip, .internalWrite)
        XCTAssertEqual(
            QueuePastePolicy.decide(
                mode: .normal,
                hasStagedItem: false,
                stagedText: nil,
                pastedText: snippet.text,
                oneShotOverride: false,
                hasUnobservedChange: false
            ),
            .ignore
        )
        XCTAssertEqual(store.history.map(\.text), ["履歴"])
        XCTAssertTrue(store.queue.isEmpty)
        XCTAssertEqual(store.snippets.map(\.text), ["本文\n続き"])

        store.setMode(.fifo)
        XCTAssertFalse(store.chosenPasteSuspendsQueue)
        XCTAssertEqual(
            QueuePastePolicy.decide(
                mode: .fifo,
                hasStagedItem: false,
                stagedText: nil,
                pastedText: snippet.text,
                oneShotOverride: false,
                hasUnobservedChange: false
            ),
            .ignore
        )
        XCTAssertTrue(store.queue.isEmpty)
    }

    func testARealCopyOfSnippetTextStillEntersHistoryWithoutChangingSnippets() {
        var store = ClipboardStore(mode: .fifo)
        let snippet = store.addSnippet(title: "定型", text: "再利用", now: now)!
        let result = store.ingest(
            PasteboardSnapshot(text: snippet.text, types: ["public.utf8-plain-text"]),
            now: now.addingTimeInterval(1)
        )
        XCTAssertNil(result.skip)
        XCTAssertTrue(result.historyInserted)
        XCTAssertTrue(result.enqueued)
        XCTAssertEqual(store.history.map(\.text), ["再利用"])
        XCTAssertEqual(store.queue.map(\.text), ["再利用"])
        XCTAssertEqual(store.snippets, [snippet])

        let again = store.ingest(
            PasteboardSnapshot(text: snippet.text, types: ["public.utf8-plain-text"]),
            now: now.addingTimeInterval(2)
        )
        XCTAssertFalse(again.historyInserted)
        XCTAssertTrue(again.enqueued)
        XCTAssertEqual(store.snippets, [snippet])
        XCTAssertEqual(store.queue.map(\.text), ["再利用", "再利用"])
    }

    func testDifferentSnippetTextAlsoResumesRatherThanPopping() {
        var store = populatedFIFOStore()
        let snippet = store.addSnippet(title: "", text: "定型だけ", now: now)!
        XCTAssertNotEqual(store.stagedItem()?.text, snippet.text)
        XCTAssertEqual(
            QueuePastePolicy.decide(
                mode: .fifo,
                hasStagedItem: true,
                stagedText: store.stagedItem()?.text,
                pastedText: snippet.text,
                oneShotOverride: true,
                hasUnobservedChange: false
            ),
            .resumeQueue
        )
        let queued = store.queue
        XCTAssertEqual(store.snippets.map(\.text), ["定型だけ"])
        XCTAssertEqual(store.queue, queued)
    }
}
