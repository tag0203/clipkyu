import AppKit
import ClipkyuCore
import SwiftUI

enum ClipboardSide: Equatable {
    case history
    case snippets
}

final class ClipboardWindowState: ObservableObject {
    struct Snapshot: Equatable {
        var store: ClipboardStore
        var accessibilityTrusted: Bool
        var unavailableChords: Set<ShortcutAction>
        var saveFailed: Bool
        var notice: String?
    }

    @Published var snapshot: Snapshot
    /// Which list the left pane shows. Not persisted; the menu can switch it.
    @Published var side: ClipboardSide = .history

    init(snapshot: Snapshot) {
        self.snapshot = snapshot
    }
}

struct ClipboardWindow: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var state: ClipboardWindowState
    let selectMode: (ClipMode) -> Void
    let copyHistory: (UUID) -> Void
    let deleteHistory: (UUID) -> Void
    let clearHistory: () -> Void
    let copySnippet: (UUID) -> Void
    let editSnippet: (UUID) -> Void
    let deleteSnippet: (UUID) -> Void
    let addSnippet: () -> Void
    let clearQueue: () -> Void
    let setClearsQueueOnExit: (Bool, ClipMode) -> Void
    let selectMaxHistory: (Int) -> Void
    let requestAccess: () -> Void
    let openShortcutSettings: () -> Void
    let openSettings: () -> Void
    let dismissAccessibilityGuide: () -> Void

    @State private var copiedID: UUID?
    @State private var confirmingClearHistory = false
    @State private var snippetPendingDelete: Snippet?
    @State private var showingQueueSettings = false

    private let rowInset: CGFloat = 12
    private let rowTrailingInset = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) + 4

    private var store: ClipboardStore { state.snapshot.store }
    private var palette: ClipboardPalette { ClipboardPalette(dark: colorScheme == .dark, mode: store.mode) }

    var body: some View {
        VStack(spacing: 16) {
            header

            if let notice = state.snapshot.notice {
                noticeBanner(notice)
            }
            if state.snapshot.saveFailed {
                noticeBanner("ローカル保存に失敗しました。")
            }

            GeometryReader { bounds in
                HStack(spacing: 16) {
                    listPane
                        .frame(maxWidth: .infinity)
                    queuePane
                        .frame(width: min(440, max(262, bounds.size.width * 0.38)))
                }
            }
            if !state.snapshot.accessibilityTrusted && !store.isAccessibilityGuideDismissed {
                accessibilityGuide
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background {
            LinearGradient(
                colors: palette.canvasColors,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()
        }
        .tint(palette.accent)
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "clipboard")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(palette.dark ? Color.black : .white)
                .frame(width: 46, height: 46)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            Text("Clipkyu")
                .font(.system(size: 29, weight: .semibold))
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 16)

            VStack(alignment: .leading, spacing: 5) {
                Text("貼り付けモード")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Picker("貼り付けモード", selection: Binding(get: { store.mode }, set: selectMode)) {
                    Text("通常").tag(ClipMode.normal)
                    Text("FIFO（古い順）").tag(ClipMode.fifo)
                    Text("LIFO（新しい順）").tag(ClipMode.filo)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 316)
            }

            Button(action: openShortcutSettings) {
                Label("ショートカット設定", systemImage: "keyboard")
            }
            .help("ショートカット設定を開く（⌘,）")
        }
        .padding(.horizontal, 2)
    }

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                sectionTitle(
                    state.side == .history ? "履歴" : "定型文",
                    icon: state.side == .history ? "clock.arrow.circlepath" : "text.quote",
                    count: state.side == .history ? store.history.count : store.snippets.count
                )
                Spacer(minLength: 8)
                sidePicker
                if state.side == .history {
                    historyLimitPicker
                }
            }
            .padding(16)

            switch state.side {
            case .history:
                historyList
            case .snippets:
                snippetList
            }
        }
        .background { panelSurface }
    }

    private var sidePicker: some View {
        Picker("表示", selection: Binding(get: { state.side }, set: { state.side = $0 })) {
            Text("履歴").tag(ClipboardSide.history)
            Text("定型文").tag(ClipboardSide.snippets)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 148)
        .help("履歴と定型文を切り替える")
    }

    private var historyList: some View {
        VStack(spacing: 0) {
            if store.history.isEmpty {
                emptyState(
                    "履歴は空です",
                    message: "ほかのアプリでコピーしたテキストがここに並びます。",
                    icon: "clipboard"
                )
            } else {
                clipRows {
                    ForEach(store.history) { item in
                        historyRow(item)
                    }
                }
            }
            panelFooter {
                Button {
                    confirmingClearHistory = true
                } label: {
                    Label("履歴をすべて削除…", systemImage: "trash")
                }
                .disabled(store.history.isEmpty)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("履歴をすべて削除しますか？", isPresented: $confirmingClearHistory) {
            Button("キャンセル", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("すべて削除", role: .destructive, action: clearHistory)
        } message: {
            Text("削除した履歴は復元できません。定型文とキューは残ります。")
        }
    }

    private var snippetList: some View {
        VStack(spacing: 0) {
            if store.snippets.isEmpty {
                emptyState(
                    "定型文はありません",
                    message: "よく使うテキストを登録すると、メニューから呼び出せます。",
                    icon: "text.quote"
                )
            } else {
                clipRows {
                    ForEach(store.snippets) { snippet in
                        snippetRow(snippet)
                    }
                }
            }
            panelFooter {
                Button(action: addSnippet) {
                    Label("定型文を追加…", systemImage: "plus")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(
            "この定型文を削除しますか？",
            isPresented: Binding(
                get: { snippetPendingDelete != nil },
                set: { if !$0 { snippetPendingDelete = nil } }
            ),
            presenting: snippetPendingDelete
        ) { snippet in
            Button("キャンセル", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
            Button("削除", role: .destructive) {
                deleteSnippet(snippet.id)
            }
        } message: { _ in
            Text("削除した定型文は復元できません。履歴とキューは変わりません。")
        }
    }

    private func snippetRow(_ snippet: Snippet) -> some View {
        let title = snippet.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = MenuText.preview(snippet.text, limit: 180)
        let bodyLabel = body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（空白）" : body

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title.isEmpty ? bodyLabel : MenuText.preview(title, limit: 180))
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                if title.isEmpty {
                    Text(snippet.updatedAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(verbatim: bodyLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .help(Text(verbatim: String(snippet.text.prefix(2000))))

            Spacer(minLength: 4)

            Button {
                copySnippet(snippet.id)
                copiedID = snippet.id
            } label: {
                Label(
                    copiedID == snippet.id ? "コピー済み" : "コピー",
                    systemImage: copiedID == snippet.id ? "checkmark" : "doc.on.doc"
                )
                .frame(minWidth: 70)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(palette.accentWash, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .foregroundStyle(palette.accent)
            .help(copiedID == snippet.id ? "コピー済み" : "クリップボードにコピー")

            Button {
                editSnippet(snippet.id)
            } label: {
                Label("定型文を編集", systemImage: "pencil")
                    .labelStyle(.iconOnly)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .help("定型文を編集")

            Button {
                snippetPendingDelete = snippet
            } label: {
                Label("定型文を削除", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .help("定型文を削除")
        }
        .buttonStyle(.borderless)
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.row, in: RoundedRectangle(cornerRadius: 11))
    }

    private func historyRow(_ item: ClipItem) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: MenuText.preview(item.text, limit: 180))
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text(item.createdAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .help(Text(verbatim: String(item.text.prefix(2000))))

            Spacer(minLength: 4)

            Button {
                copyHistory(item.id)
                copiedID = item.id
            } label: {
                Label(
                    copiedID == item.id ? "コピー済み" : "コピー",
                    systemImage: copiedID == item.id ? "checkmark" : "doc.on.doc"
                )
                .frame(minWidth: 70)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(palette.accentWash, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .foregroundStyle(palette.accent)
            .help(copiedID == item.id ? "コピー済み" : "コピー")

            Button {
                deleteHistory(item.id)
            } label: {
                Label("履歴から削除", systemImage: "trash")
                    .labelStyle(.iconOnly)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.secondary)
            .help("履歴から削除")
        }
        .buttonStyle(.borderless)
        .font(.callout.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.row, in: RoundedRectangle(cornerRadius: 11))
    }

    private var historyLimitPicker: some View {
        let presets = [25, 50, 100, 200]
        let limits = presets.contains(store.maxHistory) ? presets : (presets + [store.maxHistory]).sorted()

        return Picker("履歴の上限", selection: Binding(get: { store.maxHistory }, set: selectMaxHistory)) {
            ForEach(limits, id: \.self) { limit in
                Text("\(limit) 件").tag(limit)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .help("履歴の上限")
    }

    private var queuePane: some View {
        let title: String
        switch store.mode {
        case .normal: title = "貼り付けキュー"
        case .fifo: title = "FIFO キュー"
        case .filo: title = "LIFO キュー"
        }

        return VStack(spacing: 0) {
            HStack {
                sectionTitle(title, icon: "square.stack", count: store.mode == .normal ? nil : store.queue.count)
                Spacer(minLength: 0)
                queueSettings
            }
            .padding(16)

            if store.mode == .normal {
                queueOverview
            } else if store.queue.isEmpty {
                emptyState(
                    "キューは空です",
                    message: "このモードでコピーしたテキストがここに並びます。",
                    icon: "square.stack"
                )
            } else {
                let items = store.mode == .filo ? Array(store.queue.reversed()) : store.queue
                clipRows {
                    ForEach(items) { item in
                        queueRow(item)
                    }
                }
            }

            panelFooter {
                Button(action: clearQueue) {
                    Label("キューをクリア", systemImage: "xmark.circle")
                }
                .disabled(store.queue.isEmpty)
            }
        }
        .background { panelSurface }
    }

    private func clipRows<Rows: View>(@ViewBuilder rows: @escaping () -> Rows) -> some View {
        GeometryReader { viewport in
            // Use the full viewport width before AppKit can reserve space for a scrollbar.
            let rowWidth = max(0, viewport.size.width - rowInset - rowTrailingInset)
            ScrollView {
                LazyVStack(spacing: 8, content: rows)
                    .frame(width: rowWidth)
                    .padding(.leading, rowInset)
                    .padding(.bottom, rowInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var queueOverview: some View {
        VStack(alignment: .leading, spacing: 8) {
            queueSummary("FIFO", mode: .fifo)
            queueSummary("LIFO", mode: .filo)
            Text("通常モードではコピーを履歴に記録します。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.top, 3)
        }
        .padding(.leading, rowInset)
        .padding(.trailing, rowTrailingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func queueSummary(_ title: String, mode: ClipMode) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.callout.weight(.semibold))
            Spacer()
            Text("\(store.queue(in: mode).count) 件")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(palette.row, in: RoundedRectangle(cornerRadius: 11))
        .accessibilityElement(children: .combine)
    }

    private var queueSettings: some View {
        Button {
            showingQueueSettings.toggle()
        } label: {
            Label("キュー設定", systemImage: "gearshape")
                .labelStyle(.iconOnly)
                .font(.system(size: 15))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("キュー設定")
        .popover(isPresented: $showingQueueSettings, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("モード切り替え時")
                    .font(.headline)
                Toggle("FIFO を離れると残りを削除", isOn: clearOnExitBinding(for: .fifo))
                Toggle("LIFO を離れると残りを削除", isOn: clearOnExitBinding(for: .filo))
            }
            .toggleStyle(.switch)
            .padding(16)
        }
    }

    private func clearOnExitBinding(for mode: ClipMode) -> Binding<Bool> {
        Binding(get: { store.clearsQueueOnExit(mode) }, set: { setClearsQueueOnExit($0, mode) })
    }

    private func queueRow(_ item: ClipItem) -> some View {
        let isNext = item.id == store.stagedID

        return HStack(alignment: .top, spacing: 9) {
            Image(systemName: isNext ? "arrow.turn.down.right" : "text.alignleft")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isNext ? palette.accent : Color.secondary)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if isNext {
                    Text("次に貼り付け")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accent)
                }
                Text(verbatim: MenuText.preview(item.text, limit: 180))
                    .font(.system(size: 14, weight: isNext ? .semibold : .regular))
                    .lineLimit(isNext ? 3 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(isNext ? palette.accentWash : palette.row, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            if isNext {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(palette.accent.opacity(0.24))
                    .allowsHitTesting(false)
            }
        }
        .help(Text(verbatim: String(item.text.prefix(2000))))
    }

    private var accessibilityGuide: some View {
        HStack(spacing: 10) {
            Image(systemName: "accessibility")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.accent)
                .accessibilityHidden(true)
            Text("⌘V での自動送りにはアクセシビリティ権限が必要です")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("権限をリクエスト", action: requestAccess)
                .buttonStyle(.bordered)
                .foregroundStyle(palette.accent)
            Button("システム設定を開く", action: openSettings)
                .buttonStyle(.borderless)
            Button(action: dismissAccessibilityGuide) {
                Label("アクセシビリティの案内を閉じる", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("アクセシビリティの案内を閉じる")
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(palette.panel)
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border)
                }
        }
    }

    private var panelSurface: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(palette.panel)
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(palette.border)
            }
            .shadow(color: .black.opacity(palette.dark ? 0.15 : 0.05), radius: 12, x: 0, y: 5)
    }

    private func panelFooter<Content: View>(@ViewBuilder label: () -> Content) -> some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(palette.border)
                .frame(height: 1)
                .accessibilityHidden(true)
            HStack {
                Spacer()
                label()
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
        }
    }

    private func sectionTitle(_ title: String, icon: String, count: Int?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 32, height: 32)
                .background(palette.accentWash, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            if let count {
                Text("\(count) 件")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(palette.row, in: Capsule())
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func emptyState(_ title: String, message: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(palette.accent)
                .frame(width: 54, height: 54)
                .background(palette.accentWash, in: RoundedRectangle(cornerRadius: 17))
                .padding(.bottom, 3)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 230)
        }
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func noticeBanner(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.accentWash, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct ClipboardPalette {
    let dark: Bool
    let mode: ClipMode

    var canvasColors: [Color] {
        switch (mode, dark) {
        case (.normal, false): return [.init(white: 0.95), .init(white: 0.98)]
        case (.normal, true): return [.init(white: 0.09), .init(white: 0.06)]
        case (.fifo, false): return [.init(rgb: 0xD6E7F9), .init(rgb: 0xEDF5FF)]
        case (.fifo, true): return [.init(rgb: 0x1A3651), .init(rgb: 0x131E2C)]
        case (.filo, false): return [.init(rgb: 0xF7E5D2), .init(rgb: 0xFFF5E9)]
        case (.filo, true): return [.init(rgb: 0x49311F), .init(rgb: 0x291E16)]
        }
    }

    var panel: Color { Color(white: dark ? 0.11 : 1) }
    var row: Color { Color(white: dark ? 0.15 : 0.96) }
    var border: Color { Color(white: dark ? 0.21 : 0.89) }
    var accent: Color { Color(white: dark ? 0.93 : 0.14) }
    var accentWash: Color { Color(white: dark ? 0.22 : 0.92) }
}

private extension Color {
    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
