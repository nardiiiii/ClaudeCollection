import AppKit
import SwiftUI

/// The menu of the empty space of a table. SwiftUI should open the one of `contextMenu(forSelectionType:)` with no rows,
/// but on macOS 27 it asks the table for the row -1 and AppKit raises an exception, so nothing opens.
/// Laid over the table, it takes only the right clicks (or Control-clicks) that fall on no row.
struct EmptySpaceMenu<Items: View>: NSViewRepresentable {
    @ViewBuilder let items: () -> Items

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.makeMenu = { NSHostingMenu(rootView: items()) } }

    final class Area: NSView {
        var makeMenu: () -> NSMenu? = { nil }
        private var isLooking = false

        override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isLooking, let event = NSApp.currentEvent, event.window === window,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
                  super.hitTest(point) != nil else { return nil }
            // What would take the click without this view.
            isLooking = true
            defer { isLooking = false }
            var view = window?.contentView?.superview?.hitTest(event.locationInWindow)
            while let current = view, !(current is NSTableView) { view = current.superview }
            guard let table = view as? NSTableView else { return nil } // the header, a scroll bar
            return table.row(at: table.convert(event.locationInWindow, from: nil)) < 0 ? self : nil
        }
    }
}
