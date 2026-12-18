import Carbon.HIToolbox
import XCTest
@testable import ClipkyuApp

final class GlobalShortcutsTests: XCTestCase {
    func testCarbonModifierMaskUsesRegistrationFlags() {
        XCTAssertEqual(GlobalShortcuts.carbonModifiers([.control, .option]), UInt32(controlKey | optionKey))
        XCTAssertEqual(GlobalShortcuts.carbonModifiers([.command, .shift]), UInt32(cmdKey | shiftKey))
    }

    func testUSLayoutResolvesDefaultChordAndOtherSupportedKeys() throws {
        let sources = TISCreateInputSourceList(
            [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary, true
        )?.takeRetainedValue() as? [TISInputSource]
        let layout = try XCTUnwrap(sources?.first)
        XCTAssertEqual(GlobalShortcuts.keyCodes(for: "f", in: layout), [UInt32(kVK_ANSI_F)])
        XCTAssertTrue(GlobalShortcuts.keyCodes(for: "1", in: layout).contains(UInt32(kVK_ANSI_1)))
        XCTAssertEqual(GlobalShortcuts.keyCodes(for: " ", in: layout), [UInt32(kVK_Space)])
        XCTAssertTrue(GlobalShortcuts.keyCodes(for: "?", in: layout).isEmpty)
    }
}
