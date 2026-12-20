import AppKit
import ClipkyuCore

extension NSMenu {
    @discardableResult
    func command(
        _ title: String, _ action: Selector, _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    fileprivate func submenu(_ menu: NSMenu) {
        addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
    }

    /// Replaces the 定型文 menu. Each snippet item carries its id string as `representedObject`.
    func fillSnippets(_ snippets: [Snippet], commands: SnippetMenuCommands, target: AnyObject?) {
        removeAllItems()
        command("定型文パネルを表示", commands.showPanel).target = target
        addItem(.separator())
        if snippets.isEmpty {
            addItem(withTitle: "定型文はありません", action: nil, keyEquivalent: "").isEnabled = false
        }
        for snippet in snippets {
            let item = command(snippet.menuLabel, commands.paste)
            item.target = target
            item.representedObject = snippet.id.uuidString
            item.toolTip = String(snippet.text.prefix(2000))
        }
        addItem(.separator())
        command("定型文を追加…", commands.add, "n", [.option, .command]).target = target
        command("定型文の管理…", commands.manage, "s", [.option, .command]).target = target
    }
}

struct SnippetMenuCommands {
    let showPanel: Selector
    let paste: Selector
    let add: Selector
    let manage: Selector
}

@MainActor
struct MainMenu {
    let bar = NSMenu()
    let app = NSMenu(title: "Clipkyu")
    let snippets = NSMenu(title: "定型文")
    let window = NSMenu(title: "ウインドウ")
    let help = NSMenu(title: "ヘルプ")
    private let services = NSMenu(title: "サービス")

    init() {
        bar.submenu(app)
        app.command("Clipkyu について", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))

        let file = NSMenu(title: "ファイル")
        bar.submenu(file)
        file.command("閉じる", #selector(NSWindow.performClose(_:)), "w")

        // Leave editing and window commands on the responder chain.
        let edit = NSMenu(title: "編集")
        bar.submenu(edit)
        edit.command("取り消す", NSSelectorFromString("undo:"), "z")
        edit.command("やり直す", NSSelectorFromString("redo:"), "Z")
        edit.addItem(.separator())
        edit.command("カット", #selector(NSText.cut(_:)), "x")
        edit.command("コピー", #selector(NSText.copy(_:)), "c")
        edit.command("ペースト", #selector(NSText.paste(_:)), "v")
        edit.command("すべてを選択", #selector(NSResponder.selectAll(_:)), "a")
        edit.addItem(.separator())
        edit.command("絵文字と記号", #selector(NSApplication.orderFrontCharacterPalette(_:)))

        // Kept apart from the history and queue commands; the app delegate fills it.
        bar.submenu(snippets)

        let view = NSMenu(title: "表示")
        bar.submenu(view)
        view.command("フルスクリーンにする", #selector(NSWindow.toggleFullScreen(_:)), "f", [.control, .command])

        bar.submenu(window)
        window.command("しまう", #selector(NSWindow.performMiniaturize(_:)), "m")
        window.command("すべてしまう", #selector(NSApplication.miniaturizeAll(_:)), "m", [.option, .command])
        window.command("拡大／縮小", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        window.command("すべてを手前に移動", #selector(NSApplication.arrangeInFront(_:)))
        bar.submenu(help)
    }

    func install() {
        app.addItem(.separator())
        app.submenu(services)
        app.addItem(.separator())
        app.command("Clipkyu を隠す", #selector(NSApplication.hide(_:)), "h").target = NSApp
        app.command("ほかを隠す", #selector(NSApplication.hideOtherApplications(_:)), "h", [.option, .command])
        app.command("すべてを表示", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        app.command("Clipkyu を終了", #selector(NSApplication.terminate(_:)), "q")

        NSApp.mainMenu = bar
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }
}
