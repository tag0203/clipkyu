import ClipkyuCore
import SwiftUI

struct ShortcutSettingsView: View {
    @State private var history: BindingEditor
    @State private var fifo: BindingEditor
    @State private var saveFailed = false

    let isTrusted: Bool
    let cancel: () -> Void
    let save: (ShortcutSettings) -> Bool

    init(settings: ShortcutSettings, isTrusted: Bool, cancel: @escaping () -> Void,
         save: @escaping (ShortcutSettings) -> Bool) {
        _history = State(initialValue: BindingEditor(settings.history))
        _fifo = State(initialValue: BindingEditor(settings.fifo))
        self.isTrusted = isTrusted
        self.cancel = cancel
        self.save = save
    }

    private var settings: ShortcutSettings {
        var result = ShortcutSettings()
        result.history = history.binding
        result.fifo = fifo.binding
        return result
    }

    private var validationMessage: String? {
        if !settings.history.isValid || !settings.fifo.isValid {
            return "⌃・⌥・⌘ のいずれかを含めてください。⌘V は貼り付けに使われます。"
        }
        if !settings.isValid {
            return "履歴と FIFO には異なるショートカットを設定してください。"
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            editor("履歴を表示", value: $history)
            Divider()
            editor("FIFO を切り替え", value: $fifo)

            if let validationMessage {
                Text(validationMessage).foregroundStyle(.red)
            }
            if saveFailed {
                Text("設定を保存できませんでした。").foregroundStyle(.red)
            }
            if !isTrusted {
                Text("ほかのアプリから使うにはアクセシビリティの許可が必要です。")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("初期値に戻す") {
                    let defaults = ShortcutSettings()
                    history = BindingEditor(defaults.history)
                    fifo = BindingEditor(defaults.fifo)
                }
                Spacer()
                Button("キャンセル", action: cancel).keyboardShortcut(.cancelAction)
                Button("保存") { saveFailed = !save(settings) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!settings.isValid)
            }
        }
        .padding(24)
        .frame(width: 490)
    }

    private func editor(_ title: String, value: Binding<BindingEditor>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Picker("押し方", selection: value.kind) {
                Text("同時押し").tag(BindingEditor.Kind.chord)
                Text("修飾キーを2回").tag(BindingEditor.Kind.doubleTap)
                Text("無効").tag(BindingEditor.Kind.disabled)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            switch value.kind.wrappedValue {
            case .disabled:
                EmptyView()
            case .doubleTap:
                Picker("修飾キー", selection: value.tap) {
                    ForEach(ShortcutModifier.allCases, id: \.self) { modifier in
                        Text(modifier.symbol + " " + modifier.rawValue.capitalized).tag(modifier)
                    }
                }
            case .chord:
                HStack {
                    ForEach(ShortcutModifier.allCases, id: \.self) { modifier in
                        Toggle(modifier.symbol, isOn: Binding(
                            get: { value.modifiers.wrappedValue.contains(modifier) },
                            set: { enabled in
                                if enabled { value.modifiers.wrappedValue.insert(modifier) }
                                else { value.modifiers.wrappedValue.remove(modifier) }
                            }
                        ))
                        .accessibilityLabel(modifier.rawValue.capitalized)
                    }
                    Picker("キー", selection: value.key) {
                        ForEach(ShortcutBinding.keys, id: \.self) { key in
                            Text(key == " " ? "Space" : key.uppercased()).tag(key)
                        }
                    }
                }
            }
        }
    }
}

private struct BindingEditor {
    enum Kind { case disabled, chord, doubleTap }

    var kind: Kind
    var modifiers: Set<ShortcutModifier> = [.control, .option]
    var key = "f"
    var tap: ShortcutModifier = .control

    init(_ binding: ShortcutBinding) {
        switch binding {
        case .disabled:
            kind = .disabled
        case let .chord(modifiers, key):
            kind = .chord
            self.modifiers = modifiers
            self.key = key
        case .doubleTap(let tap):
            kind = .doubleTap
            self.tap = tap
        }
    }

    var binding: ShortcutBinding {
        switch kind {
        case .disabled: return .disabled
        case .chord: return .chord(modifiers, key)
        case .doubleTap: return .doubleTap(tap)
        }
    }
}
