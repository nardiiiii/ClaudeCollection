import SwiftUI

/// An open chat under its folder in the sidebar, joined to it by a line.
struct SidebarChatRow: View {
    @ObservedObject var chat: LiveChat
    /// The folder's level in the tree, nil in flat lists.
    let depth: Int?
    let isLast: Bool
    let isCurrent: Bool
    let onOpen: () -> Void

    /// Where the folder's icon sits: its centre is the x of the connector.
    private static let indentPerLevel: CGFloat = 14
    /// The arrow (14 pt) plus the 4 pt of spacing before the icon in the tree.
    private static let treeIconOffset: CGFloat = 18
    private static let iconCentre: CGFloat = 9
    /// Space between the connector and the chat's avatar.
    private static let labelGap: CGFloat = 12

    private var connectorX: CGFloat {
        (depth.map { CGFloat($0) * Self.indentPerLevel + Self.treeIconOffset } ?? 0) + Self.iconCentre
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 6) {
                ChatAvatar(id: chat.id)
                Text(chat.title)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                ChatStatusIcon(status: chat.status)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .modifier(Highlight(isOn: isCurrent))
            .padding(.leading, connectorX + Self.labelGap)
            .background {
                ConnectorLine(x: connectorX, isLast: isLast)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                    .accessibilityHidden(true)
            }
            // The connector is part of the row: the whole label takes clicks.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(chat.title)\n\(chat.status.label)")
        .accessibilityLabel("\(chat.title), \(chat.status.label)")
    }
}

/// The line from the folder's icon down to the chat, with an elbow towards the chat at mid height.
private struct ConnectorLine: Shape {
    let x: CGFloat
    let isLast: Bool
    /// List leaves margins between rows, so the line reaches a little past the row on each side.
    private static let overlap: CGFloat = 5
    private static let elbowLength: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let midY = rect.midY
        // The last chat ends at the elbow: nothing continues below it.
        let bottom = isLast ? midY : rect.maxY + Self.overlap
        path.move(to: CGPoint(x: x, y: rect.minY - Self.overlap))
        path.addLine(to: CGPoint(x: x, y: bottom))
        path.move(to: CGPoint(x: x, y: midY))
        path.addLine(to: CGPoint(x: x + Self.elbowLength, y: midY))
        return path
    }
}
