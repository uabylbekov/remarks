import Testing
@testable import RemarksCore

@Suite("Debouncer")
@MainActor
struct DebouncerTests {
    /// Cancellation deliberately does not finish this sleep, so tests also exercise the cancellation check after it.
    @MainActor
    private final class ManualSleep {
        private var waiters: [CheckedContinuation<Void, Error>] = []
        private var startWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
        private var started = 0

        var sleep: @Sendable (Duration) async throws -> Void {
            { [self] _ in try await wait() }
        }

        private func wait() async throws {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(continuation)
                started += 1
                let ready = startWaiters.filter { $0.count <= started }
                startWaiters.removeAll { $0.count <= started }
                ready.forEach { $0.continuation.resume() }
            }
        }

        func waitUntilStarted(_ count: Int) async {
            guard started < count else { return }
            await withCheckedContinuation { startWaiters.append((count, $0)) }
        }

        func finishNext() {
            guard !waiters.isEmpty else { return }
            waiters.removeFirst().resume()
        }

        func finishAll() {
            let current = waiters
            waiters = []
            current.forEach { $0.resume() }
        }
    }

    @Test("Waiting for pending work lets it finish without cancelling it")
    func waitForPendingWorkDoesNotCancel() async {
        let manual = ManualSleep()
        let debouncer = Debouncer(delay: .seconds(1), sleep: manual.sleep)
        var ran = false
        debouncer.schedule { ran = true }
        await manual.waitUntilStarted(1)
        let finishing = Task { @MainActor in manual.finishAll() }
        await debouncer.waitForPendingWork()
        await finishing.value
        #expect(ran)
    }

    @Test("Work runs once the wait is over")
    func runsAfterTheWait() async {
        let manual = ManualSleep()
        let debouncer = Debouncer(delay: .seconds(1), sleep: manual.sleep)
        var runs = 0
        await withCheckedContinuation { completion in
            debouncer.schedule {
                runs += 1
                completion.resume()
            }
            Task { @MainActor in
                await manual.waitUntilStarted(1)
                #expect(runs == 0)
                manual.finishAll()
            }
        }
        #expect(runs == 1)
    }

    @Test("A new request restarts the wait, and only the latest work runs")
    func latestRequestWins() async {
        let manual = ManualSleep()
        let debouncer = Debouncer(delay: .seconds(1), sleep: manual.sleep)
        var ran: [String] = []
        let first = debouncer.schedule { ran.append("first") }
        await manual.waitUntilStarted(1)
        let second = debouncer.schedule { ran.append("second") }
        await manual.waitUntilStarted(2)

        manual.finishNext()
        await first.value
        #expect(ran.isEmpty, "The replaced request finishes without running; the latest request is still waiting")

        manual.finishNext()
        await second.value
        #expect(ran == ["second"])
    }

    @Test("Cancelling stops work that has not run yet")
    func cancelStopsPendingWork() async {
        let manual = ManualSleep()
        let debouncer = Debouncer(delay: .seconds(1), sleep: manual.sleep)
        var runs = 0
        debouncer.schedule { runs += 1 }
        await manual.waitUntilStarted(1)
        let finishing = Task { @MainActor in manual.finishAll() }
        await debouncer.cancelAndWait()
        await finishing.value
        #expect(runs == 0)
    }

    @Test("Waiting for cancellation returns once running work has ended")
    func cancelAndWaitReturns() async {
        let manual = ManualSleep()
        let work = ManualSleep()
        let debouncer = Debouncer(delay: .seconds(1), sleep: manual.sleep)
        var ended = false
        debouncer.schedule {
            try? await work.sleep(.seconds(1))
            ended = true
        }
        await manual.waitUntilStarted(1)
        manual.finishAll()
        await work.waitUntilStarted(1)
        let finishing = Task { @MainActor in work.finishAll() }
        await debouncer.cancelAndWait()
        await finishing.value
        #expect(ended)
    }
}
