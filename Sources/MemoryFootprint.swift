//
//  MemoryFootprint.swift
//  SolaPraise
//
//  How much memory this process holds, as the system counts it against
//  the app — the number Activity Monitor shows and the one iOS ends an
//  app by.
//
//  WHY: memory that piles up is silent until the app is gone. Building
//  the song index once held 0.8 GB for a device's 4,400 videos — every
//  regular expression and string of every title read, autoreleased in one
//  loop on a task that let nothing go until it ended — and while a feed
//  came in, a new build began at every change beside the ones it
//  replaced: a dozen at once, 10 GB, and the user quit the app
//  (2026-11-27). Nothing looked wrong on screen and every check passed.
//  So the work that runs once for every video or song is measured: by
//  Tools/check-index-memory.swift before every commit, and in a Debug
//  build each time the index is built (SongIndexStore.update), which says
//  so in the console when it grew more than it should.
//
//  Foundation only: the check runs it.
//

import Foundation

enum MemoryFootprint {

    /// The process's physical footprint in bytes; nil where the system
    /// will not say.
    static var bytes: UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    static var megabytes: Double? { bytes.map { Double($0) / 1_048_576 } }

    /// The most a piece of work held over what was held when it began, in
    /// megabytes, sampled while it runs — the peak, not what is left: an
    /// autorelease pool gives everything back at the end, after the
    /// damage.
    final class Peak: @unchecked Sendable {
        private let start: UInt64
        private var top: UInt64
        private let lock = NSLock()
        private var timer: DispatchSourceTimer?

        /// Begins sampling, every `interval` seconds.
        init(every interval: TimeInterval = 0.05) {
            start = MemoryFootprint.bytes ?? 0
            top = start
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            timer.schedule(deadline: .now(), repeating: interval)
            timer.setEventHandler { [weak self] in self?.sample() }
            timer.resume()
            self.timer = timer
        }

        private func sample() {
            guard let now = MemoryFootprint.bytes else { return }
            lock.lock(); top = max(top, now); lock.unlock()
        }

        /// Stops sampling; the growth at its highest, in megabytes.
        func stop() -> Double {
            sample()
            timer?.cancel()
            timer = nil
            lock.lock(); defer { lock.unlock() }
            return Double(top - min(top, start)) / 1_048_576
        }
    }
}
