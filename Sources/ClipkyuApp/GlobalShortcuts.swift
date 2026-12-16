import Carbon.HIToolbox
import ClipkyuCore
import Foundation
import os

/// Registers only explicit key chords with macOS, which consumes them before
/// ordinary key dispatch. Modifier taps still use AppKit's event monitors.
final class GlobalShortcuts {
    private static let signature: OSType = 0x436C7079 // Clpy
    private let log = Logger(subsystem: "app.clipkyu.Clipkyu", category: "shortcuts")
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 0
    private var registrations: [UInt32: (ref: EventHotKeyRef, action: ShortcutAction)] = [:]
    private var pressed: Set<UInt32> = []
    var onPress: ((ShortcutAction) -> Void)?

    init() {
        var events = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            return shortcuts.handle(event)
        }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if result != noErr {
            log.error("Could not install global shortcut handler (OSStatus \(result))")
        }
    }

    deinit {
        unregisterAll()
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ settings: ShortcutSettings) -> Set<ShortcutAction> {
        unregisterAll()
        var unavailable: Set<ShortcutAction> = []
        for action in ShortcutAction.allCases {
            guard case let .chord(modifiers, key) = settings.binding(for: action) else { continue }
            let codes = Self.keyCodes(for: key)
            guard handler != nil, !codes.isEmpty else {
                log.error("No global shortcut handler or layout key for \(String(describing: action), privacy: .public)")
                unavailable.insert(action)
                continue
            }
            for code in codes {
                nextID &+= 1
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: Self.signature, id: nextID)
                let result = RegisterEventHotKey(
                    code, Self.carbonModifiers(modifiers), id, GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &ref
                )
                if result == noErr, let ref {
                    registrations[id.id] = (ref, action)
                } else {
                    log.error("Could not register \(String(describing: action), privacy: .public) (OSStatus \(result))")
                }
            }
            if !registrations.values.contains(where: { $0.action == action }) {
                unavailable.insert(action)
            }
        }
        return unavailable
    }

    private func unregisterAll() {
        for registration in registrations.values { UnregisterEventHotKey(registration.ref) }
        registrations.removeAll()
        pressed.removeAll()
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        let result = GetEventParameter(
            event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id
        )
        guard result == noErr, id.signature == Self.signature, let registration = registrations[id.id] else {
            return OSStatus(eventNotHandledErr)
        }
        if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
            pressed.remove(id.id)
        } else if pressed.insert(id.id).inserted {
            onPress?(registration.action)
        }
        return noErr
    }

    static func carbonModifiers(_ modifiers: Set<ShortcutModifier>) -> UInt32 {
        var flags = 0
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }

    static func keyCodes(for key: String) -> [UInt32] {
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() {
            let codes = keyCodes(for: key, in: source)
            if !codes.isEmpty { return codes }
        }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return []
        }
        return keyCodes(for: key, in: source)
    }

    static func keyCodes(for key: String, in source: TISInputSource) -> [UInt32] {
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return []
        }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        defer { withExtendedLifetime(data) {} }
        guard let bytes = CFDataGetBytePtr(data) else { return [] }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        return (0..<128).compactMap { code in
            var deadKeyState: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 8)
            let result = UCKeyTranslate(
                layout, UInt16(code), UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, characters.count, &length, &characters
            )
            guard result == noErr, String(decoding: characters.prefix(length), as: UTF16.self).lowercased() == key
            else { return nil }
            return UInt32(code)
        }
    }
}
