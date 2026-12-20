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
    case showHistory, toggleFIFO, showSnippets
}

public struct ShortcutSettings: Codable, Equatable, Sendable {
    public var history: ShortcutBinding = .doubleTap(.control)
    public var fifo: ShortcutBinding = .chord([.control, .option], "f")
    public var snippets: ShortcutBinding = .chord([.control, .option], "s")

    public init() {}

    /// Keys missing from older saves take their defaults, so adding an action keeps existing bindings.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ShortcutSettings()
        history = try fields.decodeIfPresent(ShortcutBinding.self, forKey: .history) ?? defaults.history
        fifo = try fields.decodeIfPresent(ShortcutBinding.self, forKey: .fifo) ?? defaults.fifo
        snippets = try fields.decodeIfPresent(ShortcutBinding.self, forKey: .snippets) ?? defaults.snippets
        if !isValid, snippets != .disabled {
            snippets = .disabled
        }
    }

    public var isValid: Bool {
        let bindings = ShortcutAction.allCases.map(binding(for:))
        let enabled = bindings.filter { $0 != .disabled }
        return bindings.allSatisfy(\.isValid)
            && enabled.indices.allSatisfy { index in !enabled[..<index].contains(enabled[index]) }
    }

    public func binding(for action: ShortcutAction) -> ShortcutBinding {
        switch action {
        case .showHistory: return history
        case .toggleFIFO: return fifo
        case .showSnippets: return snippets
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
