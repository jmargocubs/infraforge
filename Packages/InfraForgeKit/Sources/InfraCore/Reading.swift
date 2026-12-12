// SPDX-License-Identifier: MPL-2.0
import Foundation

/// A value together with how far it can be trusted. Missing data is never a zero.
public enum Reading<Value: Sendable>: Sendable {
    case live(Value, at: Date)
    case cached(Value, at: Date, reason: String)
    case stale(Value, at: Date, reason: String)
    case unavailable(reason: String)
    case unsupported(reason: String)

    public var value: Value? {
        switch self {
        case .live(let v, _), .cached(let v, _, _), .stale(let v, _, _): v
        case .unavailable, .unsupported: nil
        }
    }

    /// Demotes a reading after a failed refresh, based on the age of its value.
    public func failed(_ reason: String, now: Date, staleAfter: TimeInterval) -> Reading {
        switch self {
        case .live(let v, let at), .cached(let v, let at, _), .stale(let v, let at, _):
            now.timeIntervalSince(at) > staleAfter
                ? .stale(v, at: at, reason: reason)
                : .cached(v, at: at, reason: reason)
        case .unavailable: .unavailable(reason: reason)
        case .unsupported: self
        }
    }
}
