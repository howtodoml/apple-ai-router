import Foundation
import RouterCore
import Backends

/// A Model Context Protocol server for the router, over stdio.
/// Each line on stdin is one JSON-RPC message; each reply is one line on stdout.
/// Nothing else may go to stdout, so diagnostics go to stderr.
///
/// Tools:
///   route_question  route a question about a document and return the answer, the route and why
///   explain_route   return the route and why, without calling any model
@main
struct MCPServer {
    static let serverName = "airouter"
    static let serverVersion = "0.1.0"
    static let defaultProtocol = "2025-06-18"

    static func main() async {
        let root = ProjectRoot.find()
        let socket = ProcessInfo.processInfo.environment["FM_SOCKET"] ?? "/tmp/fm.sock"
        let log = try? RouteLog(directory: root.appendingPathComponent("results"), stamp: "mcp-" + Clock.stamp())
        stderr("airouter-mcp: project \(root.path), log \(log?.path ?? "none")")

        while let line = readLine(strippingNewline: true) {
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard let data = line.data(using: .utf8),
                  let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "parse error"] as [String: Any]])
                continue
            }
            // Notifications (no id) need no reply.
            guard let id = message["id"] else { continue }
            let method = message["method"] as? String ?? ""
            let params = message["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                let requested = params["protocolVersion"] as? String ?? defaultProtocol
                reply(id, [
                    "protocolVersion": requested,
                    "capabilities": ["tools": ["listChanged": false]],
                    "serverInfo": ["name": serverName, "version": serverVersion],
                    "instructions": "Routes questions about a benefits-plan document to the on-device Apple model, Apple's Private Cloud Compute, or Azure OpenAI, and says why. Answers to conditional questions are checked against a second model and flagged when they disagree.",
                ])
            case "ping":
                reply(id, [:])
            case "tools/list":
                reply(id, ["tools": tools])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let args = params["arguments"] as? [String: Any] ?? [:]
                let result = await call(name, args, root: root, socket: socket, log: log)
                reply(id, result)
            default:
                send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "method not found: \(method)"] as [String: Any]])
            }
        }
    }

    static var tools: [[String: Any]] {
        let input: [String: Any] = [
            "type": "object",
            "properties": [
                "question": ["type": "string", "description": "The question to answer from the document."],
                "document_path": ["type": "string", "description": "Optional path to a text or Markdown document. Defaults to the fictional benefits plan in bench/corpus."],
                "offline": ["type": "boolean", "description": "Optional. Treat the Mac as offline, so only the on-device model is used."],
            ],
            "required": ["question"],
        ]
        return [
            ["name": "route_question",
             "title": "Route and answer a question",
             "description": "Answers a question about a document using the on-device Apple model, Private Cloud Compute or Azure OpenAI, chosen per request. Returns the answer, which model gave it, the reasons for the route, and whether the answer is flagged for review.",
             "inputSchema": input,
             "annotations": ["readOnlyHint": true, "openWorldHint": true]],
            ["name": "explain_route",
             "title": "Explain a route",
             "description": "Shows which model the router would use for a question and why, without calling any model.",
             "inputSchema": input,
             "annotations": ["readOnlyHint": true, "openWorldHint": false]],
        ]
    }

    static func call(_ name: String, _ args: [String: Any], root: URL, socket: String, log: RouteLog?) async -> [String: Any] {
        guard let question = args["question"] as? String, !question.isEmpty else {
            return toolError("question is required")
        }
        let documentURL = (args["document_path"] as? String).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            ?? root.appendingPathComponent("bench/corpus/benefits_plan.md")
        let router: Router
        do {
            // Built per call, so network, socket and model availability are current.
            router = try await RouterFactory.make(
                documentURL: documentURL, envURL: root.appendingPathComponent(".env.local"),
                socket: socket, offline: args["offline"] as? Bool ?? false)
        } catch {
            return toolError("could not read the document at \(documentURL.path): \(error)")
        }

        switch name {
        case "explain_route":
            let (features, decision) = router.explain(question: question)
            var text = "Route: \(routeLine(decision))\n"
            text += decision.reasons.map { "- \($0)" }.joined(separator: "\n")
            return ["content": [["type": "text", "text": text]],
                    "structuredContent": ["features": encode(features), "decision": encode(decision),
                                          "conditions": encode(router.conditions)],
                    "isError": false]
        case "route_question":
            let record = await router.route(id: nil, question: question)
            try? log?.append(record)
            var text = "Answer (\(record.answeredBy?.rawValue ?? "none")): \(record.answer ?? "no answer")\n"
            if let second = record.attempts.first(where: { $0.role == "second-opinion" }) {
                text += "Second opinion (\(second.target.rawValue)): \(second.answer ?? second.outcome)\n"
            }
            if record.flaggedForReview { text += "FLAGGED FOR REVIEW: the answers disagree, or no check was possible.\n" }
            text += "Route: \(routeLine(record.decision))\n"
            text += record.decision.reasons.map { "- \($0)" }.joined(separator: "\n")
            return ["content": [["type": "text", "text": text]],
                    "structuredContent": encode(record),
                    "isError": record.answer == nil]
        default:
            return toolError("unknown tool \(name)")
        }
    }

    static func routeLine(_ d: Decision) -> String {
        d.primary.rawValue +
            (d.fallbacks.isEmpty ? "" : ", then " + d.fallbacks.map(\.rawValue).joined(separator: ", ")) +
            (d.secondOpinion.map { "; second opinion from \($0.rawValue)" } ?? "")
    }

    static func toolError(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    /// Codable value -> JSON object, for structuredContent.
    static func encode<T: Encodable>(_ value: T) -> Any {
        guard let data = try? JSONEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: data) else { return [:] as [String: Any] }
        return object
    }

    static func reply(_ id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else {
            stderr("airouter-mcp: could not encode a reply")
            return
        }
        FileHandle.standardOutput.write(data + Data([0x0A]))
    }

    static func stderr(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}
