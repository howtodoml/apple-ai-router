import Foundation

/// Where a request can run.
public enum Target: String, Codable, Sendable, CaseIterable {
    case onDevice = "on-device"
    case pcc
    case azure
}

/// What the router notices about a request before choosing a target.
public struct Features: Codable, Sendable, Equatable {
    /// Rough size of the prompt: characters / 4. Tokenizers differ, so this is only an estimate.
    public var estimatedTokens: Int
    /// Health or benefits-claims words found in the question.
    public var healthTerms: [String]
    /// Patterns that suggest a conditional ("8 months after I enrolled") question.
    public var conditionalCues: [String]
    public var wantsJSON: Bool

    public var isHealth: Bool { !healthTerms.isEmpty }
    public var isConditional: Bool { !conditionalCues.isEmpty }
}

/// What the router knows about the machine at request time.
public struct Conditions: Codable, Sendable {
    public var online: Bool
    public var onDeviceAvailable: Bool
    public var pccAvailable: Bool
    public var azureConfigured: Bool
    /// Tokens the on-device model can take. Apple documents 4-8K, so the default is the low end.
    public var onDeviceContextTokens: Int

    public init(online: Bool, onDeviceAvailable: Bool, pccAvailable: Bool,
                azureConfigured: Bool, onDeviceContextTokens: Int = 4096) {
        self.online = online
        self.onDeviceAvailable = onDeviceAvailable
        self.pccAvailable = pccAvailable
        self.azureConfigured = azureConfigured
        self.onDeviceContextTokens = onDeviceContextTokens
    }
}

/// The router's choice, with every reason written down.
public struct Decision: Codable, Sendable, Equatable {
    public var primary: Target
    public var fallbacks: [Target]
    /// Asked alongside the primary target; if the two disagree the answer is flagged for review.
    public var secondOpinion: Target?
    /// Set when a second opinion was wanted but no target could give one.
    public var flagWithoutCheck: Bool
    public var reasons: [String]
}

public enum Policy {
    /// Words that put a question in health or benefits-claims territory.
    /// PCC refused two harmless questions like this in the benchmark (q02 generic drugs, q08 dental crown),
    /// and answered others, so the list is deliberately broad: we can't predict which ones it will refuse.
    public static let healthTerms = [
        "drug", "prescription", "dental", "crown", "bridge", "orthodont", "medical", "health",
        "therapy", "therapist", "massage", "physio", "chiropract", "counsel", "diagnos",
        "treatment", "ivf", "eye exam", "vision", "glasses", "contact lens", "surgery",
        "hospital", "medication", "doctor", "referral", "paramedical",
    ]

    /// Cues for "if this, then that" questions. Every model tested got q08 wrong.
    public static let conditionalPatterns = [
        #"\b\d+\s+(?:day|week|month|year)s?\s+(?:after|before|since)\b"#,
        #"\bif\s+(?:i|we|my|our)\b"#,
        #"\b(?:i|we)\s+(?:had|got)\b.*\b(?:done|enrolled|joined|started)\b"#,
    ]

    /// Room left for the answer when checking whether a prompt fits on-device.
    public static let answerReserveTokens = 500

    public static func features(question: String, document: String, instructions: String = "") -> Features {
        let low = question.lowercased()
        let health = healthTerms.filter { low.contains($0) }
        let cues = conditionalPatterns.filter { low.range(of: $0, options: .regularExpression) != nil }
        let chars = question.count + document.count + instructions.count
        return Features(estimatedTokens: chars / 4, healthTerms: health,
                        conditionalCues: cues, wantsJSON: low.contains("json"))
    }

    public static func decide(_ f: Features, _ c: Conditions) -> Decision {
        var reasons: [String] = []
        let fits = f.estimatedTokens + answerReserveTokens <= c.onDeviceContextTokens
        let pccUsable = c.online && c.pccAvailable && !f.isHealth
        let azureUsable = c.online && c.azureConfigured

        if f.isHealth {
            reasons.append("health wording (\(f.healthTerms.joined(separator: ", "))): not sent to PCC first, since PCC refused 2 of 12 benefits questions")
        }
        if !c.online { reasons.append("offline: on-device only") }

        var primary: Target
        if c.onDeviceAvailable && (fits || !c.online) {
            primary = .onDevice
            reasons.append(fits
                ? "fits on-device (~\(f.estimatedTokens) of \(c.onDeviceContextTokens) tokens): default target, 11/12 correct in the benchmark"
                : "too long for on-device (~\(f.estimatedTokens) tokens) but offline, so trying on-device anyway")
        } else if pccUsable {
            primary = .pcc
            reasons.append(c.onDeviceAvailable
                ? "too long for on-device (~\(f.estimatedTokens) tokens): PCC has a 32K context"
                : "on-device model unavailable: using PCC")
        } else if azureUsable {
            primary = .azure
            reasons.append("on-device can't take it and PCC is ruled out: Azure, so the data leaves the device")
        } else {
            primary = .onDevice
            reasons.append("no other target usable: trying on-device")
        }

        // Fallbacks, in order, never repeating the primary.
        var fallbacks: [Target] = []
        if primary != .onDevice && c.onDeviceAvailable { fallbacks.append(.onDevice) }
        if primary != .pcc && pccUsable { fallbacks.append(.pcc) }
        if primary != .azure && azureUsable { fallbacks.append(.azure) }

        var second: Target? = nil
        var flagWithoutCheck = false
        if f.isConditional {
            if azureUsable && primary != .azure {
                second = .azure
                reasons.append("conditional question: asking Azure for a second opinion, flag if they disagree (every target failed q08)")
            } else if primary != .onDevice && c.onDeviceAvailable && fits {
                second = .onDevice
                reasons.append("conditional question: asking on-device for a second opinion")
            } else {
                flagWithoutCheck = true
                reasons.append("conditional question but no second target available: flagged for review")
            }
        }
        return Decision(primary: primary, fallbacks: fallbacks, secondOpinion: second,
                        flagWithoutCheck: flagWithoutCheck, reasons: reasons)
    }
}

public extension Decision {
    /// One line for people: "pcc, then on-device, azure; second opinion from azure".
    var routeLine: String {
        primary.rawValue +
            (fallbacks.isEmpty ? "" : ", then " + fallbacks.map(\.rawValue).joined(separator: ", ")) +
            (secondOpinion.map { "; second opinion from \($0.rawValue)" } ?? "")
    }
}
