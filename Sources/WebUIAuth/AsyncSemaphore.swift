import Synchronization

// MARK: - AsyncSemaphore

/// an async counting semaphore — the auth-side gate for expensive
/// verifications (`argon2`). `wait()` suspends the calling task until a
/// permit is available; `signal()` releases one. backed by a `Mutex`
/// (Swift `Synchronization`) and task suspensions, so no thread is ever
/// blocked (unlike a dispatch semaphore). the queue is fifo: `signal()`
/// resumes the longest-parked waiter first; resumption itself is scheduled
/// cooperatively by the executor.
///
/// `wait()` collapses the permit check and the waiter enqueue into a single
/// critical section, so a `signal()` racing the check can never strand the
/// caller (the earlier split-lock shape lost a wakeup under contention).
/// `acquire()` adds cancellation: a cancelled acquire always throws
/// `CancellationError` and never keeps a permit. `withPermit(_:)` is the
/// scoped form — it signals on both return and throw.
///
/// the waiter queue is head-indexed: popping advances a cursor instead of
/// shifting the array, and the dead prefix is compacted only when it is
/// worth the move. waiters are resumed *outside* the mutex so the resumed
/// task never runs while the lock is held.
public final class AsyncSemaphore: Sendable {
    private enum Waiter {
        case nonThrowing(CheckedContinuation<Void, Never>)
        case throwing(id: UInt64, CheckedContinuation<Void, any Error>)
        var id: UInt64? {
            switch self {
            case .nonThrowing: return nil
            case .throwing(let id, _): return id
            }
        }
    }

    /// the cancellation handshake for one `acquire()`: a waiter is
    /// `registering` before its continuation body runs, `parked` once its
    /// continuation is queued, and `cancelled` when `onCancel` won the race
    /// against the body. every path removes the entry, so the map never
    /// outlives a waiter.
    private enum CancelState { case registering, parked, cancelled }

    private struct State {
        var permits: Int
        var waiters: [Waiter] = []
        var head: Int = 0
        var nextID: UInt64 = 1
        var cancelStates: [UInt64: CancelState] = [:]

        var activeWaiterCount: Int { waiters.count - head }

        mutating func popFront() -> Waiter? {
            guard head < waiters.count else { return nil }
            let w = waiters[head]
            head += 1
            if head == waiters.count {
                waiters.removeAll(keepingCapacity: true)
                head = 0
            } else if head >= 64 && head * 2 >= waiters.count {
                waiters.removeFirst(head)
                head = 0
            }
            return w
        }

        mutating func removeWaiter(id: UInt64) -> CheckedContinuation<Void, any Error>? {
            var i = head
            while i < waiters.count {
                if waiters[i].id == id {
                    let removed = waiters.remove(at: i)
                    if head == waiters.count {
                        waiters.removeAll(keepingCapacity: true)
                        head = 0
                    }
                    if case .throwing(_, let cont) = removed { return cont }
                    return nil
                }
                i += 1
            }
            return nil
        }
    }

    private let state: Mutex<State>

    /// - Parameter permits: the number of concurrent holders.
    public init(permits: Int) {
        precondition(permits > 0, "AsyncSemaphore requires at least one permit")
        self.state = Mutex(State(permits: permits))
    }

    /// the number of waiters currently parked (allows tests to stage parks
    /// deterministically and serves as an admission-pressure gauge).
    public var waiterCount: Int { state.withLock { $0.activeWaiterCount } }

    /// acquire a permit, suspending until one is released.
    public func wait() async {
        await withCheckedContinuation { continuation in
            let immediate: Bool = state.withLock { s in
                if s.permits > 0 {
                    s.permits -= 1
                    return true
                }
                s.waiters.append(.nonThrowing(continuation))
                return false
            }
            if immediate { continuation.resume() }
        }
    }

    /// acquire a permit, suspending until one is released or the calling
    /// task is cancelled. a cancelled acquire throws `CancellationError`
    /// and consumes no permit.
    public func acquire() async throws {
        try Task.checkCancellation()
        if takePermitIfAvailable() { return }
        let waiterID: UInt64 = state.withLock { s in
            let id = s.nextID
            s.nextID &+= 1
            s.cancelStates[id] = .registering
            return id
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                enum Decision { case immediate, cancelled, parked }
                let decision: Decision = state.withLock { s in
                    if s.cancelStates[waiterID] == .cancelled || Task.isCancelled {
                        s.cancelStates.removeValue(forKey: waiterID)
                        return .cancelled
                    }
                    if s.permits > 0 {
                        s.permits -= 1
                        s.cancelStates.removeValue(forKey: waiterID)
                        return .immediate
                    }
                    s.cancelStates[waiterID] = .parked
                    s.waiters.append(.throwing(id: waiterID, continuation))
                    return .parked
                }
                switch decision {
                case .immediate: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .parked: break
                }
            }
        } onCancel: {
            let cont: CheckedContinuation<Void, any Error>? = state.withLock { s in
                switch s.cancelStates[waiterID] {
                case nil, .cancelled: return nil
                case .registering:
                    s.cancelStates[waiterID] = .cancelled
                    return nil
                case .parked:
                    s.cancelStates.removeValue(forKey: waiterID)
                    return s.removeWaiter(id: waiterID)
                }
            }
            cont?.resume(throwing: CancellationError())
        }
    }

    /// run `body` while holding one permit. the permit is released on both
    /// a normal return and a thrown error.
    public func withPermit<T: Sendable>(_ body: () async throws -> T) async throws -> T {
        try await acquire()
        do {
            let result = try await body()
            signal()
            return result
        } catch {
            signal()
            throw error
        }
    }

    /// release a permit, resuming the next waiter if one is queued.
    public func signal() {
        let waiter: Waiter? = state.withLock { s in
            if let w = s.popFront() {
                if let id = w.id { s.cancelStates.removeValue(forKey: id) }
                return w
            }
            s.permits += 1
            return nil
        }
        switch waiter {
        case .nonThrowing(let cont): cont.resume()
        case .throwing(_, let cont): cont.resume()
        case nil: break
        }
    }

    // MARK: sync critical sections

    private func takePermitIfAvailable() -> Bool {
        state.withLock { s in
            guard s.permits > 0 else { return false }
            s.permits -= 1
            return true
        }
    }
}
