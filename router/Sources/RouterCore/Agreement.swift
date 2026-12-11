import Foundation

/// Compares two answers by the facts that matter in a benefits answer:
/// percentages, dollar amounts, "not in the document" and "not covered".
/// Wording can differ freely; the facts can't.
public enum Agreement {
    public static func signature(_ text: String) -> Set<String> {
        let low = text.lowercased().replacingOccurrences(of: ",", with: "")
        var sig = Set<String>()
        for m in matches(#"(\d+(?:\.\d+)?)\s*%"#, in: low) { sig.insert("pct:" + m) }
        for m in matches(#"\$\s*(\d+(?:\.\d+)?)"#, in: low) { sig.insert("usd:" + m) }
        if low.contains("not in the document") { sig.insert("not-in-document") }
        let notCovered = #"\b(?:not|isn't|isn’t|won't|won’t)\s+(?:yet\s+)?(?:be\s+)?(?:covered|eligible)\b|\bnot\s+cover"#
        if low.range(of: notCovered, options: .regularExpression) != nil { sig.insert("not-covered") }
        return sig
    }

    public static func agree(_ a: String, _ b: String) -> Bool {
        signature(a) == signature(b)
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return re.matches(in: text, range: range).compactMap { m in
            guard m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }
}
