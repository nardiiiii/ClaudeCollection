import SwiftUI

/// The messages. Who reads above the end stays there, whatever arrives below or above.
struct ConversationList: View {
    let chat: RemoteChat
    let canShowOlder: Bool
    /// Goes up when the user sends something: whoever was reading above wants to see it.
    var sent = 0
    /// Left free under the last message, for Clawd.
    var perch: CGFloat = 0
    /// His minis reach the middle, where the button to go down is.
    var isCrowded = false
    let onOlder: () -> Void
    @State private var isAtBottom = true
    /// The first message when older ones were asked for: until it changes they are on their way.
    @State private var askedFrom: String?
    @State private var position = ScrollPosition()

    private struct Extent: Equatable {
        var isAtBottom: Bool
        var height: CGFloat
        var inset: CGFloat
        /// What can be seen: with the keyboard it shrinks before the inset grows.
        var room: CGFloat
    }

    var body: some View {
        let fields = chat.fields, first = chat.items.first?.id
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if fields.hasOlder { older(first) }
                ForEach(chat.items) { item in
                    MessageRow(item: item, isLatestChecklist: item.id == fields.latestChecklist, isActionable: item.id == fields.actionableNotice).equatable()
                }
                if let activity = fields.activity {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(activity.text)
                        Text(activity.startedAt, style: .timer).monospacedDigit()
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .padding(.bottom, perch)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .dismissesKeyboard()
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(isAtBottom ? .bottom : .top, for: .sizeChanges)
        .onChange(of: first) { old, _ in
            // Older messages have arrived above: no anchor holds the place through thousands of rows not built yet.
            guard let asked = askedFrom, asked == old, !isAtBottom else { return }
            position.scrollTo(id: asked, anchor: .top)
        }
        .onScrollGeometryChange(for: Extent.self) { g in
            Extent(isAtBottom: g.contentSize.height + g.contentInsets.bottom - g.visibleRect.maxY < 40, height: g.contentSize.height, inset: g.contentInsets.bottom,
                   room: g.visibleRect.height)
        } action: { old, new in
            // As on the Mac: the anchors stop working while the conversation ends near the edge. The first call has equal values.
            if isAtBottom, new == old || !new.isAtBottom && (new.height > old.height || new.inset > old.inset || new.room < old.room) {
                position.scrollTo(edge: .bottom)
            } else if isAtBottom != new.isAtBottom { isAtBottom = new.isAtBottom }
        }
        .onChange(of: sent) { jump() }
        .overlay {
            if chat.items.isEmpty, fields.pending.isEmpty {
                if fields.isLoadingHistory { ProgressView("Apertura della chat…") } else {
                    ContentUnavailableView("Nessun messaggio", systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !isAtBottom, !chat.items.isEmpty { jumpButton.controlSize(.large).padding(.bottom, isCrowded ? 76 : 8) }
        }
    }

    @ViewBuilder private func older(_ first: String?) -> some View {
        if canShowOlder {
            ProgressView()
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Carico i messaggi precedenti")
                .task {
                    // It shows for a moment while the place is found again under what has just arrived.
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, askedFrom != first else { return }
                    askedFrom = first
                    onOlder()
                }
                .id(first) // a new page makes it appear again
        } else {
            Text("I messaggi ancora precedenti si vedono sul Mac.").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

    private var jumpButton: some View {
        Button(action: jump) { Label("Vai in fondo", systemImage: "arrow.down").labelStyle(.iconOnly) }.buttonStyle(.glass).buttonBorderShape(.circle)
    }

    private func jump() { withAnimation(.calm(.default)) { position.scrollTo(edge: .bottom) } }
}
