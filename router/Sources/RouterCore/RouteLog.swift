import Foundation

/// One line of the JSON Lines route log.
public struct Attempt: Codable, Sendable {
    public var target: Target
    public var role: String          // "primary", "fallback" or "second-opinion"
    public var latencySeconds: Double
    public var outcome: String       // "ok", "guardrail", "unavailable" or "error: ..."
    public var answer: String?
    public init(target: Target, role: String, latencySeconds: Double, outcome: String, answer: String?) {
        self.target = target; self.role = role; self.latencySeconds = latencySeconds
        self.outcome = outcome; self.answer = answer
    }
}

public struct RouteRecord: Codable, Sendable {
    public var time: String          // America/Toronto, with offset
    public var questionID: String?
    public var question: String
    public var features: Features
    public var conditions: Conditions
    public var decision: Decision
    public var attempts: [Attempt]
    public var answeredBy: Target?
    public var answer: String?
    public var agreement: Bool?
    public var flaggedForReview: Bool
    public var passed: Bool?
    /// Wall time for the whole request, second opinion included.
    public var totalSeconds: Double
    public init(time: String, questionID: String?, question: String, features: Features, conditions: Conditions,
                decision: Decision, attempts: [Attempt], answeredBy: Target?, answer: String?,
                agreement: Bool?, flaggedForReview: Bool, passed: Bool?, totalSeconds: Double) {
        self.time = time; self.questionID = questionID; self.question = question; self.features = features
        self.conditions = conditions; self.decision = decision; self.attempts = attempts
        self.answeredBy = answeredBy; self.answer = answer; self.agreement = agreement
        self.flaggedForReview = flaggedForReview; self.passed = passed
        self.totalSeconds = totalSeconds
    }
}

public enum Clock {
    public static let toronto = TimeZone(identifier: "America/Toronto")!

    public static func isoNow() -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = toronto
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }

    public static func stamp() -> String {
        let f = DateFormatter()
        f.timeZone = toronto
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}

public final class RouteLog {
    let url: URL
    let encoder: JSONEncoder

    public init(directory: URL, stamp: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent("route-\(stamp).jsonl")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    }

    public var path: String { url.path }

    public func append(_ record: RouteRecord) throws {
        var data = try encoder.encode(record)
        data.append(0x0A)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }
}
