//
//  CloudFileRead.swift
//  SolaPraise
//
//  Reading a file that may still be only in iCloud Drive — the 「찬양 악보」
//  folder's index and its charts (ChartFolder).
//
//  A coordinated read downloads such a file first. The plain, blocking
//  call holds its thread for as long as that takes: offline, for good. Run
//  from a Swift task it held one of the shared pool's few threads, and
//  each open of 작업실 took another, until nothing else on that pool could
//  run. Here the wait holds no thread: the coordinator calls back when the
//  file is here, and an awaited read gives up after a set time while the
//  download goes on (Tools/check-cloud-read.swift holds a file and counts).
//

import Foundation

enum CloudFileRead {

    enum Outcome: Sendable, Equatable {
        case data(Data)
        /// Not in the folder (moved, deleted, never there).
        case missing
        /// In iCloud, not on this device yet; a download has been asked for.
        case notDownloaded
    }

    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "CloudFileRead"
        queue.qualityOfService = .userInitiated
        return queue
    }()

    /// Reads `url`, inside the security scope of `scope` (the folder the
    /// user picked) when one is given. `done` is called once, on a
    /// background queue, when the coordinator lets the file be read —
    /// after its download, however long that takes.
    static func read(_ url: URL, scope: URL?, then done: @escaping @Sendable (Outcome) -> Void) {
        let scoped = scope?.startAccessingSecurityScopedResource() ?? false
        let intent = NSFileAccessIntent.readingIntent(with: url, options: [])
        NSFileCoordinator().coordinate(with: [intent], queue: queue) { error in
            defer { if scoped { scope?.stopAccessingSecurityScopedResource() } }
            if error == nil, let data = try? Data(contentsOf: intent.url) {
                done(.data(data))
            } else {
                done(onDevice(url) ? .missing : .notDownloaded)
            }
        }
    }

    /// The same, awaited for at most `seconds`: nil when the file has not
    /// come by then. The read itself goes on — iCloud keeps downloading —
    /// and `finished` is called when it ends, whenever that is.
    static func read(_ url: URL, scope: URL?, waitingAtMost seconds: Double,
                     finished: @escaping @Sendable () -> Void = {}) async -> Outcome? {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            read(url, scope: scope) { outcome in
                once.resume(outcome)
                finished()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.resume(nil) }
        }
    }

    /// False for a file iCloud has not brought down yet — and asks for it,
    /// so that a later read finds it here.
    private static func onDevice(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
              values.isUbiquitousItem == true,
              values.ubiquitousItemDownloadingStatus != .current else { return true }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return false
    }

    /// Resumes a continuation the first time only: the read and the
    /// deadline race for it.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Outcome?, Never>?
        init(_ continuation: CheckedContinuation<Outcome?, Never>) { self.continuation = continuation }
        func resume(_ outcome: Outcome?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: outcome)
        }
    }
}
