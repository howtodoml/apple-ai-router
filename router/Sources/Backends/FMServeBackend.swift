import Foundation
import RouterCore

/// Apple's model on Private Cloud Compute, reached through `fm serve --socket`.
///
/// Calling PrivateCloudComputeLanguageModel directly needs a managed entitlement from Apple.
/// The fm CLI reaches PCC without it, so the router talks to fm serve's OpenAI-style endpoint,
/// the same way bench/run_bench.py does. URLSession can't use a Unix socket, so this uses curl.
public struct FMServeBackend: Backend {
    public let target: Target
    let model: String
    let socketPath: String

    public init(target: Target = .pcc, model: String = "pcc", socketPath: String) {
        self.target = target
        self.model = model
        self.socketPath = socketPath
    }

    public static func isAvailable(socketPath: String) -> Bool {
        FileManager.default.fileExists(atPath: socketPath)
    }

    public func answer(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        guard Self.isAvailable(socketPath: socketPath) else {
            throw BackendError.unavailable("no fm serve socket at \(socketPath)")
        }
        let body: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": prompt]],
            "max_tokens": maxTokens,
            "temperature": 0,
            "stream": false,
        ]
        let payload = try JSONSerialization.data(withJSONObject: body)
        let (status, data) = try await Curl.post(
            arguments: ["--unix-socket", socketPath, "http://localhost/v1/chat/completions"],
            headers: ["Content-Type": "application/json"], body: payload)
        return try ChatCompletion.content(status: status, data: data)
    }
}

/// Parses an OpenAI-style chat completion reply, or turns its error into a BackendError.
enum ChatCompletion {
    static func content(status: Int, data: Data) throws -> String {
        let text = String(decoding: data, as: UTF8.self)
        guard status == 200 else {
            if text.lowercased().contains("guardrail") { throw BackendError.guardrail(String(text.prefix(200))) }
            throw BackendError.failed("HTTP \(status): \(text.prefix(200))")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw BackendError.failed("unexpected reply: \(text.prefix(200))")
        }
        return content
    }
}

/// Runs /usr/bin/curl with the body on stdin and the HTTP status on the last line of stdout.
/// Output is read while curl runs, so a large reply can't fill the pipe and stall it.
enum Curl {
    static func post(arguments: [String], headers: [String: String], body: Data,
                     timeoutSeconds: Int = 180) async throws -> (Int, Data) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                var args = ["-sS", "-X", "POST", "--max-time", String(timeoutSeconds),
                            "--data-binary", "@-", "-w", "\n%{http_code}"]
                for (key, value) in headers { args += ["-H", "\(key): \(value)"] }
                process.arguments = args + arguments
                let input = Pipe(), output = Pipe(), errors = Pipe()
                process.standardInput = input
                process.standardOutput = output
                process.standardError = errors
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: BackendError.failed("could not run curl: \(error)"))
                    return
                }
                input.fileHandleForWriting.write(body)
                try? input.fileHandleForWriting.close()
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    continuation.resume(throwing: BackendError.failed("curl exit \(process.terminationStatus): \(err)"))
                    return
                }
                guard let newline = out.lastIndex(of: 0x0A),
                      let status = Int(String(decoding: out[(newline + 1)...], as: UTF8.self)) else {
                    continuation.resume(throwing: BackendError.failed("no HTTP status from curl"))
                    return
                }
                continuation.resume(returning: (status, Data(out[..<newline])))
            }
        }
    }
}
