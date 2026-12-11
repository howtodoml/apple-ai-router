import Foundation
import Network

public enum Connectivity {
    /// True if macOS reports a usable network path. Waits at most two seconds for the first answer.
    public static func isOnline() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let once = ResumeOnce(continuation: continuation, monitor: monitor)
            let queue = DispatchQueue(label: "airouter.network")
            monitor.pathUpdateHandler = { path in once.finish(path.status == .satisfied) }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2) { once.finish(false) }
        }
    }
}

/// Resumes the continuation exactly once, whichever of the path update or the timeout comes first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private let continuation: CheckedContinuation<Bool, Never>
    private let monitor: NWPathMonitor

    init(continuation: CheckedContinuation<Bool, Never>, monitor: NWPathMonitor) {
        self.continuation = continuation
        self.monitor = monitor
    }

    func finish(_ value: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        monitor.cancel()
        continuation.resume(returning: value)
    }
}
