import SwiftUI

/// The sidebar with every linked Mac and what is in it. The caller puts it in a NavigationSplitView.
struct MacListView: View {
    @Environment(AppModel.self) private var model
    let onAddMac: () -> Void
    @State private var text = ""
    @FocusState private var isTyping: Bool

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let results = query.isEmpty ? nil : model.list.results(query)
        List {
            if let results {
                Section {
                    ForEach(results.rows) { ListRow(row: $0, isSearching: true) }
                } footer: {
                    if !results.excluded.isEmpty { Text(excludedNote(results.excluded)) }
                }
            } else {
                ForEach(model.list.rows) { ListRow(row: $0) }
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 44)
        .onAppear { model.isListShown = true }
        .onDisappear { model.isListShown = false }
        .navigationTitle("ClaudeCollection")
        .searchable(text: $text, prompt: "Cerca un progetto")
        .searchFocused($isTyping)
        .onChange(of: model.wantsSearch, initial: true) { if model.wantsSearch { (isTyping, model.wantsSearch) = (true, false) } }
        .overlay {
            if let results, results.rows.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .refreshable {
            for session in model.list.sessions { session.retry() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Impostazioni", systemImage: "gearshape") { model.isShowingSettings = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Collega un Mac", systemImage: "plus", action: onAddMac)
            }
        }
    }

    private func excludedNote(_ macs: [MacSession]) -> String {
        let names = macs.map(\.name).joined(separator: ", ")
        return macs.count > 1
            ? "Non cercato in: \(names), perché non raggiungibili."
            : "Non cercato in: \(names), perché non raggiungibile."
    }
}
