import CoreServices
import Foundation

/// What changed in a watched folder since the last time it was told.
struct FolderChange {
    /// The folders holding what changed.
    var folders: Set<String> = []
    /// Something appeared, went or has a new name; otherwise only the content of files changed.
    var names = false
    /// The system lost some changes: anything may be different.
    var everything = false
}

/// Tells what changes in a folder and in those inside it, a few times a second at most.
final class FolderWatcher: @unchecked Sendable {
    /// One element, however many changes arrive before it is read: `take` gives them all together.
    let signals: AsyncStream<Void>

    private let signal: AsyncStream<Void>.Continuation
    private let folder: String
    /// The system reports paths without symbolic links.
    private let realFolder: String
    /// Which changes count, by path relative to the folder.
    private let matters: @Sendable (_ path: String, _ namesChanged: Bool) -> Bool
    private let queue = DispatchQueue(label: "folder-watcher")
    /// Only used on `queue`.
    private var pending = FolderChange()
    private var stream: FSEventStreamRef?

    init(_ folder: String, matters: @escaping @Sendable (String, Bool) -> Bool = { FileIndex.matters($0, namesChanged: $1) }) {
        self.folder = folder
        self.matters = matters
        let real = realpath(folder, nil)
        realFolder = real.map { String(cString: $0) } ?? folder
        free(real)
        let made = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        signals = made.stream
        signal = made.continuation
    }

    /// False if the folder cannot be watched. After true, `stop` must be called.
    func start() -> Bool {
        // The stream holds the watcher until `stop`.
        let info = Unmanaged.passRetained(self)
        var context = FSEventStreamContext(version: 0, info: info.toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let list = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
                .note((0..<count).map { (list[$0] as? String ?? "", Int(flags[$0])) })
        }
        let options = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        guard let made = FSEventStreamCreate(nil, callback, &context, [realFolder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                             0.3, FSEventStreamCreateFlags(options)) else {
            info.release()
            return false
        }
        FSEventStreamSetDispatchQueue(made, queue)
        guard FSEventStreamStart(made) else {
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            info.release()
            return false
        }
        queue.sync { stream = made }
        return true
    }

    func stop() {
        queue.sync {
            guard let made = stream else { return }
            stream = nil
            FSEventStreamStop(made)
            FSEventStreamInvalidate(made)
            FSEventStreamRelease(made)
            // Later, after any call already waiting on the queue.
            queue.async { Unmanaged.passUnretained(self).release() }
        }
        signal.finish()
    }

    func take() -> FolderChange {
        queue.sync {
            defer { pending = FolderChange() }
            return pending
        }
    }

    /// Called on `queue`.
    private func note(_ events: [(path: String, flags: Int)]) {
        guard stream != nil else { return }
        let lost = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
            | kFSEventStreamEventFlagRootChanged
        let named = kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagItemRenamed
        var isNew = false
        for (path, flags) in events {
            if flags & lost != 0 {
                pending.everything = true
            } else if path == realFolder {
                continue
            } else if let relative = Paths.relative(path, to: realFolder) {
                let isName = flags & named != 0
                guard matters(relative, isName) else { continue }
                pending.folders.insert((Paths.join(folder, relative) as NSString).deletingLastPathComponent)
                if isName { pending.names = true }
            } else {
                pending.everything = true
            }
            isNew = true
        }
        if isNew { signal.yield() }
    }
}
