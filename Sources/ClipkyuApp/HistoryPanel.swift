import AppKit
import Carbon.HIToolbox
import ClipkyuCore
import SwiftUI

struct PanelItem: Equatable, Identifiable {
    let id: UUID
    let text: String
    var detail: String?
}

/// Floating chooser used for history and for registered snippets.
final class HistoryPanel: NSPanel {
    private let history: HistoryPanelState
    var onCopy: ((UUID) -> Void)?

    init(heading: String = "クリップボード履歴", icon: String = "clipboard",
         emptyMessage: String = "コピーしたテキストがここに表示されます") {
        history = HistoryPanelState(heading: heading, icon: icon, emptyMessage: emptyMessage)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 400),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        title = heading
        isFloatingPanel = true
        hidesOnDeactivate = false
        // Ordering a hideable window front unhides the app and restores every window
        // that was on screen. The chooser must be able to appear while Clipkyu stays hidden.
        canHide = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false

        let background = NSVisualEffectView(frame: contentRect(forFrameRect: frame))
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 20
        background.layer?.masksToBounds = true
        background.layer?.borderColor = NSColor.separatorColor.cgColor
        background.layer?.borderWidth = 1
        contentView = background

        let content = NSHostingView(rootView: HistoryPanelContent(
            history: history, onChoose: { [weak self] in self?.choose($0) }
        ))
        content.frame = background.bounds
        content.autoresizingMask = [.width, .height]
        background.addSubview(content)
    }

    override var canBecomeKey: Bool { true }

    func present(_ items: [ClipItem]) {
        present(items.map { PanelItem(id: $0.id, text: $0.text) })
    }

    func present(_ items: [PanelItem]) {
        guard !isVisible else { return }
        history.items = items
        history.selection = 0
        // Start a fresh scroll view even if the history and selection are unchanged.
        history.presentationID += 1
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame
            let width = min(580, bounds.width)
            let height = min(400, bounds.height)
            setFrame(NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                            width: width, height: height), display: true)
        }
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        guard event.type == .keyDown else { return super.sendEvent(event) }
        switch Int(event.keyCode) {
        case kVK_DownArrow:
            history.move(by: 1)
        case kVK_UpArrow:
            history.move(by: -1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat, history.items.indices.contains(history.selection) {
                choose(history.items[history.selection].id)
            }
        case kVK_Escape:
            orderOut(nil)
        default:
            super.sendEvent(event)
        }
    }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }

    private func choose(_ id: UUID) {
        onCopy?(id)
        orderOut(nil)
    }
}

private final class HistoryPanelState: ObservableObject {
    let heading: String
    let icon: String
    let emptyMessage: String
    @Published var items: [PanelItem] = []
    @Published var selection = 0
    @Published var presentationID = 0

    init(heading: String, icon: String, emptyMessage: String) {
        self.heading = heading
        self.icon = icon
        self.emptyMessage = emptyMessage
    }

    func move(by offset: Int) {
        guard !items.isEmpty else { return }
        selection = min(max(selection + offset, 0), items.count - 1)
    }
}

private struct HistoryPanelContent: View {
    @ObservedObject var history: HistoryPanelState
    let onChoose: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(history.heading, systemImage: history.icon)
                .font(.title2.weight(.semibold))
                .padding(20)
                .accessibilityAddTraits(.isHeader)
            Divider()
            if history.items.isEmpty {
                Text(history.emptyMessage)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(history.items.enumerated()), id: \.element.id) { index, item in
                                Button {
                                    onChoose(item.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(String(item.text.prefix(240)))
                                            .lineLimit(2)
                                        if let detail = item.detail {
                                            Text(detail)
                                                .font(.callout)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background {
                                        if index == history.selection {
                                            RoundedRectangle(cornerRadius: 8)
                                                .fill(Color.accentColor.opacity(0.24))
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(index == history.selection ? .isSelected : [])
                                .id(index)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: history.selection) { proxy.scrollTo($0) }
                }
                .id(history.presentationID)
            }
            Divider()
            Text("↑ ↓  選択     ↵  コピー     esc  閉じる")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
