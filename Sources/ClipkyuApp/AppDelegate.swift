import AppKit
import ClipkyuCore
import SwiftUI
import os

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let log = Logger(subsystem: "app.clipkyu.Clipkyu", category: "app")
    private let pasteboard = PasteboardController()
    private let hotkeys = HotkeyMonitor()
    private let fileStore: ClipboardFileStore
    private var store: ClipboardStore
    private var window: NSWindow?
    private var shortcutSettingsWindow: NSWindow?
    private var snippetEditor: NSWindow?
    private let snippetMenu = NSMenu(title: "定型文")
    private var displayedSnippets: [Snippet] = []
    private var builtSnippetMenu = false
    private lazy var historyPanel: HistoryPanel = {
        let panel = HistoryPanel()
        panel.onCopy = { [weak self] in self?.selectHistory($0) }
        return panel
    }()
    private lazy var windowState = ClipboardWindowState(snapshot: makeSnapshot())
    private var timer: Timer?
    private var oneShotOverride = false
    /// Decision and staged id frozen on ⌘V key-down. Key-up applies this, not the pasteboard then.
    private var pendingPaste: PastePressCapture?
    private var saveFailed = false
    private var startupNotice: String?

    override init() {
        let files = ClipboardFileStore(url: ClipboardFileStore.defaultURL())
        fileStore = files
        switch files.load() {
        case .loaded(let loaded), .createdNew(let loaded):
            store = loaded
            startupNotice = nil
        case .resetAfterCorruptFile(let loaded, _):
            store = loaded
            startupNotice = "保存データが壊れていたため、退避して空の状態で起動しました。"
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let staged = store.restage() {
            pasteboard.writeInternal(staged.text)
        }
        persist()

        hotkeys.settings = store.shortcuts
        hotkeys.onShortcut = { [weak self] action in
            guard let self, !(NSApp.isActive && self.shortcutSettingsWindow?.isKeyWindow == true) else { return }
            switch action {
            case .showHistory: self.showHistory(nil)
            case .toggleFIFO: self.toggleFIFO(nil)
            }
        }
        hotkeys.onPlainCommandVDown = { [weak self] in
            self?.captureCommandV()
        }
        hotkeys.onPlainCommandVUp = { [weak self] in
            self?.handleCommandV()
        }
        hotkeys.refresh()
        startTimer()
        installMainMenu()
        showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let window, !window.isVisible || window.isMiniaturized else { return true }
        revealWindow(window)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        persist()
    }

    private func startTimer() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.pollPasteboard()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func pollPasteboard() {
        hotkeys.refresh()
        defer { refreshWindow() }
        guard let result = ingestPasteboardChange() else { return }
        if let stage = result.stage {
            pasteboard.writeInternal(stage.text)
        }
        if result.shouldPersist {
            persist()
        }
    }

    private func ingestPasteboardChange() -> IngestResult? {
        guard let snapshot = pasteboard.poll(ignoreRemote: store.ignoreRemoteClipboard) else { return nil }
        let result = store.ingest(snapshot)
        guard result.skip == nil else { return nil }
        oneShotOverride = false
        return result
    }

    private func captureCommandV() {
        guard let snapshot = pasteboard.snapshot(ignoreRemote: store.ignoreRemoteClipboard) else {
            pendingPaste = nil
            return
        }
        let staged = store.stagedItem()
        pendingPaste = QueuePastePolicy.capture(
            changeCount: pasteboard.changeCount,
            mode: store.mode,
            stagedID: staged?.id,
            stagedText: staged?.text,
            pasteboardText: snapshot.text,
            oneShotOverride: oneShotOverride,
            hasUnobservedChange: pasteboard.hasUnobservedChange
        )
    }

    private func handleCommandV() {
        let pending = pendingPaste
        pendingPaste = nil
        guard let pending else { return }
        switch pending.decision {
        case .ingestFirst:
            oneShotOverride = false
            pollPasteboard()
        case .resumeQueue:
            oneShotOverride = false
            if let stage = store.stagedItem() {
                pasteboard.writeInternal(stage.text)
            }
        case .advance:
            oneShotOverride = false
            if let next = store.advanceAfterPaste(of: pending.stagedID) {
                pasteboard.writeInternal(next.text)
            }
            persist()
            refreshWindow()
        case .ignore:
            break
        }
    }

    private func selectMode(_ mode: ClipMode) {
        guard mode != store.mode else { return }
        // A copy made before the mode switch belongs to the outgoing mode.
        _ = ingestPasteboardChange()
        pendingPaste = nil
        oneShotOverride = false
        if let stage = store.setMode(mode) {
            pasteboard.writeInternal(stage.text)
        }
        persist()
        refreshWindow()
    }

    private func setClearsQueueOnExit(_ enabled: Bool, for mode: ClipMode) {
        store.setClearsQueueOnExit(enabled, for: mode)
        persist()
        refreshWindow()
    }

    private func selectHistory(_ id: UUID) {
        pollPasteboard()
        guard let item = store.historyItem(id: id) else { return }
        pasteChosenText(item.text)
    }

    private func selectSnippet(_ id: UUID) {
        pollPasteboard()
        guard let snippet = store.snippet(id: id) else { return }
        pasteChosenText(snippet.text)
    }

    /// Puts chosen history or snippet text on the pasteboard for the next ⌘V.
    /// The internal marker keeps it out of history and both queues. When a queue
    /// item is staged, that one paste does not pop the queue, even if the text matches.
    private func pasteChosenText(_ text: String) {
        pasteboard.writeInternal(text)
        oneShotOverride = store.chosenPasteSuspendsQueue
    }

    private func clearQueue() {
        _ = ingestPasteboardChange()
        store.clearQueue()
        pendingPaste = nil
        oneShotOverride = false
        persist()
        refreshWindow()
    }

    private func deleteHistory(_ id: UUID) {
        store.deleteHistoryItem(id: id)
        persist()
        refreshWindow()
    }

    private func clearHistory() {
        store.clearHistory()
        persist()
        refreshWindow()
    }

    private func deleteSnippet(_ id: UUID) {
        guard store.snippet(id: id) != nil else { return }
        store.deleteSnippet(id: id)
        persist()
        refreshWindow()
    }

    @objc private func addSnippet(_ sender: Any?) {
        presentSnippetEditor(id: nil)
    }

    @objc private func manageSnippets(_ sender: Any?) {
        windowState.side = .snippets
        if let window {
            revealWindow(window)
        }
    }

    @objc private func pasteSnippetFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let id = UUID(uuidString: raw) else { return }
        selectSnippet(id)
    }

    private func presentSnippetEditor(id: UUID?) {
        let existing = id.flatMap { store.snippet(id: $0) }
        if id != nil && existing == nil { return }
        snippetEditor?.close()
        let editor = NSWindow(
            contentRect: .zero,
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        editor.title = existing == nil ? "定型文を追加" : "定型文を編集"
        editor.isReleasedWhenClosed = false
        let confirmTitle = existing == nil ? "追加" : "保存"
        editor.contentViewController = NSHostingController(rootView: SnippetEditorView(
            title: existing?.title ?? "",
            text: existing?.text ?? "",
            confirmTitle: confirmTitle,
            cancel: { [weak editor] in editor?.close() },
            save: { [weak self, weak editor] title, text in
                guard let self else { return .missing }
                if text.isEmpty { return .emptyText }
                let wrote: Bool
                if let id {
                    wrote = self.store.updateSnippet(id: id, title: title, text: text) != nil
                    if !wrote { return .missing }
                } else {
                    wrote = self.store.addSnippet(title: title, text: text) != nil
                    if !wrote { return .emptyText }
                }
                self.windowState.side = .snippets
                self.persist()
                self.refreshWindow()
                editor?.close()
                return .saved
            }
        ))
        editor.contentMinSize = NSSize(width: 460, height: 360)
        editor.setContentSize(NSSize(width: 480, height: 400))
        editor.center()
        snippetEditor = editor
        editor.makeKeyAndOrderFront(nil)
    }

    private func selectMaxHistory(_ value: Int) {
        store.setMaxHistory(value)
        persist()
        refreshWindow()
    }

    private func requestAccess() {
        hotkeys.requestPermission()
        hotkeys.refresh()
        refreshWindow()
    }

    private func setAccessibilityGuideDismissed(_ dismissed: Bool) {
        store.isAccessibilityGuideDismissed = dismissed
        persist()
        refreshWindow()
    }

    @objc private func showHistory(_ sender: Any?) {
        pollPasteboard()
        historyPanel.present(store.history)
    }

    @objc private func toggleFIFO(_ sender: Any?) {
        selectMode(store.mode.togglingFIFO)
    }

    @objc private func showShortcutSettings(_ sender: Any?) {
        if let existing = shortcutSettingsWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let settingsWindow = NSWindow(
            contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        settingsWindow.title = "ショートカット設定"
        settingsWindow.isReleasedWhenClosed = false
        settingsWindow.contentViewController = NSHostingController(rootView: ShortcutSettingsView(
            settings: store.shortcuts,
            state: windowState,
            requestAccess: { [weak self] in self?.requestAccess() },
            openSystemSettings: { [weak self] in self?.hotkeys.openSystemSettings() },
            cancel: { [weak settingsWindow] in settingsWindow?.close() },
            save: { [weak self, weak settingsWindow] in
                guard let self else { return .writeFailed }
                var updated = self.store
                updated.shortcuts = $0
                self.hotkeys.settings = updated.shortcuts
                let unavailable = self.hotkeys.unavailableChords
                guard unavailable.isEmpty else {
                    self.hotkeys.settings = self.store.shortcuts
                    self.refreshWindow()
                    return .unavailable(unavailable)
                }
                do {
                    try self.fileStore.save(updated)
                } catch {
                    self.hotkeys.settings = self.store.shortcuts
                    self.saveFailed = true
                    self.refreshWindow()
                    return .writeFailed
                }
                self.store = updated
                self.saveFailed = false
                self.refreshWindow()
                settingsWindow?.close()
                return .saved
            }
        ))
        settingsWindow.center()
        shortcutSettingsWindow = settingsWindow
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    @objc private func showAccessibilityGuide(_ sender: Any?) {
        guard !hotkeys.isTrusted else { return }
        setAccessibilityGuideDismissed(false)
        if let window {
            revealWindow(window)
        }
    }

    @objc private func toggleIgnoreRemoteClipboard(_ sender: Any?) {
        store.ignoreRemoteClipboard.toggle()
        persist()
        refreshWindow()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleIgnoreRemoteClipboard(_:)) {
            menuItem.state = store.ignoreRemoteClipboard ? .on : .off
            return true
        }
        guard menuItem.action == #selector(showAccessibilityGuide(_:)) else { return true }
        menuItem.title = hotkeys.isTrusted ? "アクセシビリティ許可済み" : "アクセシビリティの案内を表示"
        return !hotkeys.isTrusted && store.isAccessibilityGuideDismissed
    }

    private func revealWindow(_ window: NSWindow) {
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }

    private func persist() {
        do {
            try fileStore.save(store)
            saveFailed = false
        } catch {
            saveFailed = true
            log.error("Could not write the local clipboard store")
        }
    }

    private func refreshWindow() {
        let snapshot = makeSnapshot()
        if snapshot != windowState.snapshot {
            windowState.snapshot = snapshot
        }
        rebuildSnippetMenu()
    }

    private func makeSnapshot() -> ClipboardWindowState.Snapshot {
        ClipboardWindowState.Snapshot(
            store: store,
            accessibilityTrusted: hotkeys.isTrusted,
            unavailableChords: hotkeys.unavailableChords,
            saveFailed: saveFailed,
            notice: startupNotice
        )
    }

    private func showWindow() {
        let minimumSize = NSSize(width: 800, height: 520)
        let content = ClipboardWindow(
            state: windowState,
            selectMode: { [weak self] in self?.selectMode($0) },
            copyHistory: { [weak self] in self?.selectHistory($0) },
            deleteHistory: { [weak self] in self?.deleteHistory($0) },
            clearHistory: { [weak self] in self?.clearHistory() },
            copySnippet: { [weak self] in self?.selectSnippet($0) },
            editSnippet: { [weak self] in self?.presentSnippetEditor(id: $0) },
            deleteSnippet: { [weak self] in self?.deleteSnippet($0) },
            addSnippet: { [weak self] in self?.presentSnippetEditor(id: nil) },
            clearQueue: { [weak self] in self?.clearQueue() },
            setClearsQueueOnExit: { [weak self] enabled, mode in
                self?.setClearsQueueOnExit(enabled, for: mode)
            },
            selectMaxHistory: { [weak self] in self?.selectMaxHistory($0) },
            requestAccess: { [weak self] in self?.requestAccess() },
            openShortcutSettings: { [weak self] in self?.showShortcutSettings(nil) },
            openSettings: { [weak self] in self?.hotkeys.openSystemSettings() },
            dismissAccessibilityGuide: { [weak self] in self?.setAccessibilityGuideDismissed(true) }
        )
        // The hosting controller derives the window's minimum from its root view.
        .frame(minWidth: minimumSize.width, minHeight: minimumSize.height)
        let initialSize = NSSize(width: 960, height: 620)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Clipkyu"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentViewController = NSHostingController(rootView: content)
        window.contentMinSize = minimumSize
        window.setContentSize(initialSize)
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showMainWindow(_ sender: Any?) {
        if let window { revealWindow(window) }
    }

    @objc private func showClipkyuHelp(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Clipkyu の使い方"
        alert.informativeText = """
        履歴
        「Clipkyu」メニューから履歴パネルを開き、↑ ↓ で選んで Return でコピーします。Esc で閉じます。

        定型文
        メインウインドウの「定型文」、または「Clipkyu › 定型文」から登録します。選ぶとクリップボードに載るので、⌘V で貼り付けます。履歴やキューとは別に保存されます。

        貼り付けキュー
        FIFO は古い順、LIFO は新しい順に、切り替え後のコピーを貼り付けます。ほかのアプリで ⌘V を押すたびにキューを進めるには、アクセシビリティの許可が必要です。

        ショートカット
        ⌘, で履歴パネルと FIFO のキーを設定できます。⌘1 でメインウインドウを再表示できます。
        """
        alert.addButton(withTitle: "閉じる")
        alert.runModal()
    }

    private func rebuildSnippetMenu() {
        guard !builtSnippetMenu || displayedSnippets != store.snippets else { return }
        builtSnippetMenu = true
        displayedSnippets = store.snippets
        snippetMenu.removeAllItems()
        if store.snippets.isEmpty {
            let empty = snippetMenu.addItem(withTitle: "定型文はありません", action: nil, keyEquivalent: "")
            empty.isEnabled = false
        } else {
            for snippet in store.snippets {
                let item = snippetMenu.addItem(
                    withTitle: snippet.menuLabel,
                    action: #selector(pasteSnippetFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = snippet.id.uuidString
                item.toolTip = String(snippet.text.prefix(2000))
            }
        }
        snippetMenu.addItem(.separator())
        snippetMenu.addItem(withTitle: "定型文を追加…", action: #selector(addSnippet(_:)), keyEquivalent: "")
            .target = self
        snippetMenu.addItem(withTitle: "定型文を管理…", action: #selector(manageSnippets(_:)), keyEquivalent: "")
            .target = self
    }

    @MainActor private func installMainMenu() {
        let menus = MainMenu()
        let app = menus.app
        app.addItem(.separator())
        app.command("ショートカット設定…", #selector(showShortcutSettings(_:)), ",").target = self
        app.addItem(.separator())
        app.command("履歴パネルを表示", #selector(showHistory(_:))).target = self
        app.command("FIFO を切り替え", #selector(toggleFIFO(_:))).target = self
        let snippets = NSMenuItem(title: "定型文", action: nil, keyEquivalent: "")
        snippets.submenu = snippetMenu
        app.addItem(snippets)
        rebuildSnippetMenu()
        app.addItem(.separator())
        app.command("ほかのデバイスからのコピーを無視", #selector(toggleIgnoreRemoteClipboard(_:))).target = self
        app.command("アクセシビリティの案内を表示", #selector(showAccessibilityGuide(_:))).target = self

        menus.window.command("メインウインドウを表示", #selector(showMainWindow(_:)), "1").target = self
        menus.help.command("Clipkyu ヘルプ", #selector(showClipkyuHelp(_:)), "?").target = self
        menus.install()
    }
}
