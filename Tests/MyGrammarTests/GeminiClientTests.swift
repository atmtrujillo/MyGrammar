import Foundation
import Testing
@testable import MyGrammar

@Suite("GeminiClient Structured Outputs Tests", .serialized)
struct GeminiClientTests {
    private func makeMockedClient(
        handler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    ) -> GeminiClient {
        MockURLProtocol.setHandler(handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return GeminiClient(session: URLSession(configuration: config), timeoutInterval: 5)
    }

    @Test("Builds structured JSON output request for flash-lite and flash models")
    func buildsStructuredOutputRequest() throws {
        let client = GeminiClient()
        let preset = TonePreset.defaults[2] // Professional

        let flashLiteReq = try client.buildRequest(
            for: "hey send me the doc asap",
            preset: preset,
            model: .flashLite,
            apiKey: "test-key"
        )
        #expect(
            flashLiteReq.url?.absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent?key=test-key"
        )

        let flashReq = try client.buildRequest(
            for: "hey send me the doc asap",
            preset: preset,
            model: .flash,
            apiKey: "test-key"
        )
        #expect(
            flashReq.url?.absoluteString
                == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash:generateContent?key=test-key"
        )

        let body = try #require(flashLiteReq.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let genConfig = try #require(json["generationConfig"] as? [String: Any])
        #expect(genConfig["responseMimeType"] as? String == "application/json")

        let schema = try #require(genConfig["responseSchema"] as? [String: Any])
        #expect(schema["type"] as? String == "OBJECT")
        let required = try #require(schema["required"] as? [String])
        #expect(Set(required) == Set(["corrected_text", "changes_summary"]))

        let properties = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(properties["corrected_text"]?["type"] as? String == "STRING")
        #expect(properties["changes_summary"]?["type"] as? String == "ARRAY")
    }

    @Test("Decodes structured JSON response, caps summary to 3 bullets, and preserves newline parity")
    func decodesStructuredResponse() async throws {
        let innerJSON = """
        {
          "corrected_text": "The quick brown fox.\\n",
          "changes_summary": [
            "Fixed typo 'teh' to 'The'",
            "Capitalized first word",
            "Added period",
            "Extra 4th bullet should be trimmed"
          ]
        }
        """
        let envelope: [String: Any] = [
            "candidates": [
                [
                    "content": [
                        "parts": [["text": innerJSON]]
                    ]
                ]
            ]
        ]
        let responseData = try JSONSerialization.data(withJSONObject: envelope)

        let client = makeMockedClient { request in
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, responseData)
        }

        let result = try await client.rewrite(
            text: "teh quick brown fox",
            preset: TonePreset.defaults[0],
            model: .flashLite,
            apiKey: "valid-key"
        )

        #expect(result.correctedText == "The quick brown fox.")
        #expect(result.changesSummary.count == 3)
        #expect(result.changesSummary[0] == "Fixed typo 'teh' to 'The'")
    }

    @Test("Returns empty summary when corrected text is identical to original")
    func unchangedTextClearsSummary() async throws {
        let innerJSON = """
        {
          "corrected_text": "Already perfect.",
          "changes_summary": ["No changes needed"]
        }
        """
        let envelope: [String: Any] = [
            "candidates": [["content": ["parts": [["text": innerJSON]]]]]
        ]
        let responseData = try JSONSerialization.data(withJSONObject: envelope)

        let client = makeMockedClient { request in
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, responseData)
        }

        let result = try await client.rewrite(
            text: "Already perfect.",
            preset: TonePreset.defaults[0],
            model: .flashLite,
            apiKey: "valid-key"
        )

        #expect(result.correctedText == "Already perfect.")
        #expect(result.changesSummary.isEmpty)
    }

    @Test("Maps invalid API key, rate limit, and timeout errors gracefully")
    func mapsErrorsGracefully() async {
        let badKeyClient = makeMockedClient { request in
            let errorJSON = #"{"error":{"code":400,"message":"API key not valid."}}"#
            let http = HTTPURLResponse(url: request.url!, statusCode: 400, httpVersion: nil, headerFields: nil)!
            return (http, Data(errorJSON.utf8))
        }

        await #expect(throws: GeminiError.invalidAPIKey("API key not valid.")) {
            _ = try await badKeyClient.rewrite(
                text: "hi",
                preset: TonePreset.defaults[0],
                model: .flash,
                apiKey: "bad"
            )
        }

        let rateLimitedClient = makeMockedClient { request in
            let http = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
            return (http, Data())
        }

        await #expect(throws: GeminiError.rateLimited) {
            _ = try await rateLimitedClient.rewrite(
                text: "hi",
                preset: TonePreset.defaults[0],
                model: .flash,
                apiKey: "key"
            )
        }

        let timeoutClient = makeMockedClient { _ in
            throw URLError(.timedOut)
        }

        await #expect(throws: GeminiError.networkTimeout) {
            _ = try await timeoutClient.rewrite(
                text: "hi",
                preset: TonePreset.defaults[0],
                model: .flash,
                apiKey: "key"
            )
        }
    }
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ newHandler: @escaping @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)) {
        lock.lock()
        defer { lock.unlock() }
        handler = newHandler
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
