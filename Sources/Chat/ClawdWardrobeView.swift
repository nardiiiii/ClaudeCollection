import AppKit
import SwiftUI

/// The wardrobe of Clawd and his five minis: who wears what, and the looks saved as favourites.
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

    private var inputs: Inputs { Inputs(outfit: outfit, favorites: favorites, tab: tab, who: who, part: part) }

    var body: some View {
        Group {
            if let shown { wardrobe(shown) }
        }
        .frame(width: 640, height: 560)
        .onChange(of: inputs, initial: true) { _, new in
            shown = ClawdScript.wardrobe(outfit: new.outfit, favorites: new.favorites, tab: new.tab, who: new.who, part: new.part)
        }
    }

    private func wardrobe(_ shown: ClawdWardrobe) -> some View {
        let selected = shown.people.indices.contains(who) ? shown.people[who] : nil
        return VStack(spacing: 12) {
            HStack(alignment: .bottom, spacing: 18) {
                ForEach(Array(shown.people.enumerated()), id: \.offset) { i, person in
                    Button { who = i } label: {
                        VStack(spacing: 4) {
                            ClawdPicture(picture: person.picture)
                            Capsule()
                                .fill(i == who ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
                                .frame(width: 24, height: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("\(person.title): \(Self.wearing(person.wears))")
                    .accessibilityLabel("\(person.title): \(Self.wearing(person.wears))")
                }
            }

            if let selected {
                HStack(spacing: 6) {
                    Text(selected.title).fontWeight(.medium)
                    Text(Self.wearing(selected.wears)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }

            // The row keeps its height when it is empty, so that nothing moves.
            HStack(spacing: 14) {
                if shown.isAnyoneDressed {
                    Button { favorites = shown.toggled } label: {
                        Label(shown.isSaved ? "Togli dai preferiti" : "Salva questo look",
                              systemImage: shown.isSaved ? "star.fill" : "star")
                    }
                    if shown.isDressed, let selected {
                        Button("Spoglia \(selected.title)") { outfit = shown.undressed }
                    }
                    Button("Spoglia tutti") { outfit = shown.nobody }
                }
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .frame(height: 24)

            Picker("Categoria", selection: $tab) {
                ForEach(ClawdWardrobe.Tab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if shown.isForAll, !shown.cards.isEmpty {
                Picker("Chi", selection: $part) {
                    ForEach(ClawdWardrobe.Part.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            Divider()

            if tab == .favourites, shown.cards.isEmpty {
                ContentUnavailableView("Nessun preferito", systemImage: "star",
                                       description: Text("Vesti Clawd come vuoi, poi premi \"Salva questo look\"."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: shown.isForAll ? 194 : 104), spacing: 10)], spacing: 10) {
                        ForEach(shown.cards) { card in cardButton(card) }
                    }
                }
                .id(tab)
            }
        }
        .padding(16)
    }

    private func cardButton(_ card: ClawdWardrobe.Card) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { outfit = card.outfit } label: {
            VStack(spacing: 6) {
                ClawdPicture(picture: card.picture)
                Text(card.name)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .padding(8)
            .background(.background.secondary, in: shape)
            .overlay(shape.strokeBorder(card.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                        lineWidth: card.isOn ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(card.isOn ? .isSelected : [])
    }

    private static func wearing(_ wears: String) -> String { wears.isEmpty ? "niente addosso" : wears }
}

/// A picture of Clawd, drawn from the SVG the script gives.
struct ClawdPicture: View {
    let picture: ClawdWardrobe.Picture

    var body: some View {
        Image(nsImage: Self.image(for: picture))
            .resizable()
            .frame(width: CGFloat(picture.width), height: CGFloat(picture.height))
            .accessibilityHidden(true)
    }

    @MainActor
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 600
        return cache
    }()

    @MainActor
    private static func image(for picture: ClawdWardrobe.Picture) -> NSImage {
        if let cached = cache.object(forKey: picture.source as NSString) { return cached }
        let image = NSImage(data: Data(picture.source.utf8)) ?? NSImage()
        image.size = NSSize(width: CGFloat(picture.width), height: CGFloat(picture.height))
        cache.setObject(image, forKey: picture.source as NSString)
        return image
    }
}

private extension ClawdWardrobe.Tab {
    var title: String {
        switch self {
        case .crews: "Squadre"
        case .sets: "Completi"
        case .hat: "Cappelli"
        case .clothes: "Vestiti"
        case .accessory: "Accessori"
        case .favourites: "Preferiti"
        }
    }
}

private extension ClawdWardrobe.Part {
    var title: String {
        switch self {
        case .everyone: "Tutti"
        case .him: "Solo Clawd"
        case .minis: "Solo i mini"
        }
    }
}
