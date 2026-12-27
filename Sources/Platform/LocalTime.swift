import Foundation

/// The user's time zone. On a Windows that is not in English, Foundation does not recognise its name and uses
/// Greenwich instead: there the interface tells the engine which one it is.
enum LocalTime {
    /// Nil to use the system's. Written only by the engine, on the main thread.
    nonisolated(unsafe) static var zone: TimeZone?
}

extension Calendar {
    /// To be used instead of `current` by the code shared with Windows.
    static var local: Calendar {
        var calendar = Calendar.current
        if let zone = LocalTime.zone { calendar.timeZone = zone }
        return calendar
    }
}
