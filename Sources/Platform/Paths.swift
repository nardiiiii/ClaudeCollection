import Foundation
#if os(Windows)
import CPlatform
#endif

struct FileFacts {
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let modified: Date?
    let size: Int64?
}

/// Something in a folder, as its listing describes it.
struct FolderEntry {
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let isLink: Bool
}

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

    /// Without "." and "..". Foundation makes the root of a drive relative to the current folder.
    static func standardized(_ url: URL) -> String { native(isDrive(url) ? url : url.standardizedFileURL) }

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

    /// Where `path` is after `folder` became `target`: only the folder and what it holds change.
    static func moved(_ path: String, from folder: String, to target: String) -> String {
        same(path, folder) ? target : relative(path, to: folder).map { join(target, $0) } ?? path
    }

    /// A folder that is only another name for one elsewhere: following it could loop. Not the files kept online by OneDrive.
    static func isLink(_ url: URL) -> Bool {
        #if os(Windows)
        return cc_is_link(native(url)) != 0
        #else
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        #endif
    }

    /// What the lists need to know about a file; nil if it cannot be examined.
    static func facts(_ url: URL) -> FileFacts? {
        #if os(Windows)
        // Not `resourceValues`: on Windows it ends the whole program at a file between 2 and 4 GB.
        var facts = cc_file_facts()
        guard cc_get_file_facts(native(url), &facts) == 0 else { return nil }
        let isDirectory = facts.is_directory != 0
        return FileFacts(isDirectory: isDirectory, isPackage: false, isHidden: facts.is_hidden != 0,
                         modified: Date(timeIntervalSince1970: facts.modified), size: isDirectory ? nil : facts.size)
        #else
        guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey, .contentModificationDateKey, .fileSizeKey]) else { return nil }
        return FileFacts(isDirectory: v.isDirectory == true, isPackage: v.isPackage == true, isHidden: v.isHidden == true,
                         modified: v.contentModificationDate, size: v.fileSize.map(Int64.init))
        #endif
    }

    /// What a folder holds, hidden files included. Unreadable folders count as empty.
    static func entries(of folder: String) -> [FolderEntry] {
        #if os(Windows)
        // In one pass: Foundation examines each file again, which makes a large folder tree take minutes.
        guard let list = cc_list_folder(native(folder)) else { return [] }
        defer { free(list) }
        var found: [FolderEntry] = [], next = UnsafePointer(list)
        while next.pointee != 0 {
            let kind = Int(next.pointee), name = next + 1
            found.append(FolderEntry(name: String(cString: name), isDirectory: kind & CC_DIRECTORY != 0, isPackage: false,
                                     isHidden: kind & CC_HIDDEN != 0, isLink: kind & CC_LINK != 0))
            next = name + strlen(name) + 1
        }
        return found
        #else
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys)) ?? []
        return urls.map { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return FolderEntry(name: url.lastPathComponent, isDirectory: v?.isDirectory == true, isPackage: v?.isPackage == true,
                               isHidden: v?.isHidden == true, isLink: v?.isSymbolicLink == true)
        }
        #endif
    }

    /// "C:\", which on Windows can be a root like any other folder.
    static func isDrive(_ folder: URL) -> Bool {
        #if os(Windows)
        let path = native(folder)
        return path.count == 3 && path.hasSuffix(":\\")
        #else
        return false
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
