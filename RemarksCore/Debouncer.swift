import Foundation

/// Runs the latest request once nothing new has come in for `delay`. Every request restarts the wait, so a burst of
/// them (typing, a changing search field, a resizing window) ends in one run.
@MainActor
public final class Debouncer {
    private let delay: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    private var pending: Task<Void, Never>?

    /// - Parameter sleep: how to wait; tests pass one they control, so they do not wait for real time.
    public init(delay: Duration, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.delay = delay
        self.sleep = sleep
    }

    deinit {
        pending?.cancel()
    }

    /// Replaces any request still waiting. The returned task observes this request even after it is replaced.
    @discardableResult
    public func schedule(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        pending?.cancel()
        let (delay, sleep) = (delay, sleep)
        let request = Task {
            try? await sleep(delay)
            guard !Task.isCancelled else { return }
            await work()
        }
        pending = request
        return request
    }

    /// Observes completion of the current request without cancelling or rescheduling it.
    public func waitForPendingWork() async {
        await pending?.value
    }

    /// Drops the request that is waiting. Work that has already started is cancelled, not stopped.
    public func cancel() {
        pending?.cancel()
        pending = nil
    }

    /// Like `cancel()`, and returns once work that had already started has ended.
    public func cancelAndWait() async {
        let last = pending
        cancel()
        await last?.value
    }
}
