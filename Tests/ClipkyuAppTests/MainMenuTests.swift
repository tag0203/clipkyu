import AppKit
import XCTest
@testable import ClipkyuApp

final class MainMenuTests: XCTestCase {
    @MainActor
    func testStandardShortcuts() throws {
        let application = NSApplication.shared
        let previous = (application.mainMenu, application.servicesMenu, application.windowsMenu, application.helpMenu)
        defer {
            application.mainMenu = previous.0
            application.servicesMenu = previous.1
            application.windowsMenu = previous.2
            application.helpMenu = previous.3
        }
        let menus = MainMenu()
        menus.install()
        XCTAssertTrue(application.windowsMenu === menus.window)
        XCTAssertTrue(application.helpMenu === menus.help)
        XCTAssertEqual(application.servicesMenu?.title, "サービス")

        let items = menus.bar.items.flatMap { $0.submenu?.items ?? [] }
        func check(_ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
            let matches = items.filter { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == modifiers }
            XCTAssertEqual(matches.count, 1, key)
            XCTAssertEqual(matches.first?.action, action)
        }
        check(#selector(NSApplication.hide(_:)), "h")
        check(#selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        check(#selector(NSWindow.performClose(_:)), "w")
        check(#selector(NSWindow.performMiniaturize(_:)), "m")
        check(#selector(NSApplication.miniaturizeAll(_:)), "m", [.command, .option])
        check(#selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        check(#selector(NSApplication.terminate(_:)), "q")
        check(#selector(NSText.copy(_:)), "c")
        XCTAssertNil(items.first { $0.action == #selector(NSText.copy(_:)) }?.target)
    }
}
