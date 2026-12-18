import Foundation

public enum ShortcutModifier: String, CaseIterable, Codable, Sendable {
    case control, option, shift, command

    public var symbol: String {
        switch self {
        case .control: return "⌃"
        case .option: return "⌥"
        case .shift: return "⇧"
        case .command: return "⌘"
        }
    }
}

public enum ShortcutBinding: Codable, Equatable, Sendable {
    case disabled
    case chord(Set<ShortcutModifier>, String)
    case doubleTap(ShortcutModifier)

    public static let keys = "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init) + [" "]

    public var isValid: Bool {
        if case let .chord(modifiers, key) = self {
            return !modifiers.subtracting([.shift]).isEmpty && Self.keys.contains(key)
                && self != .chord([.command], "v")
        }
        return true
    }

    public func matchesKey(_ key: String?, modifiers: Set<ShortcutModifier>, isRepeat: Bool) -> Bool {
        guard !isRepeat, let key else { return false }
        return self == .chord(modifiers, key.lowercased())
    }
}

public enum ShortcutAction: CaseIterable, Sendable {
    case showHistory, toggleFIFO
}

public struct ShortcutSettings: Codable, Equatable, Sendable {
    public var history: ShortcutBinding = .doubleTap(.control)
    public var fifo: ShortcutBinding = .chord([.control, .option], "f")

    public init() {}

    public var isValid: Bool {
        history.isValid && fifo.isValid && (history == .disabled || history != fifo)
    }

    public func binding(for action: ShortcutAction) -> ShortcutBinding {
        switch action {
        case .showHistory: return history
        case .toggleFIFO: return fifo
        }
    }
}

/// A tap must be an isolated press and release of the same physical modifier.
/// The pressed and released snapshots exclude Caps Lock and device-specific bits.
public struct ModifierDoubleTap {
    private static let interval: TimeInterval = 0.35

    private struct Press {
        let modifier: ShortcutModifier
        let keyCode: UInt16
        let time: TimeInterval
    }

    private var down: Press?
    private var firstRelease: Press?

    public init() {}

    public mutating func reset() {
        down = nil
        firstRelease = nil
    }

    public mutating func flagsChanged(
        modifier: ShortcutModifier, keyCode: UInt16,
        held: Set<ShortcutModifier>, at time: TimeInterval
    ) -> ShortcutModifier? {
        if held == [modifier], down == nil {
            if let firstRelease,
               (firstRelease.modifier != modifier || !Self.isQuick(time - firstRelease.time)) {
                self.firstRelease = nil
            }
            down = Press(modifier: modifier, keyCode: keyCode, time: time)
            return nil
        }

        guard held.isEmpty, let press = down, press.keyCode == keyCode,
              press.modifier == modifier, Self.isQuick(time - press.time) else {
            reset()
            return nil
        }
        down = nil
        if firstRelease != nil {
            firstRelease = nil
            return modifier
        }
        firstRelease = Press(modifier: modifier, keyCode: keyCode, time: time)
        return nil
    }

    private static func isQuick(_ elapsed: TimeInterval) -> Bool {
        (0...interval).contains(elapsed)
    }
}

extension ClipMode {
    public var togglingFIFO: ClipMode {
        self == .fifo ? .normal : .fifo
    }
}
