import Foundation

// What Foundation offers only on Apple systems.
#if !canImport(Darwin)
#if os(Windows)
import CPlatform

let SIGKILL: Int32 = 9
func kill(_ pid: Int32, _ signal: Int32) { cc_kill_process(Int64(pid)) }
func realpath(_ path: String, _ resolved: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? { cc_real_path(path) }
#endif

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
