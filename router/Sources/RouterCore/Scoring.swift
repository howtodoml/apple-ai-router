import Foundation

/// One benchmark question, as stored in bench/questions.json.
public struct BenchItem: Codable, Sendable {
    public var id: String
    public var task: String
    public var question: String
    public var expect_all: [[String]]?
    public var expect_json: [String: Double]?
}

/// The same keyword / JSON check as bench/run_bench.py, so router runs and target runs are scored alike.
public enum Scoring {
    public static func passed(_ item: BenchItem, _ text: String) -> Bool {
        if let want = item.expect_json {
            guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
                  let data = String(text[start...end]).data(using: .utf8),
                  let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return want.allSatisfy { key, value in (got[key] as? NSNumber)?.doubleValue == value }
        }
        let low = text.lowercased()
        return (item.expect_all ?? []).allSatisfy { group in
            group.contains { variant in
                let pattern = #"(?<![\w.,])"# + NSRegularExpression.escapedPattern(for: variant.lowercased()) + #"(?![\w])"#
                return low.range(of: pattern, options: .regularExpression) != nil
            }
        }
    }
}
