import XCTest
@testable import ClipkyuCore

final class ShortcutTests: XCTestCase {
    func testChordRequiresExactModifiersAndIgnoresRepeat() {
        let fifo = ShortcutSettings().fifo
        XCTAssertTrue(fifo.matchesKey("F", modifiers: [.control, .option], isRepeat: false))
        XCTAssertFalse(fifo.matchesKey("f", modifiers: [.control, .option, .shift], isRepeat: false))
        XCTAssertFalse(fifo.matchesKey("f", modifiers: [.option], isRepeat: false))
        XCTAssertFalse(fifo.matchesKey("g", modifiers: [.control, .option], isRepeat: false))
        XCTAssertFalse(fifo.matchesKey("f", modifiers: [.control, .option], isRepeat: true))
    }

    func testSettingsRejectPasteAndDuplicateBindings() {
        var settings = ShortcutSettings()
        settings.history = .chord([.command], "v")
        XCTAssertFalse(settings.isValid)
        settings.history = .chord([.shift], "f")
        XCTAssertFalse(settings.isValid)
        settings.history = settings.fifo
        XCTAssertFalse(settings.isValid)
        settings.history = .disabled
        settings.fifo = .disabled
        XCTAssertTrue(settings.isValid)
    }

    func testSnippetBindingDefaultsAndMustDifferFromOthers() {
        var settings = ShortcutSettings()
        XCTAssertEqual(settings.snippets, .chord([.control, .option], "s"))
        XCTAssertEqual(settings.binding(for: .showSnippets), settings.snippets)
        XCTAssertTrue(settings.isValid)

        settings.snippets = settings.fifo
        XCTAssertFalse(settings.isValid)
        settings.snippets = settings.history
        XCTAssertFalse(settings.isValid)
        settings.snippets = .chord([.command], "v")
        XCTAssertFalse(settings.isValid)
        settings.snippets = .doubleTap(.option)
        XCTAssertTrue(settings.isValid)

        settings.history = .disabled
        settings.fifo = .disabled
        settings.snippets = .disabled
        XCTAssertTrue(settings.isValid)
    }

    func testOlderSettingsWithoutSnippetBindingKeepTheirOwnBindings() throws {
        var older = ShortcutSettings()
        older.history = .chord([.control, .shift], "h")
        older.fifo = .doubleTap(.option)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(older)) as? [String: Any])
        json.removeValue(forKey: "snippets")
        let decoded = try JSONDecoder().decode(
            ShortcutSettings.self, from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertEqual(decoded.history, older.history)
        XCTAssertEqual(decoded.fifo, older.fifo)
        XCTAssertEqual(decoded.snippets, ShortcutSettings().snippets)
        XCTAssertTrue(decoded.isValid)
    }

    func testOlderSettingsUsingTheSnippetDefaultDisableTheSnippetBinding() throws {
        var older = ShortcutSettings()
        older.fifo = ShortcutSettings().snippets
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(older)) as? [String: Any])
        json.removeValue(forKey: "snippets")
        let decoded = try JSONDecoder().decode(
            ShortcutSettings.self, from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertEqual(decoded.fifo, older.fifo)
        XCTAssertEqual(decoded.snippets, .disabled)
        XCTAssertTrue(decoded.isValid)
    }

    func testSavedSnippetBindingRoundTrips() throws {
        var settings = ShortcutSettings()
        settings.snippets = .doubleTap(.shift)
        let decoded = try JSONDecoder().decode(ShortcutSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded, settings)
    }

    func testDoubleTapFiresOnceOnSecondRelease() {
        var detector = ModifierDoubleTap()
        XCTAssertNil(tap(&detector, at: 0))
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 59, held: [.control], at: 0.2))
        XCTAssertEqual(detector.flagsChanged(modifier: .control, keyCode: 59, held: [], at: 0.3), .control)
        XCTAssertNil(tap(&detector, at: 0.4))
        XCTAssertEqual(tap(&detector, at: 0.6), .control)
    }

    func testDoubleTapRejectsLongHoldAndLongGap() {
        var detector = ModifierDoubleTap()
        XCTAssertNil(tap(&detector, at: 0))
        XCTAssertNil(tap(&detector, at: 0.6))
        XCTAssertNil(tap(&detector, at: 0.8, duration: 0.5))
        XCTAssertNil(tap(&detector, at: 1.35))
    }

    func testDoubleTapRejectsInterveningInputAndModifierChords() {
        var detector = ModifierDoubleTap()
        XCTAssertNil(tap(&detector, at: 0))
        detector.reset() // A regular key, mouse, or scroll event.
        XCTAssertNil(tap(&detector, at: 0.2))
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 59, held: [.control], at: 0.4))
        XCTAssertNil(detector.flagsChanged(modifier: .shift, keyCode: 56, held: [.control, .shift], at: 0.42))
        XCTAssertNil(detector.flagsChanged(modifier: .shift, keyCode: 56, held: [.control], at: 0.44))
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 59, held: [], at: 0.46))
        XCTAssertNil(tap(&detector, at: 0.5))
    }

    func testDoubleTapRejectsMismatchedPhysicalRelease() {
        var detector = ModifierDoubleTap()
        XCTAssertNil(tap(&detector, at: 0))
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 59, held: [.control], at: 0.2))
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 62, held: [], at: 0.3))
        XCTAssertNil(tap(&detector, at: 0.4))
    }

    func testFIFOToggleUsesNormalAndPreservesOtherQueueByDefault() {
        var store = ClipboardStore(mode: .filo)
        _ = store.ingest(PasteboardSnapshot(text: "LIFO item", types: []))
        store.setMode(store.mode.togglingFIFO)
        XCTAssertEqual(store.mode, .fifo)
        _ = store.ingest(PasteboardSnapshot(text: "FIFO item", types: []))
        store.setMode(store.mode.togglingFIFO)
        XCTAssertEqual(store.mode, .normal)
        XCTAssertEqual(store.setMode(store.mode.togglingFIFO)?.text, "FIFO item")
        XCTAssertEqual(store.queue(in: .filo).map(\.text), ["LIFO item"])
    }

    private func tap(_ detector: inout ModifierDoubleTap, at time: TimeInterval,
                     duration: TimeInterval = 0.1) -> ShortcutModifier? {
        XCTAssertNil(detector.flagsChanged(modifier: .control, keyCode: 59, held: [.control], at: time))
        return detector.flagsChanged(modifier: .control, keyCode: 59, held: [], at: time + duration)
    }
}
