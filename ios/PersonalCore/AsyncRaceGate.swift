import Foundation

/// Lock-guarded first-wins gate used to race an async channel call against a timeout without
/// structured `withTaskGroup` awaiting a non-cooperative channel past the deadline.
final class AsyncRaceGate<Success: Sendable, Failure: Error & Sendable>: @unchecked Sendable {
    typealias RaceResult = Result<Success, Failure>

    private let lock = NSLock()
    private var continuation: CheckedContinuation<RaceResult, Never>?
    private var pendingResult: RaceResult?
    private var finished = false
    private var tasks: [Task<Void, Never>] = []

    func setTasks(_ newTasks: [Task<Void, Never>]) {
        let shouldCancel = lock.withLock {
            tasks = newTasks
            return finished
        }
        if shouldCancel {
            for task in newTasks { task.cancel() }
        }
    }

    func attachContinuation(_ cont: CheckedContinuation<RaceResult, Never>) {
        let immediate: RaceResult? = lock.withLock {
            if let pending = pendingResult {
                pendingResult = nil
                return pending
            }
            continuation = cont
            return nil
        }
        if let immediate {
            cont.resume(returning: immediate)
        }
    }

    func finish(with result: RaceResult) {
        let (cont, tasksToCancel): (CheckedContinuation<RaceResult, Never>?, [Task<Void, Never>]) = lock.withLock {
            guard !finished else { return (nil, []) }
            finished = true
            let captured = tasks
            tasks = []
            if let existing = continuation {
                continuation = nil
                return (existing, captured)
            } else {
                pendingResult = result
                return (nil, captured)
            }
        }
        for task in tasksToCancel { task.cancel() }
        cont?.resume(returning: result)
    }
}
