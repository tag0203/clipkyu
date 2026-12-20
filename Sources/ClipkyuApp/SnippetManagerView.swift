import ClipkyuCore
import SwiftUI

/// Lets the menu ask an open manager window to start a new snippet.
final class SnippetManagerRouter: ObservableObject {
    @Published var newSnippetRequest = 0
}

struct SnippetManagerActions {
    var add: (String, String) -> UUID?
    var update: (UUID, String, String) -> Bool
    var delete: (UUID) -> Void
    var move: (UUID, Int) -> Void
    var copy: (UUID) -> Void
}

private enum SnippetSelection: Equatable {
    case existing(UUID)
    case new
}

struct SnippetManagerView: View {
    @ObservedObject var state: ClipboardWindowState
    @ObservedObject var router: SnippetManagerRouter
    let actions: SnippetManagerActions

    @State private var selection: SnippetSelection?
    @State private var draftTitle = ""
    @State private var draftText = ""
    @State private var pendingSelection: SnippetSelection??
    @State private var confirmingDelete = false
    @State private var copiedID: UUID?

    init(state: ClipboardWindowState, router: SnippetManagerRouter, startsNew: Bool, actions: SnippetManagerActions) {
        self.state = state
        self.router = router
        self.actions = actions
        if startsNew {
            _selection = State(initialValue: .new)
        } else if let first = state.snapshot.store.snippets.first {
            _selection = State(initialValue: .existing(first.id))
            _draftTitle = State(initialValue: first.title)
            _draftText = State(initialValue: first.text)
        }
    }

    private var snippets: [Snippet] { state.snapshot.store.snippets }

    private var selectedID: UUID? {
        guard case let .existing(id) = selection else { return nil }
        return id
    }

    private var selectedSnippet: Snippet? {
        selectedID.flatMap { id in snippets.first { $0.id == id } }
    }

    private var isDirty: Bool {
        switch selection {
        case .new:
            return !draftTitle.isEmpty || !draftText.isEmpty
        case .existing:
            guard let snippet = selectedSnippet else { return false }
            return draftTitle != snippet.title || draftText != snippet.text
        case nil:
            return false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 250)
            Divider()
            editor
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 420)
        .onChange(of: snippets) { current in
            if case let .existing(id) = selection, !current.contains(where: { $0.id == id }) {
                load(current.first.map { .existing($0.id) })
            }
        }
        .onChange(of: router.newSnippetRequest) { _ in request(.new) }
        .alert(
            "変更を保存しますか？",
            isPresented: Binding(
                get: { pendingSelection != nil },
                set: { if !$0 { pendingSelection = nil } }
            )
        ) {
            Button("保存") {
                let next = pendingSelection
                pendingSelection = nil
                if save(), let next { load(next) }
            }
            .keyboardShortcut(.defaultAction)
            Button("保存しない", role: .destructive) {
                let next = pendingSelection
                pendingSelection = nil
                if let next { load(next) }
            }
            Button("キャンセル", role: .cancel) { pendingSelection = nil }
        } message: {
            Text("保存しないと、編集中の内容は失われます。")
        }
        .alert("この定型文を削除しますか？", isPresented: $confirmingDelete) {
            Button("キャンセル", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("削除", role: .destructive, action: deleteSelection)
        } message: {
            Text("削除した定型文は復元できません。履歴とキューは変わりません。")
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { selectedID },
                set: { id in if let id { request(.existing(id)) } }
            )) {
                if selection == .new {
                    sidebarRow(title: draftTitle.isEmpty ? "新しい定型文" : draftTitle, preview: draftText)
                        .listRowBackground(Color.accentColor.opacity(0.18))
                }
                ForEach(snippets) { snippet in
                    sidebarRow(title: snippet.menuLabel, preview: snippet.title.isEmpty ? nil : snippet.text)
                        .tag(snippet.id)
                }
                .onMove { offsets, destination in
                    guard let from = offsets.first else { return }
                    actions.move(snippets[from].id, destination > from ? destination - 1 : destination)
                }
            }
            .listStyle(.sidebar)

            Divider()
            HStack(spacing: 4) {
                Button {
                    request(.new)
                } label: {
                    Label("定型文を追加", systemImage: "plus")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 22)
                }
                .help("定型文を追加")
                Button {
                    if selection == .new { load(snippets.first.map { .existing($0.id) }) } else { confirmingDelete = true }
                } label: {
                    Label("定型文を削除", systemImage: "minus")
                        .labelStyle(.iconOnly)
                        .frame(width: 24, height: 22)
                }
                .disabled(selection == nil)
                .help("定型文を削除")
                Spacer()
                Text("\(snippets.count) 件")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .frame(height: 32)
        }
    }

    private func sidebarRow(title: String, preview: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .lineLimit(1)
            if let preview, !preview.isEmpty {
                Text(verbatim: MenuText.preview(preview))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var editor: some View {
        if selection == nil {
            VStack(spacing: 8) {
                Image(systemName: "text.quote")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.secondary)
                Text(snippets.isEmpty ? "定型文はまだありません" : "定型文を選んでください")
                    .font(.headline)
                Text("＋で、よく使うテキストを登録できます。")
                    .foregroundStyle(.secondary)
                Button("定型文を追加") { request(.new) }
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("タイトル（省略できます）")
                    .font(.headline)
                TextField("メニューに表示する名前", text: $draftTitle)
                    .textFieldStyle(.roundedBorder)
                Text("本文")
                    .font(.headline)
                TextEditor(text: $draftText)
                    .font(.body)
                    .padding(4)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.35))
                    }
                Text(footnote)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    if selection != .new {
                        Button("削除…", role: .destructive) { confirmingDelete = true }
                    }
                    Spacer()
                    if let snippet = selectedSnippet {
                        Button(copiedID == snippet.id ? "コピー済み" : "クリップボードにコピー") {
                            actions.copy(snippet.id)
                            copiedID = snippet.id
                        }
                        .disabled(isDirty)
                        .help(isDirty ? "保存してからコピーできます" : "クリップボードにコピー")
                    }
                    Button(selection == .new ? "追加" : "保存") { _ = save() }
                        .keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(draftText.isEmpty || !isDirty)
                }
            }
            .padding(20)
        }
    }

    private var footnote: String {
        if draftText.isEmpty { return "本文を入力してください。改行もそのまま保存します。" }
        if let snippet = selectedSnippet, !isDirty {
            let updated = snippet.updatedAt.formatted(.dateTime.month().day().hour().minute())
            return "改行もそのまま保存します。最終更新 \(updated)"
        }
        return "改行もそのまま保存します。⌘S で保存します。"
    }

    private func request(_ next: SnippetSelection) {
        guard next != selection else { return }
        if isDirty {
            pendingSelection = .some(next)
        } else {
            load(next)
        }
    }

    private func load(_ next: SnippetSelection?) {
        selection = next
        switch next {
        case let .existing(id):
            let snippet = snippets.first { $0.id == id }
            draftTitle = snippet?.title ?? ""
            draftText = snippet?.text ?? ""
        case .new, nil:
            draftTitle = ""
            draftText = ""
        }
    }

    @discardableResult
    private func save() -> Bool {
        switch selection {
        case .new:
            guard let id = actions.add(draftTitle, draftText) else { return false }
            load(.existing(id))
            return true
        case let .existing(id):
            guard actions.update(id, draftTitle, draftText) else { return false }
            load(.existing(id))
            return true
        case nil:
            return false
        }
    }

    private func deleteSelection() {
        guard case let .existing(id) = selection,
              let index = snippets.firstIndex(where: { $0.id == id }) else { return }
        let remaining = snippets.filter { $0.id != id }
        actions.delete(id)
        let next = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)]
        load(next.map { .existing($0.id) })
    }
}
