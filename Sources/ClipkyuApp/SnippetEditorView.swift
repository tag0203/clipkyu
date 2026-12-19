import SwiftUI

enum SnippetEditorOutcome: Equatable {
    case saved
    case emptyText
    case missing
}

struct SnippetEditorView: View {
    @State private var title: String
    @State private var text: String
    @State private var message: String?

    let confirmTitle: String
    let cancel: () -> Void
    let save: (String, String) -> SnippetEditorOutcome

    init(
        title: String,
        text: String,
        confirmTitle: String,
        cancel: @escaping () -> Void,
        save: @escaping (String, String) -> SnippetEditorOutcome
    ) {
        _title = State(initialValue: title)
        _text = State(initialValue: text)
        self.confirmTitle = confirmTitle
        self.cancel = cancel
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("タイトル（省略できます）")
                .font(.headline)
            TextField("一覧に表示する名前", text: $title)
                .textFieldStyle(.roundedBorder)

            Text("本文")
                .font(.headline)
            TextEditor(text: $text)
                .font(.body)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(4)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.35))
                }

            Text("改行も含めて保存します。⌘Return で\(confirmTitle)します。")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let message {
                Text(message)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("キャンセル", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle) {
                    switch save(title, text) {
                    case .saved:
                        message = nil
                    case .emptyText:
                        message = "本文を入力してください。"
                    case .missing:
                        message = "この定型文は見つかりませんでした。"
                    }
                }
                .keyboardShortcut(KeyEquivalent.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(text.isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 460, minHeight: 360)
        .onChange(of: text) { _ in message = nil }
    }
}
