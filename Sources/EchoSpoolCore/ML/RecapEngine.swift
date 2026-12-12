import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum RecapError: Error, LocalizedError {
    case disabled
    case emptyTranscript
    case appleIntelligenceUnavailable(String)
    case invalidEndpointURL
    case serverError(String)

    public var errorDescription: String? {
        switch self {
        case .disabled:
            return "Quick Recap is disabled in Settings."
        case .emptyTranscript:
            return "Nothing to summarize."
        case .appleIntelligenceUnavailable(let reason):
            return reason
        case .invalidEndpointURL:
            return "Invalid local OpenAI-compatible base URL."
        case .serverError(let msg):
            return msg
        }
    }
}

/// Optional 2-sentence quick recap engine tailored for catching up during calls.
/// Supports zero-latency local extractive catch-up, macOS on-device `FoundationModels`,
/// or a user-configured local OpenAI-compatible server (e.g., Ollama).
public struct RecapEngine: Sendable {
    public init() {}

    public func summarize(
        transcript: String,
        provider: RecapProvider,
        localEndpoint: String,
        localModel: String
    ) async throws -> String {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RecapError.emptyTranscript }

        switch provider {
        case .disabled:
            throw RecapError.disabled
        case .fastLocalExtractive:
            return Self.fastLocalCatchUp(from: trimmed)
        case .appleIntelligence:
            do {
                return try await summarizeWithAppleIntelligence(transcript: trimmed)
            } catch {
                return Self.fastLocalCatchUp(from: trimmed)
            }
        case .localOpenAICompatible:
            return try await summarizeWithLocalOpenAI(
                transcript: trimmed,
                baseURLString: localEndpoint,
                model: localModel
            )
        }
    }

    /// Zero-latency offline extractive catch-up: highlights the core recent context
    /// plus the latest direct question (`?`) or action prompt so you can reply immediately.
    public static func fastLocalCatchUp(from transcript: String) -> String {
        let lines = transcript
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Split into clean sentences preserving optional "Speaker: " prefix on lines
        var sentences: [String] = []
        for line in lines {
            let parts = line.components(separatedBy: CharacterSet(charactersIn: ".!?"))
            var offset = line.startIndex
            for raw in parts {
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.isEmpty { continue }
                if let range = line.range(of: cleaned, range: offset..<line.endIndex) {
                    var endIdx = range.upperBound
                    if endIdx < line.endIndex && [".", "!", "?"].contains(String(line[endIdx])) {
                        endIdx = line.index(after: endIdx)
                    }
                    let sentence = String(line[range.lowerBound..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if sentence.split(separator: " ").count >= 3 {
                        sentences.append(sentence)
                    }
                    offset = endIdx
                }
            }
        }

        if sentences.isEmpty {
            return lines.suffix(2).joined(separator: " ")
        }

        let lastQuestion = sentences.last(where: { $0.contains("?") })
        let recentNonQuestion = sentences.last(where: { $0 != lastQuestion && !$0.contains("?") })

        if let q = lastQuestion, let ctx = recentNonQuestion {
            return "Recent topic: \(ctx) • Question asked: \(q)"
        } else if let q = lastQuestion {
            return "Question asked: \(q)"
        } else if sentences.count >= 2 {
            let tail = sentences.suffix(2)
            return tail.joined(separator: " ")
        } else {
            return sentences[0]
        }
    }

    private func summarizeWithAppleIntelligence(transcript: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let systemAvailability = SystemLanguageModel.default.availability
            switch systemAvailability {
            case .available:
                let session = LanguageModelSession(
                    instructions: "The user briefly lost focus during a meeting or video. In at most 2 crisp sentences, summarize: (1) what was just discussed, and (2) any direct question or action item directed at them right now."
                )
                let response = try await session.respond(to: transcript)
                return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
            default:
                throw RecapError.appleIntelligenceUnavailable("Apple Intelligence on-device model is not available or enabled on this Mac.")
            }
        }
        #endif
        throw RecapError.appleIntelligenceUnavailable("On-device FoundationModels requires macOS 26 or newer with Apple Intelligence enabled.")
    }

    private func summarizeWithLocalOpenAI(
        transcript: String,
        baseURLString: String,
        model: String
    ) async throws -> String {
        let normalized = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(normalized)/chat/completions"),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw RecapError.invalidEndpointURL
        }

        let payload: [String: Any] = [
            "model": model.isEmpty ? "llama3.2" : model,
            "temperature": 0.2,
            "messages": [
                [
                    "role": "system",
                    "content": "The user briefly lost focus during a call. Summarize in at most 2 concise sentences: (1) what was just discussed, and (2) any direct question or action item for them.",
                ],
                [
                    "role": "user",
                    "content": transcript,
                ],
            ],
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RecapError.serverError("Unexpected response from local LLM server.")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw RecapError.serverError("Local LLM HTTP \(http.statusCode): \(body.prefix(160))")
        }

        let decoded = try JSONDecoder().decode(ChatCompletionsResponse.self, from: data)
        guard let content = decoded.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty
        else {
            throw RecapError.serverError("Local LLM returned an empty summary.")
        }
        return content
    }
}

private struct ChatCompletionsResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String
        }
        let message: Message
    }
    let choices: [Choice]
}
