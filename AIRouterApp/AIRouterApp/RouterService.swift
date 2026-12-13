import Foundation
import RouterCore
import Backends

/// Builds the router the same way airouter-mcp does, and turns its results into text for people.
enum RouterService {
    static let projectPathKey = "projectPath"
    static let socketKey = "fmSocket"

    static var defaultProjectPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("apple-ai-router").path
    }

    /// $AIROUTER_PROJECT, then the app's setting, then ~/apple-ai-router.
    /// Siri and Shortcuts start the app from no particular folder, so ProjectRoot.find() can't be used here.
    static var projectRoot: URL {
        let env = ProcessInfo.processInfo.environment["AIROUTER_PROJECT"] ?? ""
        let stored = UserDefaults.standard.string(forKey: projectPathKey) ?? ""
        let path = !env.isEmpty ? env : (!stored.isEmpty ? stored : defaultProjectPath)
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    static var socketPath: String {
        let env = ProcessInfo.processInfo.environment["FM_SOCKET"] ?? ""
        let stored = UserDefaults.standard.string(forKey: socketKey) ?? ""
        return !env.isEmpty ? env : (!stored.isEmpty ? stored : "/tmp/fm.sock")
    }

    /// Built per request, so network, socket and model availability are current.
    static func makeRouter(offline: Bool) async throws -> Router {
        let root = projectRoot
        let document = root.appendingPathComponent("bench/corpus/benefits_plan.md")
        guard FileManager.default.fileExists(atPath: document.path) else {
            throw RouterAppError("No benefits plan at \(document.path). Set the project folder in AIRouterApp.")
        }
        return try await RouterFactory.make(documentURL: document,
                                            envURL: root.appendingPathComponent(".env.local"),
                                            socket: socketPath, offline: offline)
    }

    /// Routes and answers one question, and logs it.
    static func ask(_ question: String, offline: Bool) async throws -> RouteRecord {
        let router = try await makeRouter(offline: offline)
        let record = await router.route(id: nil, question: question)
        log(record)
        return record
    }

    /// The route and its reasons, with no model called.
    static func explain(_ question: String, offline: Bool) async throws -> String {
        let router = try await makeRouter(offline: offline)
        let (_, decision) = router.explain(question: question)
        let c = router.conditions
        var text = "Route: \(decision.routeLine)\n"
        text += decision.reasons.map { "- \($0)" }.joined(separator: "\n")
        text += "\n\nOnline: \(c.online)  On-device: \(c.onDeviceAvailable)  PCC: \(c.pccAvailable)  Azure: \(c.azureConfigured)"
        return text
    }

    /// One log file per day: results/route-app-<yyyyMMdd>.jsonl, Toronto time.
    static func log(_ record: RouteRecord) {
        let f = DateFormatter()
        f.timeZone = Clock.toronto
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        do {
            let log = try RouteLog(directory: projectRoot.appendingPathComponent("results"),
                                   stamp: "app-" + f.string(from: Date()))
            try log.append(record)
        } catch {
            print("AIRouterApp: could not write the route log: \(error)")
        }
    }

    /// Full text: answer, any second opinion, the flag, the route and its reasons.
    static func summary(_ r: RouteRecord) -> String {
        var text = "Answer (\(r.answeredBy?.rawValue ?? "none")): \(r.answer ?? "no answer")\n"
        if let second = r.attempts.first(where: { $0.role == "second-opinion" }) {
            text += "Second opinion (\(second.target.rawValue)): \(second.answer ?? second.outcome)\n"
        }
        if r.flaggedForReview { text += "FLAGGED FOR REVIEW: the answers disagree, or no check was possible.\n" }
        text += "Route: \(r.decision.routeLine)\n"
        text += r.decision.reasons.map { "- \($0)" }.joined(separator: "\n")
        text += String(format: "\n\nTotal: %.1f s", r.totalSeconds)
        return text
    }

    /// Short enough for Siri to read out.
    static func spoken(_ r: RouteRecord) -> String {
        guard let answer = r.answer, let by = r.answeredBy else {
            return "No model could answer that. Check that fm serve is running."
        }
        var text = "\(answer) (Answered \(by == .onDevice ? "on this Mac" : by == .pcc ? "by Private Cloud Compute" : "by Azure").)"
        if r.flaggedForReview { text += " This answer is flagged for review." }
        return text
    }
}

nonisolated struct RouterAppError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}
