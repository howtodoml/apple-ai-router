import Foundation
import RouterCore

/// Runs a decision: the primary target, then fallbacks, with any second opinion in parallel.
public struct Router: Sendable {
    public let backends: [Target: any Backend]
    public let conditions: Conditions
    public let document: String
    public let maxTokens: Int

    public init(backends: [Target: any Backend], conditions: Conditions, document: String, maxTokens: Int) {
        self.backends = backends
        self.conditions = conditions
        self.document = document
        self.maxTokens = maxTokens
    }

    /// The decision alone, with no model called.
    public func explain(question: String) -> (Features, Decision) {
        let f = Policy.features(question: question, document: document, instructions: benchInstructions)
        return (f, Policy.decide(f, conditions))
    }

    public func route(id: String?, question: String) async -> RouteRecord {
        let start = Date()
        let (features, decision) = explain(question: question)
        let prompt = benchPrompt(document: document, question: question)

        async let second: Attempt? = attempt(decision.secondOpinion, role: "second-opinion", prompt: prompt)
        var attempts: [Attempt] = []
        var answer: String? = nil
        var answeredBy: Target? = nil
        for (index, target) in ([decision.primary] + decision.fallbacks).enumerated() {
            guard let a = await attempt(target, role: index == 0 ? "primary" : "fallback", prompt: prompt) else { continue }
            attempts.append(a)
            if a.outcome == "ok" { answer = a.answer; answeredBy = target; break }
        }
        var agreement: Bool? = nil
        var flagged = decision.flagWithoutCheck
        if let s = await second {
            attempts.append(s)
            if s.outcome == "ok", let mine = answer, let theirs = s.answer {
                agreement = Agreement.agree(mine, theirs)
                flagged = flagged || agreement == false
            } else {
                flagged = true
            }
        }
        if answer == nil { flagged = true }
        return RouteRecord(time: Clock.isoNow(), questionID: id, question: question, features: features,
                           conditions: conditions, decision: decision, attempts: attempts,
                           answeredBy: answeredBy, answer: answer, agreement: agreement,
                           flaggedForReview: flagged, passed: nil,
                           totalSeconds: Date().timeIntervalSince(start))
    }

    func attempt(_ target: Target?, role: String, prompt: String) async -> Attempt? {
        guard let target else { return nil }
        guard let backend = backends[target] else {
            return Attempt(target: target, role: role, latencySeconds: 0, outcome: "unavailable", answer: nil)
        }
        let start = Date()
        do {
            let text = try await backend.answer(instructions: benchInstructions, prompt: prompt, maxTokens: maxTokens)
            return Attempt(target: target, role: role, latencySeconds: Date().timeIntervalSince(start),
                           outcome: "ok", answer: text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch let error as BackendError {
            return Attempt(target: target, role: role, latencySeconds: Date().timeIntervalSince(start),
                           outcome: error.outcome, answer: nil)
        } catch {
            return Attempt(target: target, role: role, latencySeconds: Date().timeIntervalSince(start),
                           outcome: "error: \(error)", answer: nil)
        }
    }
}

/// Builds a Router from the machine's current state: network, on-device model, fm serve socket, Azure settings.
public enum RouterFactory {
    public static func make(documentURL: URL, envURL: URL, socket: String, offline: Bool = false,
                            contextTokens: Int = 4096, maxTokens: Int = 300) async throws -> Router {
        let document = try String(contentsOf: documentURL, encoding: .utf8)
        let env = EnvFile.load(envURL)
        let azure = AzureBackend(env: env)
        var online = false
        if !offline { online = await Connectivity.isOnline() }
        let conditions = Conditions(
            online: online,
            onDeviceAvailable: OnDeviceBackend.isAvailable,
            pccAvailable: FMServeBackend.isAvailable(socketPath: socket),
            azureConfigured: azure != nil,
            onDeviceContextTokens: contextTokens)
        var backends: [Target: any Backend] = [
            .onDevice: OnDeviceBackend(),
            .pcc: FMServeBackend(socketPath: socket),
        ]
        if let azure { backends[.azure] = azure }
        return Router(backends: backends, conditions: conditions, document: document, maxTokens: maxTokens)
    }
}

/// Finds ~/apple-ai-router: $AIROUTER_PROJECT if set, otherwise the nearest folder holding
/// bench/questions.json above the current folder or above the executable.
/// An MCP client may start the server from any folder, so the executable's location matters.
public enum ProjectRoot {
    public static func find() -> URL {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["AIROUTER_PROJECT"], !env.isEmpty {
            return URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
        }
        let starts = [URL(fileURLWithPath: fm.currentDirectoryPath),
                      URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()]
        for start in starts {
            var dir = start
            for _ in 0..<6 {
                if fm.fileExists(atPath: dir.appendingPathComponent("bench/questions.json").path) { return dir }
                dir.deleteLastPathComponent()
            }
        }
        return URL(fileURLWithPath: fm.currentDirectoryPath)
    }
}
