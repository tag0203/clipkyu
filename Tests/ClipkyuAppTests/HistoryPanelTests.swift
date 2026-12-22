import AppKit
import XCTest
@testable import ClipkyuApp

final class HistoryPanelTests: XCTestCase {
    @MainActor
    func testPresentingWhileAppIsHiddenLeavesOtherWindowsHidden() throws {
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        XCTAssertTrue(app.setActivationPolicy(.regular))

        let main = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 320, height: 200),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        main.title = "Main"
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        pump()

        let panel = HistoryPanel()
        defer {
            panel.orderOut(nil)
            if app.isHidden { app.unhide(nil) }
            main.orderOut(nil)
            _ = app.setActivationPolicy(previousPolicy)
        }

        XCTAssertFalse(panel.canHide)

        app.hide(nil)
        pump()
        // The XCTest host is not always a hideable foreground app.
        try XCTSkipIf(!app.isHidden, "This process cannot hide the application")
        XCTAssertFalse(main.isVisible)

        panel.present([PanelItem(id: UUID(), text: "clip")])
        pump()

        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(main.isVisible)
        XCTAssertTrue(app.isHidden)
    }

    @MainActor
    func testPresentingWhileMainWindowIsMiniaturizedOrVisibleKeepsThatState() {
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        XCTAssertTrue(app.setActivationPolicy(.regular))

        let main = NSWindow(
            contentRect: NSRect(x: 40, y: 40, width: 320, height: 200),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        main.title = "Main"
        main.isReleasedWhenClosed = false
        main.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        pump()

        let panel = HistoryPanel()
        defer {
            panel.orderOut(nil)
            if main.isMiniaturized { main.deminiaturize(nil) }
            main.orderOut(nil)
            _ = app.setActivationPolicy(previousPolicy)
        }

        panel.present([PanelItem(id: UUID(), text: "visible")])
        pump()
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(main.isVisible)
        XCTAssertFalse(main.isMiniaturized)
        panel.orderOut(nil)
        pump()

        main.miniaturize(nil)
        pump(0.4)
        XCTAssertTrue(main.isMiniaturized)

        panel.present([PanelItem(id: UUID(), text: "mini")])
        pump()
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(main.isMiniaturized)
    }

    @MainActor
    private func pump(_ seconds: TimeInterval = 0.2) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
