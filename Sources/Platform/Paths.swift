import Foundation
#if os(Windows)
import CPlatform
#endif

/// The rules on paths that change from one system to another.
enum Paths {
    #if os(Windows)
    static let separator = "\\"
    #else
    static let separator = "/"
    #endif

    /// The path as the system writes it: Foundation uses "/" on Windows too.
    static func native(_ url: URL) -> String { native(url.path) }

    static func native(_ path: String) -> String {
        #if os(Windows)
        var p = path.replacingOccurrences(of: "/", with: "\\")
        // "\C:\x" is how a file URL may write a drive.
        if p.hasPrefix("\\"), p.dropFirst(2).first == ":" { p.removeFirst() }
        while p.count > 3, p.hasSuffix("\\") { p.removeLast() }
        return p.count == 2 && p.hasSuffix(":") ? p + "\\" : p
        #else
        return path
        #endif
    }

    /// Two paths of the same file have the same key.
    static func key(_ path: String) -> String {
        #if os(Windows)
        return native(path).lowercased()
        #else
        return path
        #endif
    }

    static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    static func isAbsolute<S: StringProtocol>(_ path: S) -> Bool {
        #if os(Windows)
        let c = Array(path.prefix(3))
        if c.count == 3, c[0].isASCII, c[0].isLetter, c[1] == ":", c[2] == "\\" || c[2] == "/" { return true }
        return path.hasPrefix("\\\\")
        #else
        return path.hasPrefix("/")
        #endif
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix(separator) ? folder + name : folder + separator + name
    }

    /// The part of `path` after `folder`; nil if it is not inside it.
    static func relative(_ path: String, to folder: String) -> String? {
        guard !folder.isEmpty else { return nil }
        let base = key(folder).hasSuffix(separator) ? key(folder) : key(folder) + separator
        guard key(path).hasPrefix(base) else { return nil }
        return String(native(path).dropFirst(base.count))
    }

    /// A folder that is only another name for one elsewhere: following it could loop. Not the files kept online by OneDrive.
    static func isLink(_ url: URL) -> Bool {
        #if os(Windows)
        return cc_is_link(native(url)) != 0
        #else
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        #endif
    }

    /// Where the app keeps its own data, inside the folders the system offers.
    static let dataFolderName: String = {
        #if ENGINE
        // Not the name of the Windows app: its folder is emptied when the app is removed.
        return "ClaudeCollectionEngine"
        #else
        return Bundle.main.bundleIdentifier ?? "ClaudeCollection"
        #endif
    }()
}
