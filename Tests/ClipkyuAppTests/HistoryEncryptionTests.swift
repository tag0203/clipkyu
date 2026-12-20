import ClipkyuCore
import CryptoKit
import XCTest
@testable import ClipkyuApp

final class HistoryEncryptionTests: XCTestCase {
    func testFreshNonceAndAuthentication() throws {
        let crypto = HistoryEncryption(key: SymmetricKey(size: .bits256))
        let plain = Data("sample clipboard".utf8)
        let bytes = try crypto.seal(plain)
        XCTAssertNotEqual(try crypto.seal(plain), bytes)
        XCTAssertEqual(try crypto.open(bytes), plain)
        XCTAssertThrowsError(try crypto.open(plain))
        XCTAssertThrowsError(try crypto.open(bytes.dropLast()))
        var changed = bytes
        changed[changed.count - 1] ^= 1
        XCTAssertThrowsError(try crypto.open(changed))
    }

    func testOnlyOriginalKeyRestoresHistoryAndFailedLoadNeverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        let files = ClipboardFileStore(directory: dir) { _ in HistoryEncryption(key: key) }
        var original = files.load()
        for mode in [ClipMode.fifo, .filo] {
            original.setMode(mode)
            _ = original.ingest(PasteboardSnapshot(text: "private clip " + mode.rawValue, types: []))
        }
        try files.save(original)
        let url = dir.appendingPathComponent("history.enc")
        let bytes = try Data(contentsOf: url)
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            XCTAssertNil(try Data(contentsOf: file).range(of: Data("private clip".utf8)))
        }
        XCTAssertEqual(files.load(), original)
        for missing in [false, true] {
            let other = ClipboardFileStore(directory: dir) { create in
                XCTAssertFalse(create)
                if missing { throw CocoaError(.fileReadNoPermission) }
                return HistoryEncryption(key: SymmetricKey(size: .bits256))
            }
            var store = other.load()
            XCTAssertTrue(store.history.isEmpty)
            XCTAssertFalse(other.notices.isEmpty)
            _ = store.addSnippet(title: "shared", text: "example")
            try other.save(store)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
            XCTAssertEqual(files.load().history, original.history)
            XCTAssertEqual(files.load().snippets, store.snippets)
        }
    }
}
