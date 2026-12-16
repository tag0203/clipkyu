import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ClipkyuCore

/// Observes modifier taps and watches plain ⌘V only in other apps.
///
/// The destination app pastes on keyDown. That press is classified with the modifiers
/// held then. The queue advances synchronously on the matching keyUp, including when
/// Command is released before V. Deferring to a later turn would race a second ⌘V
/// and skip an item. A pasteboard-owner callback was rejected:
/// opening the Edit menu and other clipboard reads would look like a paste and pop
/// the queue. This monitor only sees the shortcut the user actually pressed.
///
/// `addGlobalMonitorForEvents` delivers nothing until Accessibility is granted.
/// The local monitor handles our own shortcuts without feeding the paste tracker.
final class HotkeyMonitor {
    private static let eventMask: NSEvent.EventTypeMask = [
        .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
    ]
    private var monitor: Any?
    private var localMonitor: Any?
    private let globalShortcuts = GlobalShortcuts()
    private var inputSourceObserver: NSObjectProtocol?
    private var doubleTap = ModifierDoubleTap()
    private(set) var unavailableChords: Set<ShortcutAction> = []
    var settings = ShortcutSettings() {
        didSet {
            doubleTap.reset()
            registerChords()
        }
    }
    var onShortcut: ((ShortcutAction) -> Void)?
    private var tracker = PasteHotkeyTracker()
    var onPlainCommandVDown: (() -> Void)?
    var onPlainCommandVUp: (() -> Void)?

    private(set) var isTrusted = false

    init() {
        globalShortcuts.onPress = { [weak self] action in
            self?.doubleTap.reset()
            self?.onShortcut?(action)
        }
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.registerChords()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.eventMask) { [weak self] event in
            if let self, let action = self.shortcutAction(for: event) {
                DispatchQueue.main.async { [weak self] in self?.onShortcut?(action) }
            }
            return event
        }
    }

    deinit {
        if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        stop()
    }

    private func registerChords() {
        unavailableChords = globalShortcuts.register(settings)
    }

    func refresh() {
        isTrusted = AXIsProcessTrusted()
        if isTrusted {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    func openSystemSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ]
        for raw in candidates {
            guard let url = URL(string: raw) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
        NSSound.beep()
    }

    private func startIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.eventMask) { [weak self] event in
            guard let self else { return }
            if let action = self.shortcutAction(for: event) {
                self.onShortcut?(action)
            }
            let phase: KeyPhase
            switch event.type {
            case .keyDown:
                phase = .down
            case .keyUp:
                phase = .up
            default:
                return
            }
            let keyEvent = KeyEvent(phase: phase, chord: self.chord(from: event))
            switch self.tracker.handle(keyEvent) {
            case .pressBegan:
                self.onPlainCommandVDown?()
            case .pressEnded:
                self.onPlainCommandVUp?()
            case .none:
                break
            }
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        tracker = PasteHotkeyTracker()
        doubleTap.reset()
    }

    private func shortcutAction(for event: NSEvent) -> ShortcutAction? {
        let flags = event.modifierFlags
        let modifiers = Set(ShortcutModifier.allCases.filter { modifier in
            switch modifier {
            case .control: return flags.contains(.control)
            case .option: return flags.contains(.option)
            case .shift: return flags.contains(.shift)
            case .command: return flags.contains(.command)
            }
        })
        if event.type == .flagsChanged {
            guard let modifier = modifier(for: event.keyCode), !flags.contains(.function) else {
                doubleTap.reset()
                return nil
            }
            if let tapped = doubleTap.flagsChanged(
                modifier: modifier, keyCode: event.keyCode, held: modifiers, at: event.timestamp
            ) {
                return ShortcutAction.allCases.first { settings.binding(for: $0) == .doubleTap(tapped) }
            }
            return nil
        }
        doubleTap.reset()
        return nil
    }

    private func modifier(for keyCode: UInt16) -> ShortcutModifier? {
        switch Int(keyCode) {
        case kVK_Control, kVK_RightControl: return .control
        case kVK_Option, kVK_RightOption: return .option
        case kVK_Shift, kVK_RightShift: return .shift
        case kVK_Command, kVK_RightCommand: return .command
        default: return nil
        }
    }

    private func chord(from event: NSEvent) -> KeyChord {
        let flags = event.modifierFlags
        return KeyChord(
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            command: flags.contains(.command),
            shift: flags.contains(.shift),
            option: flags.contains(.option),
            control: flags.contains(.control),
            isRepeat: event.isARepeat
        )
    }
}
