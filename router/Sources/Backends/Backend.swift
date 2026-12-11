import Foundation
import RouterCore

public enum BackendError: Error, CustomStringConvertible {
    case guardrail(String)
    case unavailable(String)
    case failed(String)

    public var description: String {
        switch self {
        case .guardrail(let m): return "guardrail: \(m)"
        case .unavailable(let m): return "unavailable: \(m)"
        case .failed(let m): return "error: \(m)"
        }
    }

    /// Short label for the route log.
    public var outcome: String {
        switch self {
        case .guardrail: return "guardrail"
        case .unavailable: return "unavailable"
        case .failed(let m): return "error: " + String(m.prefix(200))
        }
    }
}

/// Anything that can answer one question about one document.
public protocol Backend: Sendable {
    var target: Target { get }
    func answer(instructions: String, prompt: String, maxTokens: Int) async throws -> String
}

/// Same instructions as bench/run_bench.py, so router answers compare with the benchmark.
public let benchInstructions =
    "You answer questions about the benefits plan document provided. " +
    "Use only the document. If the answer is not in the document, reply exactly: " +
    "Not in the document. Keep answers to one or two sentences."

public func benchPrompt(document: String, question: String) -> String {
    "Document:\n\n\(document)\n\nQuestion: \(question)"
}
