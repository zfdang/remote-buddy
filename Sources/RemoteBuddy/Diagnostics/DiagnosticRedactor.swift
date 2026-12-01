import CryptoKit
import Foundation

enum DiagnosticRedactor {
    /// Per-process salt keeps redactions correlated within one session while preventing offline dictionary lookups across logs.
    private static let sessionSalt = UUID().uuidString

    private static let knownFactoryNames: Set<String> = [
        "mi rc", "siri remote", "apple tv remote", "apple remote",
        "chromecast remote", "google tv remote",
        "macbook pro speakers", "macbook air speakers", "imac speakers",
        "mac mini speakers", "mac studio speakers", "mac pro speakers",
        "built-in output", "built-in microphone", "external headphones",
        "display audio", "buddy microphone"
    ]

    private static let sensitivePatterns = [
        (#"(?i)(?:file://)?/(?:Users|home)/[^/\r\n"'<>]+?(?:/[^\r\n"'<>]*?)?(?=\s+[\w.]+[=:]|["'<>\r\n]|$)"#, "[private-path]"),
        (#"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b"#, "[private-uuid]"),
        (#"(?i)(?<![0-9a-f])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f])"#, "[private-address]")
    ].compactMap { pattern, replacement in
        (try? NSRegularExpression(pattern: pattern)).map { (expression: $0, replacement: replacement) }
    }

    static func redactedLogText(_ text: String) -> String {
        sensitivePatterns.reduce(text) { value, pattern in
            pattern.expression.stringByReplacingMatches(in: value,
                range: NSRange(value.startIndex..., in: value), withTemplate: pattern.replacement)
        }
    }

    /// Normalizes and redacts peripheral and device names before they enter logs or public diagnostic reports.
    /// Known factory model names are retained; any personalized or arbitrary names are masked.
    static func redactedDeviceName(_ rawName: String?) -> String {
        guard let name = rawName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return "unknown"
        }
        let lower = name.lowercased()
        if knownFactoryNames.contains(lower) ||
            RemoteModel.allCases.contains(where: { RemoteDeviceNamePolicy.isFactoryName(name, model: $0) }) {
            return name
        }
        let digest = SHA256.hash(data: Data("\(sessionSalt):\(name)".utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        return "device_\(hex)"
    }
}
