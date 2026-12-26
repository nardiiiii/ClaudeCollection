import Foundation

// What Foundation offers only on Apple systems. Every entry is a difference found by building: see T007.
#if !canImport(Darwin)
extension URL {
    static var applicationSupportDirectory: URL { standard(.applicationSupportDirectory) }
    static var cachesDirectory: URL { standard(.cachesDirectory) }

    private static func standard(_ directory: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: directory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    }
}

extension NSString {
    var abbreviatingWithTildeInPath: String {
        let path = String(describing: self), home = FileManager.default.homeDirectoryForCurrentUser.path
        guard path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }
}
#endif
