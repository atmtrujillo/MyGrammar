import Foundation
import os

enum GeminiModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case flashLite = "gemini-3.5-flash-lite"
    case flash = "gemini-3.5-flash"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flashLite:
            return "Gemini 3.5 Flash-Lite (Default)"
        case .flash:
            return "Gemini 3.5 Flash"
        }
    }

    var shortName: String {
        switch self {
        case .flashLite:
            return "3.5 Flash-Lite"
        case .flash:
            return "3.5 Flash"
        }
    }
}

struct GrammarCorrectionResult: Codable, Equatable, Sendable {
    let correctedText: String
    let changesSummary: [String]

    enum CodingKeys: String, CodingKey {
        case correctedText = "corrected_text"
        case changesSummary = "changes_summary"
    }
}

enum GeminiError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidURL
    case invalidAPIKey(String)
    case rateLimited
    case networkTimeout
    case networkError(String)
    case apiError(statusCode: Int, message: String)
    case emptyResponse
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Missing Gemini API key — open Settings."
        case .invalidURL:
            return "Failed to construct Gemini API URL."
        case .invalidAPIKey(let detail):
            return detail.isEmpty ? "Invalid Gemini API key." : "Invalid API key: \(detail)"
        case .rateLimited:
            return "Gemini rate limit reached. Try again shortly."
        case .networkTimeout:
            return "Gemini request timed out."
        case .networkError(let detail):
            return "Network error: \(detail)"
        case .apiError(let statusCode, let message):
            return "Gemini API error (\(statusCode)): \(message)"
        case .emptyResponse:
            return "Gemini returned an empty response."
        case .decodingFailed:
            return "Unable to parse Gemini structured response."
        }
    }
}

/// Zero-dependency URLSession client for Google's Gemini REST API with Structured Outputs (JSON).
final class GeminiClient: Sendable {
    private static let endpointTemplate = "https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent"
    private static let structuredOutputGuidance =
        "Preserve original line breaks and markdown formatting. Return valid JSON matching the schema: `corrected_text` containing only the rewritten text (with no explanations, quotes, or preamble), and `changes_summary` containing up to 3 brief bullet points explaining key changes (or an empty array if no changes were needed)."

    private static let logger = Logger(subsystem: "com.mygrammar.app", category: "GeminiClient")

    private let session: URLSession
    private let timeoutInterval: TimeInterval

    init(session: URLSession = .shared, timeoutInterval: TimeInterval = 25) {
        self.session = session
        self.timeoutInterval = timeoutInterval
    }

    func buildRequest(
        for text: String,
        preset: TonePreset,
        model: GeminiModel,
        apiKey: String
    ) throws -> URLRequest {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiError.missingAPIKey
        }

        let endpointString = String(format: Self.endpointTemplate, model.rawValue)
        guard var components = URLComponents(string: endpointString) else {
            throw GeminiError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "key", value: trimmedKey)]

        guard let url = components.url else {
            throw GeminiError.invalidURL
        }

        let combinedSystemPrompt = "\(preset.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines))\n\n\(Self.structuredOutputGuidance)"

        let payload = GenerateContentRequest(
            systemInstruction: SystemInstruction(
                parts: [TextPart(text: combinedSystemPrompt)]
            ),
            contents: [
                ContentItem(
                    role: "user",
                    parts: [TextPart(text: text)]
                )
            ],
            generationConfig: GenerationConfig(
                temperature: 0.2,
                responseMimeType: "application/json",
                responseSchema: .grammarCorrection
            )
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    func rewrite(
        text: String,
        preset: TonePreset,
        model: GeminiModel,
        apiKey: String
    ) async throws -> GrammarCorrectionResult {
        let request = try buildRequest(for: text, preset: preset, model: model, apiKey: apiKey)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw CancellationError()
            }
            Self.logger.error("Network failure calling Gemini API: \(urlError.localizedDescription, privacy: .public)")
            if urlError.code == .timedOut {
                throw GeminiError.networkTimeout
            }
            throw GeminiError.networkError(urlError.localizedDescription)
        } catch {
            Self.logger.error("Unexpected transport error: \(error.localizedDescription, privacy: .public)")
            throw GeminiError.networkError(error.localizedDescription)
        }

        try Task.checkCancellation()

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GeminiError.networkError("Invalid HTTP response.")
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let apiErrorMessage = parseAPIErrorMessage(from: data)
            Self.logger.error(
                "Gemini API returned HTTP \(httpResponse.statusCode): \(apiErrorMessage, privacy: .public)"
            )

            if httpResponse.statusCode == 429 {
                throw GeminiError.rateLimited
            }
            if httpResponse.statusCode == 401 || httpResponse.statusCode == 403
                || apiErrorMessage.localizedCaseInsensitiveContains("api key")
            {
                throw GeminiError.invalidAPIKey(apiErrorMessage)
            }
            throw GeminiError.apiError(statusCode: httpResponse.statusCode, message: apiErrorMessage)
        }

        let envelope: GenerateContentResponse
        do {
            envelope = try JSONDecoder().decode(GenerateContentResponse.self, from: data)
        } catch {
            Self.logger.error("Failed to decode Gemini envelope: \(error.localizedDescription, privacy: .public)")
            throw GeminiError.decodingFailed
        }

        guard let parts = envelope.candidates?.first?.content?.parts else {
            Self.logger.error("Gemini response contained no candidate parts.")
            throw GeminiError.emptyResponse
        }

        let rawJSONString = parts.compactMap(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawJSONString.isEmpty, let jsonData = rawJSONString.data(using: .utf8) else {
            Self.logger.error("Gemini candidate text was empty.")
            throw GeminiError.emptyResponse
        }

        let structured: GrammarCorrectionResult
        do {
            structured = try JSONDecoder().decode(GrammarCorrectionResult.self, from: jsonData)
        } catch {
            Self.logger.error("Failed to decode structured JSON output: \(error.localizedDescription, privacy: .public)")
            throw GeminiError.decodingFailed
        }

        let normalizedText = Self.normalizeTrailingNewline(
            original: text,
            corrected: structured.correctedText
        )

        if normalizedText == text {
            return GrammarCorrectionResult(correctedText: normalizedText, changesSummary: [])
        }

        let cleanSummary = structured.changesSummary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(3)

        return GrammarCorrectionResult(
            correctedText: normalizedText,
            changesSummary: Array(cleanSummary)
        )
    }

    /// Verifies the API key and selected model by performing a tiny structured request and returning latency.
    func testConnection(apiKey: String, model: GeminiModel) async throws -> TimeInterval {
        let start = Date()
        _ = try await rewrite(
            text: "Hello world.",
            preset: TonePreset.defaults[0],
            model: model,
            apiKey: apiKey
        )
        return Date().timeIntervalSince(start)
    }

    static func normalizeTrailingNewline(original: String, corrected: String) -> String {
        if !original.hasSuffix("\n") && corrected.hasSuffix("\n") {
            return String(corrected.dropLast())
        }
        return corrected
    }

    private func parseAPIErrorMessage(from data: Data) -> String {
        if let envelope = try? JSONDecoder().decode(GeminiErrorEnvelope.self, from: data),
           let message = envelope.error?.message,
           !message.isEmpty
        {
            return message
        }
        if let raw = String(data: data, encoding: .utf8), !raw.isEmpty {
            return String(raw.prefix(160))
        }
        return "Unexpected error"
    }
}

// MARK: - Wire Models

private struct GenerateContentRequest: Encodable {
    let systemInstruction: SystemInstruction
    let contents: [ContentItem]
    let generationConfig: GenerationConfig

    enum CodingKeys: String, CodingKey {
        case systemInstruction = "system_instruction"
        case contents
        case generationConfig
    }
}

private struct SystemInstruction: Encodable {
    let parts: [TextPart]
}

private struct ContentItem: Encodable {
    let role: String
    let parts: [TextPart]
}

private struct TextPart: Codable {
    let text: String?
}

private struct GenerationConfig: Encodable {
    let temperature: Double
    let responseMimeType: String
    let responseSchema: ResponseSchema
}

private final class ResponseSchema: Encodable, Sendable {
    let type: String
    let description: String?
    let properties: [String: ResponseSchema]?
    let items: ResponseSchema?
    let required: [String]?

    init(
        type: String,
        description: String? = nil,
        properties: [String: ResponseSchema]? = nil,
        items: ResponseSchema? = nil,
        required: [String]? = nil
    ) {
        self.type = type
        self.description = description
        self.properties = properties
        self.items = items
        self.required = required
    }

    static let grammarCorrection = ResponseSchema(
        type: "OBJECT",
        properties: [
            "corrected_text": ResponseSchema(
                type: "STRING",
                description: "The rewritten text with original line breaks and markdown preserved."
            ),
            "changes_summary": ResponseSchema(
                type: "ARRAY",
                description: "Up to 3 brief bullet points explaining what changed (empty array if no changes were needed).",
                items: ResponseSchema(type: "STRING")
            )
        ],
        required: ["corrected_text", "changes_summary"]
    )
}

private struct GenerateContentResponse: Decodable {
    let candidates: [Candidate]?

    struct Candidate: Decodable {
        let content: CandidateContent?
    }

    struct CandidateContent: Decodable {
        let parts: [TextPart]?
    }
}

private struct GeminiErrorEnvelope: Decodable {
    let error: APIErrorDetail?

    struct APIErrorDetail: Decodable {
        let code: Int?
        let message: String?
        let status: String?
    }
}
