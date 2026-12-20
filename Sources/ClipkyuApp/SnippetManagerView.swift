import AppKit
import ClipkyuCore
import SwiftUI

enum SnippetSaveOutcome {
    case saved(UUID)
    case rejected
    case writeFailed
}

enum SnippetManagerConfirmIntent {
    case close
    case terminate
}

/// Shared with the AppKit window so close / quit confirmation and menu commands can see the draft.
final class SnippetManagerRouter: ObservableObject {
    @Published var newSnippetRequest = 0
    @Published var confirmationRequest = 0
    @Published private(set) var isDirty = false
    private(set) var confirmationIntent: SnippetManagerConfirmIntent = .close

    private var saveDraft: (() -> Bool)?
    private var discardDraft: (() -> Void)?

    func bind(isDirty: Bool, save: @escaping () -> Bool, discard: @escaping () -> Void) {
        if self.isDirty != isDirty { self.isDirty = isDirty }
        saveDraft = save
        discardDraft = discard
    }

    func unbind() {
        isDirty = false
        saveDraft = nil
        discardDraft = nil
    }

    /// Asks the SwiftUI view to show the same save/discard/cancel alert used for selection changes.
    func requestConfirmation(for intent: SnippetManagerConfirmIntent) {
        confirmationIntent = intent
        confirmationRequest += 1
    }

    @discardableResult
    func save() -> Bool { saveDraft?() ?? true }

    func discard() { discardDraft?() }
}

struct SnippetManagerActions {
    var add: (String, String) -> SnippetSaveOutcome
    var update: (UUID, String, String) -> SnippetSaveOutcome
    var delete: (UUID) -> Void
    var move: (UUID, Int) -> Void
    var copy: (UUID) -> Void
}

private enum SnippetSelection: Equatable {
    case existing(UUID)
    case new
}

/// After the save/discard alert, switch selection, close the window, or finish quitting.
private enum PendingDecision: Equatable {
    case select(SnippetSelection?)
    case close
    case terminate
}

struct SnippetManagerView: View {
    @ObservedObject var state: ClipboardWindowState
    @ObservedObject var router: SnippetManagerRouter
    let actions: SnippetManagerActions
    let requestClose: () -> Void

    @State private var selection: SnippetSelection?
    @State private var draftTitle = ""
    @State private var draftText = ""
    @State private var pending: PendingDecision?
    @State private var confirmingDelete = false
    @State private var copiedID: UUID?
    @State private var writeFailed = false

    init(
        state: ClipboardWindowState,
        router: SnippetManagerRouter,
        startsNew: Bool,
        actions: SnippetManagerActions,
        requestClose: @escaping () -> Void = {}
    ) {
        self.state = state
        self.router = router
        self.actions = actions
        self.requestClose = requestClose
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
        .onChange(of: router.confirmationRequest) { _ in
            guard isDirty else { return }
            pending = router.confirmationIntent == .terminate ? .terminate : .close
        }
        .onChange(of: isDirty) { _ in bindRouter() }
        .onAppear(perform: bindRouter)
        .onDisappear { router.unbind() }
        .alert(
            "変更を保存しますか？",
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { cancelPending() } }
            )
        ) {
            Button("保存") {
                let decision = pending
                pending = nil
                guard save() else {
                    cancel(decision)
                    return
                }
                apply(decision)
            }
            .keyboardShortcut(.defaultAction)
            Button("保存しない", role: .destructive) {
                let decision = pending
                pending = nil
                discardDraft()
                apply(decision)
            }
            Button("キャンセル", role: .cancel) { cancelPending() }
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
                if writeFailed || state.snapshot.saveFailed {
                    Text("ローカル保存に失敗しました。もう一度保存してください。")
                        .foregroundStyle(.red)
                }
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

    private func bindRouter() {
        router.bind(isDirty: isDirty, save: { save() }, discard: discardDraft)
    }

    private func request(_ next: SnippetSelection) {
        guard next != selection else { return }
        if isDirty {
            pending = .select(next)
        } else {
            load(next)
        }
    }

    private func apply(_ decision: PendingDecision?) {
        switch decision {
        case let .select(next):
            load(next)
        case .close:
            requestClose()
        case .terminate:
            NSApp.reply(toApplicationShouldTerminate: true)
        case nil:
            break
        }
    }

    private func cancelPending() {
        let decision = pending
        pending = nil
        cancel(decision)
    }

    private func cancel(_ decision: PendingDecision?) {
        if decision == .terminate {
            NSApp.reply(toApplicationShouldTerminate: false)
        }
    }

    private func load(_ next: SnippetSelection?) {
        writeFailed = false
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
        bindRouter()
    }

    private func discardDraft() {
        switch selection {
        case .new, nil:
            load(snippets.first.map { .existing($0.id) })
        case .existing:
            load(selection)
        }
    }

    @discardableResult
    private func save() -> Bool {
        writeFailed = false
        let outcome: SnippetSaveOutcome
        switch selection {
        case .new:
            outcome = actions.add(draftTitle, draftText)
        case let .existing(id):
            outcome = actions.update(id, draftTitle, draftText)
        case nil:
            return false
        }
        switch outcome {
        case let .saved(id):
            load(.existing(id))
            return true
        case .rejected:
            return false
        case .writeFailed:
            writeFailed = true
            bindRouter()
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
