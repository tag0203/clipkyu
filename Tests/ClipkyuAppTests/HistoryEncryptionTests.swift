import ClipkyuCore
import CryptoKit
import Security
import XCTest
@testable import ClipkyuApp

final class HistoryEncryptionTests: XCTestCase {
    func testPublicKeychainReopensHistoryAndBothQueues() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let pass = UUID().uuidString
        var created: SecKeychain?
        let keychainURL = root.appendingPathComponent("fixture.keychain")
        let status = pass.withCString {
            SecKeychainCreate(keychainURL.path, UInt32(pass.utf8.count), $0, false, nil, &created)
        }
        XCTAssertEqual(status, errSecSuccess)
        let keychain = try XCTUnwrap(created)
        defer { SecKeychainDelete(keychain) }

        let open = { (allowCreation: Bool) in
            try HistoryKey.publicCipher(allowCreation: allowCreation, keychain: keychain)
        }
        XCTAssertThrowsError(try open(false))
        let files = root.appendingPathComponent("history")
        let first = ClipboardFileStore(directory: files, makeCipher: open)
        var expected = first.load()
        XCTAssertTrue(first.notices.isEmpty)
        for mode in [ClipMode.fifo, .filo] {
            _ = expected.setMode(mode)
            _ = expected.ingest(PasteboardSnapshot(text: "fixture secret " + mode.rawValue, types: []))
        }
        try first.save(expected)

        let disk = try Data(contentsOf: files.appendingPathComponent("history.enc"))
        XCTAssertNil(disk.range(of: Data("fixture secret".utf8)))
        let reopened = ClipboardFileStore(directory: files) { allow in
            XCTAssertFalse(allow)
            return try open(allow)
        }
        let actual = reopened.load()
        XCTAssertTrue(reopened.notices.isEmpty)
        XCTAssertEqual(actual.history, expected.history)
        XCTAssertEqual(actual.queue(in: .fifo), expected.queue(in: .fifo))
        XCTAssertEqual(actual.queue(in: .filo), expected.queue(in: .filo))
        XCTAssertEqual(actual.mode, expected.mode)
        XCTAssertEqual(actual.stagedID, expected.stagedID)
    }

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
