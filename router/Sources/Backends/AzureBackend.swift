import Foundation
import RouterCore

/// An Azure OpenAI deployment, configured in .env.local like the Python bench.
public struct AzureBackend: Backend {
    public let target = Target.azure
    let endpoint: String
    let key: String
    let deployment: String
    let apiVersion: String

    public init?(env: [String: String]) {
        guard let endpoint = env["AZURE_OPENAI_ENDPOINT"], !endpoint.isEmpty,
              let key = env["AZURE_OPENAI_API_KEY"], !key.isEmpty,
              let deployment = env["AZURE_OPENAI_DEPLOYMENT"], !deployment.isEmpty else { return nil }
        self.endpoint = endpoint.hasSuffix("/") ? String(endpoint.dropLast()) : endpoint
        self.key = key
        self.deployment = deployment
        self.apiVersion = env["AZURE_OPENAI_API_VERSION"] ?? "2024-10-21"
    }

    public func answer(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        guard let url = URL(string: "\(endpoint)/openai/deployments/\(deployment)/chat/completions?api-version=\(apiVersion)") else {
            throw BackendError.failed("bad Azure endpoint")
        }
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "api-key")
        let body: [String: Any] = [
            "messages": [["role": "system", "content": instructions],
                         ["role": "user", "content": prompt]],
            "max_tokens": maxTokens,
            "temperature": 0,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw BackendError.unavailable("network: \(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return try ChatCompletion.content(status: status, data: data)
    }
}

/// Reads KEY=VALUE lines from a local env file. Real environment variables win.
public enum EnvFile {
    public static func load(_ url: URL) -> [String: String] {
        var values: [String: String] = [:]
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            for raw in text.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                values[key] = value
            }
        }
        for (key, value) in ProcessInfo.processInfo.environment { values[key] = value }
        return values
    }
}
