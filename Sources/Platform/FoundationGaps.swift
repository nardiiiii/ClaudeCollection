import Foundation

extension Data {
    /// Writes the whole file or nothing. Windows refuses to put a file in its place while another program,
    /// for example an antivirus, is reading it: there it tries again for a moment.
    func writeWhole(to url: URL) throws {
        #if os(Windows)
        for _ in 1...5 {
            if (try? write(to: url, options: .atomic)) != nil { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        #endif
        try write(to: url, options: .atomic)
    }
}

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
