import Foundation

/// Runs work with a hard deadline. Unlike a task group, which waits for every child even
/// after a timeout, this returns at the deadline and leaves slow work to finish on its own.
enum Deadline {
    static func value<T: Sendable>(within timeout: Duration, _ work: @escaping @Sendable () async -> T) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let gate = Gate()
            let task = Task {
                let value = await work()
                if gate.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(for: timeout)
                if gate.claim() {
                    task.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}
