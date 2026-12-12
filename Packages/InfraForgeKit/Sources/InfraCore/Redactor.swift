// SPDX-License-Identifier: MPL-2.0
import Foundation

/// Best-effort scrubbing for anything that leaves the app (diagnostics, logs, shared reports).
/// Pattern matching cannot find every secret; never rely on it to publish raw server output.
public struct Redactor: Sendable {
    private let known: [String]

    /// - Parameter known: exact strings that identify this installation (host names, user names).
    public init(known: [String] = []) {
        self.known = known.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
    }

    public func redact(_ text: String) -> String {
        var out = text
        for value in known {
            out = out.replacingOccurrences(of: value, with: "[redacted]", options: .caseInsensitive)
        }
        let rules: [(String, String)] = [
            (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#, "[private key]"),
            (#"(?i)\b(bearer)\s+[A-Za-z0-9._~+/=-]{8,}"#, "$1 [token]"),
            (#"(?i)\b(api[_-]?key|x-api-key|token|password|passwd|secret)(["']?\s*[:=]\s*["']?)[^\s"'&,;}]+"#, "$1$2[redacted]"),
            (#"(?i)([a-z][a-z0-9+.-]*://)[^/\s:@]+:[^/\s@]+@"#, "$1[credentials]@"),
            (#"\bsa_[A-Za-z0-9_-]{8,}"#, "[token]"),
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[email]"),
            (#"\b[a-fA-F0-9]{32,}\b"#, "[hex]"),
            (#"\b(?:\d{1,3}\.){3}\d{1,3}\b"#, "[ip]"),
            (#"\b(?:[a-fA-F0-9]{1,4}:){4,7}[a-fA-F0-9]{1,4}\b"#, "[ip]"),
            (#"\b[a-z0-9-]+(?:\.[a-z0-9-]+)*\.ts\.net\b"#, "[tailnet host]"),
        ]
        for (pattern, replacement) in rules {
            out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return out
    }
}
