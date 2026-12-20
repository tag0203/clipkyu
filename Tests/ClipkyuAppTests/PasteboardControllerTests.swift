import AppKit
import XCTest
@testable import ClipkyuApp

final class PasteboardControllerTests: XCTestCase {
    func testLocalQueueAndShareableSnippetWritesKeepInternalMarker() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let controller = PasteboardController(pasteboard: board)
        for shared in [false, true, false] {
            controller.writeInternal("example", shareable: shared)
            XCTAssertEqual(board.string(forType: .string), "example")
            XCTAssertEqual(board.string(forType: .init("app.clipkyu.internal-write")), "1")
            XCTAssertFalse(controller.hasUnobservedChange)
        }
    }

    func testRemoteCopyIsIgnoredUntilNextLocalCopy() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let controller = PasteboardController(pasteboard: board)
        let unfiltered = PasteboardController(pasteboard: board)
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("same", forType: .string))
        XCTAssertTrue(item.setString("1", forType: .init("com.apple.is-remote-clipboard")))
        board.clearContents()
        XCTAssertTrue(board.writeObjects([item]))

        XCTAssertTrue(controller.hasUnobservedChange)
        XCTAssertNil(controller.snapshot(ignoreRemote: true))
        XCTAssertNil(controller.poll(ignoreRemote: true))
        XCTAssertFalse(controller.hasUnobservedChange)
        XCTAssertNil(controller.snapshot(ignoreRemote: true))
        XCTAssertEqual(board.string(forType: .string), "same")
        XCTAssertEqual(unfiltered.poll(ignoreRemote: false)?.text, "same")
        XCTAssertEqual(unfiltered.snapshot(ignoreRemote: false)?.text, "same")

        board.clearContents()
        XCTAssertTrue(board.setString("same", forType: .string))
        XCTAssertEqual(controller.poll(ignoreRemote: true)?.text, "same")
        XCTAssertNil(controller.poll(ignoreRemote: true))
    }
}
