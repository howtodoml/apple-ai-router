import Foundation
import FoundationModels
import RouterCore

/// The Apple Foundation Model on this Mac, called directly through the Foundation Models framework.
public struct OnDeviceBackend: Backend {
    public let target = Target.onDevice
    public init() {}

    public static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    public static var availabilityDescription: String {
        String(describing: SystemLanguageModel.default.availability)
    }

    public func answer(instructions: String, prompt: String, maxTokens: Int) async throws -> String {
        guard Self.isAvailable else { throw BackendError.unavailable(Self.availabilityDescription) }
        // A fresh session per request, so no earlier turn leaks into the next answer.
        let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
        do {
            let response = try await session.respond(
                to: prompt,
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: maxTokens))
            return response.content
        } catch {
            let text = String(describing: error)
            if text.lowercased().contains("guardrail") { throw BackendError.guardrail(text) }
            if text.lowercased().contains("context") { throw BackendError.unavailable(text) }
            throw BackendError.failed(text)
        }
    }
}
