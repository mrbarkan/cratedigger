import Foundation

/// Runs `work`, which may hang (a device that does not answer), off the main
/// actor. After `seconds` without an answer it goes on with `fallback`, and a
/// late answer is dropped.
public func answer<Answer: Sendable>(within seconds: Double, or fallback: Answer,
                                     _ work: @escaping @Sendable () -> Answer) async -> Answer {
    await withCheckedContinuation { continuation in
        let first = FirstAnswer(continuation)
        DispatchQueue.global(qos: .userInitiated).async { first.give(work()) }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { first.give(fallback) }
    }
}

private final class FirstAnswer<Answer: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Answer, Never>?

    init(_ continuation: CheckedContinuation<Answer, Never>) { self.continuation = continuation }

    func give(_ answer: Answer) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: answer)
    }
}
