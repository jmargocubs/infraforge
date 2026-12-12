// SPDX-License-Identifier: MPL-2.0
import Foundation
import NIOCore
import Synchronization

/// A one-shot result that can be completed from any thread and awaited with cancellation.
final class Completion<Value: Sendable>: Sendable {
    private struct State {
        var result: Result<Value, any Error>?
        var waiters: [Int: CheckedContinuation<Value, any Error>] = [:]
        var nextID = 0
    }
    private let state = Mutex(State())

    init() {}

    func finish(_ result: Result<Value, any Error>) {
        let waiters = state.withLock { s -> [CheckedContinuation<Value, any Error>] in
            guard s.result == nil else { return [] }
            s.result = result
            defer { s.waiters = [:] }
            return Array(s.waiters.values)
        }
        for waiter in waiters { waiter.resume(with: result) }
    }

    func succeed(_ value: Value) { finish(.success(value)) }
    func fail(_ error: any Error) { finish(.failure(error)) }

    /// Cancelling the waiting task releases only that waiter.
    func value() async throws -> Value {
        let id = state.withLock { s in s.nextID += 1; return s.nextID }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let ready = state.withLock { s -> Result<Value, any Error>? in
                    if let result = s.result { return result }
                    if Task.isCancelled { return .failure(CancellationError()) }
                    s.waiters[id] = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            state.withLock { $0.waiters.removeValue(forKey: id) }?.resume(throwing: CancellationError())
        }
    }
}

extension EventLoopFuture where Value: Sendable {
    func cancellableValue() async throws -> Value {
        let completion = Completion<Value>()
        whenComplete { completion.finish($0) }
        return try await completion.value()
    }
}

/// Runs `body`, cancelling it and throwing `SSHError.timedOut` when the limit passes.
func withTimeout<T: Sendable>(
    _ limit: Duration, _ operation: String, _ body: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await body() }
        group.addTask {
            try await Task.sleep(for: limit)
            throw SSHError.timedOut(operation)
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
