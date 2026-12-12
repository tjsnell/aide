import Foundation
import CoreServices

/// Watches folders with FSEvents (one OS stream, no polling) and reports batches of changed
/// paths on the main queue. Stops when released.
final class FolderWatcher {
    struct Events {
        var paths: [String]
        /// The OS coalesced or dropped events, or a watched folder moved: re-read everything.
        var rescan: Bool
    }

    private var stream: FSEventStreamRef?
    private let handler: (Events) -> Void

    /// - Parameters:
    ///   - paths: folders to watch (recursively).
    ///   - fileLevel: report individual files rather than only the folders that changed.
    ///   - latency: seconds the OS waits to group events into one batch.
    init?(paths: [String], fileLevel: Bool, latency: TimeInterval = 0.3, handler: @escaping (Events) -> Void) {
        guard !paths.isEmpty else { return nil }
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        context.info = Unmanaged.passUnretained(self).toOpaque()
        var flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
                                             | kFSEventStreamCreateFlagWatchRoot)
        if fileLevel { flags |= FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents) }
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, rawFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = (Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String]) ?? []
            let rescanMask = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                                                     | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
            var rescan = false
            for i in 0..<count where rawFlags[i] & rescanMask != 0 { rescan = true }
            watcher.handler(Events(paths: paths, rescan: rescan))
        }
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else {
            return nil
        }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            return nil
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
