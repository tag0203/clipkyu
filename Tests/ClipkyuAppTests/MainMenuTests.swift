import AppKit
import ClipkyuCore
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

    @MainActor
    func testSnippetMenuSitsAfterEditAndHasUniqueShortcuts() throws {
        let menus = MainMenu()
        XCTAssertEqual(menus.bar.items.compactMap(\.submenu?.title),
                       ["Clipkyu", "ファイル", "編集", "定型文", "表示", "ウインドウ", "ヘルプ"])
        let commands = SnippetMenuCommands(
            showPanel: #selector(NSApplication.arrangeInFront(_:)),
            paste: #selector(NSText.paste(_:)),
            add: #selector(NSText.selectAll(_:)),
            manage: #selector(NSText.copy(_:))
        )

        menus.snippets.fillSnippets([], commands: commands, target: nil)
        let empty = try XCTUnwrap(menus.snippets.items.first { $0.title == "定型文はありません" })
        XCTAssertFalse(empty.isEnabled)

        let greeting = Snippet(title: "挨拶", text: "こんにちは")
        let untitled = Snippet(text: "名前\n部署")
        menus.snippets.fillSnippets([greeting, untitled], commands: commands, target: nil)
        let pastes = menus.snippets.items.filter { $0.action == commands.paste }
        XCTAssertEqual(pastes.map(\.title), ["挨拶", untitled.menuLabel])
        XCTAssertEqual(pastes.compactMap { $0.representedObject as? String },
                       [greeting.id.uuidString, untitled.id.uuidString])
        XCTAssertTrue(pastes.allSatisfy { $0.keyEquivalent.isEmpty })
        XCTAssertFalse(menus.snippets.items.contains { $0.title == "定型文はありません" })

        let items = menus.bar.items.flatMap { $0.submenu?.items ?? [] }
        func check(_ action: Selector, _ key: String) {
            let matches = items.filter { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == [.command, .option] }
            XCTAssertEqual(matches.map(\.action), [action], key)
        }
        check(commands.add, "n")
        check(commands.manage, "s")
        XCTAssertEqual(menus.snippets.items.first?.action, commands.showPanel)
        XCTAssertEqual(menus.snippets.items.first?.keyEquivalent, "")
    }
}
