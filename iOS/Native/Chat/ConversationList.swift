import SwiftUI

/// The messages. Who reads above the end stays there, whatever arrives below or above.
struct ConversationList: View {
    let chat: RemoteChat
    let canShowOlder: Bool
    let onOlder: () -> Void
    @State private var isAtBottom = true
    /// The first message when older ones were asked for: until it changes they are on their way.
    @State private var askedFrom: String?
    @State private var position = ScrollPosition()

    private struct Extent: Equatable {
        var isAtBottom: Bool
        var height: CGFloat
        var inset: CGFloat
    }

    var body: some View {
        let fields = chat.fields, first = chat.items.first?.id
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if fields.hasOlder { older(first) }
                ForEach(chat.items) { item in
                    MessageRow(item: item, isLatestChecklist: item.id == fields.latestChecklist).equatable()
                }
                ForEach(fields.pending) { request in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(request.title).fontWeight(.medium)
                            Text("Claude aspetta una risposta: per ora si dà dal Mac.").font(.callout).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "questionmark.bubble.fill").foregroundStyle(.orange) }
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
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(isAtBottom ? .bottom : .top, for: .sizeChanges)
        .onChange(of: first) { old, _ in
            // Older messages have arrived above: no anchor holds the place through thousands of rows not built yet.
            guard let asked = askedFrom, asked == old, !isAtBottom else { return }
            position.scrollTo(id: asked, anchor: .top)
        }
        .onScrollGeometryChange(for: Extent.self) { g in
            Extent(isAtBottom: g.contentSize.height + g.contentInsets.bottom - g.visibleRect.maxY < 40, height: g.contentSize.height, inset: g.contentInsets.bottom)
        } action: { old, new in
            // As on the Mac: the anchors stop working while the conversation ends near the edge. The first call has equal values.
            if isAtBottom, new == old || !new.isAtBottom && (new.height > old.height || new.inset > old.inset) {
                position.scrollTo(edge: .bottom)
            } else if isAtBottom != new.isAtBottom { isAtBottom = new.isAtBottom }
        }
        .overlay {
            if chat.items.isEmpty, fields.pending.isEmpty {
                if fields.isLoadingHistory { ProgressView("Apertura della chat…") } else {
                    ContentUnavailableView("Nessun messaggio", systemImage: "bubble.left.and.bubble.right")
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !isAtBottom, !chat.items.isEmpty { jumpButton.controlSize(.large).padding(.bottom, 8) }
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

    @ViewBuilder private var jumpButton: some View {
        if chat.fields.pending.isEmpty {
            Button(action: jump) { Label("Vai in fondo", systemImage: "arrow.down").labelStyle(.iconOnly) }.buttonStyle(.glass).buttonBorderShape(.circle)
        } else {
            Button(action: jump) { Label("Claude aspetta una risposta", systemImage: "questionmark.bubble.fill") }.buttonStyle(.glassProminent)
        }
    }

    private func jump() { withAnimation { position.scrollTo(edge: .bottom) } }
}
