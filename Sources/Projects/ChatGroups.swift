import Foundation

/// The headings over the chats of a project, by day.
enum ChatGroups {
    /// In the order of `chats`, which are newest first.
    static func groups<Chat>(_ chats: [Chat], date: (Chat) -> Date, now: Date = .now) -> [(title: String, chats: [Chat])] {
        var groups: [(title: String, chats: [Chat])] = [], places: [String: Int] = [:]
        for chat in chats {
            let title = title(date(chat), now: now)
            if let i = places[title] { groups[i].chats.append(chat) } else {
                places[title] = groups.count
                groups.append((title, [chat]))
            }
        }
        return groups
    }

    private static func title(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Oggi" }
        if calendar.isDateInYesterday(date) { return "Ieri" }
        if let days = calendar.dateComponents([.day], from: date, to: now).day {
            if days < 7 { return "Ultimi 7 giorni" }
            if days < 30 { return "Ultimi 30 giorni" }
        }
        return date.formatted(.dateTime.month(.wide).year()).capitalized
    }
}
