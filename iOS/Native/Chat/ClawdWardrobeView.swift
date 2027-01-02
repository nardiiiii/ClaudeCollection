import SwiftUI

/// The wardrobe of Clawd and his five minis: who wears what, and the looks saved as favourites. It stands in a navigation stack.
struct ClawdWardrobeView: View {
    @AppStorage(ClawdSettings.outfitKey) private var outfit = ""
    @AppStorage(ClawdSettings.favoritesKey) private var favorites = ""
    @State private var tab = ClawdWardrobe.Tab.crews
    @State private var who = 0
    @State private var part = ClawdWardrobe.Part.everyone
    @State private var shown: ClawdWardrobe?

    /// The inputs of `ClawdScript.wardrobe`, so that it runs again only when one of them changes.
    private struct Inputs: Equatable {
        let outfit: String
        let favorites: String
        let tab: ClawdWardrobe.Tab
        let who: Int
        let part: ClawdWardrobe.Part
    }

    var body: some View {
        ScrollView {
            if let shown { wardrobe(shown) }
        }
        .navigationTitle("Guardaroba")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: Inputs(outfit: outfit, favorites: favorites, tab: tab, who: who, part: part), initial: true) { _, new in
            shown = ClawdScript.wardrobe(outfit: new.outfit, favorites: new.favorites, tab: new.tab, who: new.who, part: new.part)
        }
    }

    private func wardrobe(_ shown: ClawdWardrobe) -> some View {
        let selected = shown.people.indices.contains(who) ? shown.people[who] : nil
        return VStack(spacing: 16) {
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(Array(shown.people.enumerated()), id: \.offset) { i, person in
                        Button { who = i } label: {
                            VStack(spacing: 4) {
                                ClawdPicture(picture: person.picture)
                                Capsule().fill(i == who ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)).frame(width: 24, height: 3)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(person.title): \(Self.wearing(person.wears))")
                        .accessibilityAddTraits(i == who ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.center, for: .alignment)

            if let selected {
                VStack(spacing: 2) {
                    Text(selected.title).font(.headline)
                    Text(Self.wearing(selected.wears)).font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
            }

            HStack {
                Button(shown.isSaved ? "Togli dai preferiti" : "Salva questo look", systemImage: shown.isSaved ? "star.fill" : "star") { favorites = shown.toggled }
                    .disabled(!shown.isAnyoneDressed)
                Menu("Spoglia", systemImage: "arrow.uturn.backward") {
                    if shown.isDressed, let selected { Button("Spoglia \(selected.title)") { outfit = shown.undressed } }
                    Button("Spoglia tutti") { outfit = shown.nobody }
                }
                .disabled(!shown.isAnyoneDressed)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)

            HStack {
                Picker("Categoria", selection: $tab) {
                    ForEach(ClawdWardrobe.Tab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Spacer()
                if shown.isForAll, !shown.cards.isEmpty {
                    Picker("Chi", selection: $part) {
                        ForEach(ClawdWardrobe.Part.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 8)

            if tab == .favourites, shown.cards.isEmpty {
                ContentUnavailableView("Nessun preferito", systemImage: "star", description: Text("Vesti Clawd come vuoi, poi premi “Salva questo look”."))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: shown.isForAll ? 194 : 104), spacing: 10)], spacing: 10) {
                    ForEach(shown.cards) { card in cardButton(card) }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 16)
    }

    private func cardButton(_ card: ClawdWardrobe.Card) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { outfit = card.outfit } label: {
            VStack(spacing: 6) {
                ClawdPicture(picture: card.picture)
                Text(card.name).font(.caption).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
            .background(.background.secondary, in: shape)
            .overlay(shape.strokeBorder(card.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: card.isOn ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(card.isOn ? .isSelected : [])
    }

    private static func wearing(_ wears: String) -> String { wears.isEmpty ? "niente addosso" : wears }
}

/// A picture of Clawd. iOS reads no SVG, but these are only rectangles ("M-24 -40h8v2h-8z"), in groups that may be moved.
private struct ClawdPicture: View {
    let picture: ClawdWardrobe.Picture

    var body: some View {
        Image(uiImage: Self.image(for: picture)).accessibilityHidden(true)
    }

    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 600
        return cache
    }()

    private static func image(for picture: ClawdWardrobe.Picture) -> UIImage {
        if let known = cache.object(forKey: picture.source as NSString) { return known }
        let drawing = Reader(picture.source), size = CGSize(width: picture.width, height: picture.height)
        let image = UIGraphicsImageRenderer(size: size).image { renderer in
            guard drawing.box.width > 0, drawing.box.height > 0 else { return }
            let context = renderer.cgContext
            context.setShouldAntialias(false)
            context.scaleBy(x: size.width / drawing.box.width, y: size.height / drawing.box.height)
            context.translateBy(x: -drawing.box.minX, y: -drawing.box.minY)
            for (rect, color) in drawing.pieces {
                context.setFillColor(color)
                context.fill(rect)
            }
        }
        cache.setObject(image, forKey: picture.source as NSString)
        return image
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private(set) var box = CGRect.zero
        private(set) var pieces: [(CGRect, CGColor)] = []
        private var moves = [CGPoint.zero]

        init(_ source: String) {
            super.init()
            let parser = XMLParser(data: Data(source.utf8))
            parser.delegate = self
            parser.parse()
        }

        private static func numbers(_ text: String) -> [Double] { text.matches(of: /-?[0-9]*\.?[0-9]+/).compactMap { Double($0.output) } }

        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
            switch name {
            case "svg":
                let n = Self.numbers(attributes["viewBox"] ?? "")
                if n.count == 4 { box = CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
            case "g":
                let n = Self.numbers(attributes["transform"] ?? ""), last = moves[moves.count - 1]
                moves.append(CGPoint(x: last.x + (n.first ?? 0), y: last.y + (n.count > 1 ? n[1] : 0)))
            case "path":
                let value = Int(attributes["fill"]?.dropFirst() ?? "", radix: 16) ?? 0, move = moves[moves.count - 1]
                let color = CGColor(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255, alpha: 1)
                for part in (attributes["d"] ?? "").split(separator: "M") {
                    let n = Self.numbers(String(part))
                    if n.count >= 4 { pieces.append((CGRect(x: n[0] + move.x, y: n[1] + move.y, width: n[2], height: n[3]), color)) }
                }
            default: break
            }
        }

        func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
            if name == "g", moves.count > 1 { moves.removeLast() }
        }
    }
}
