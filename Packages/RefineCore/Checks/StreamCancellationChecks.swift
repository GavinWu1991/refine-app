import Foundation
import RefineCore

/// Records what the hanging stub saw. Shared between the URL protocol and the checks.
private final class StubRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stops = 0
    private var deltas = 0

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        stops = 0
        deltas = 0
    }

    func recordStop() {
        lock.lock()
        defer { lock.unlock() }
        stops += 1
    }

    func recordDelta() {
        lock.lock()
        defer { lock.unlock() }
        deltas += 1
    }

    var stopCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return stops
    }

    var deltaCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return deltas
    }
}

/// Answers `hang.test` with one SSE delta, then never finishes. Its `stopLoading` shows the client
/// really tore the connection down.
private final class HangingURLProtocol: URLProtocol {
    static let recorder = StubRecorder()

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "hang.test"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let isAnthropic = request.url?.path.hasSuffix("/messages") == true
        let line = isAnthropic
            ? #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"A"}}"#
            : #"data: {"choices":[{"index":0,"delta":{"content":"A"},"finish_reason":null}]}"#
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((line + "\n\n").utf8))
    }

    override func stopLoading() {
        HangingURLProtocol.recorder.recordStop()
    }
}

/// Cancelling a polish stream must reach the URL session task within 0.3 s and must not deliver deltas
/// after the cancel. Uses a local stub, so no real network is touched.
func streamCancellationStopsNetwork() async {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [HangingURLProtocol.self]
    let session = URLSession(configuration: configuration)
    let credentials = LLMCredentials(
        provider: .openai,
        apiKey: "test-key",
        baseURL: URL(string: "https://hang.test/v1")!,
        model: "test-model"
    )
    let request = PolishRequest(sourceText: "hi", tone: .casual, targetLocale: nil, credentials: credentials)
    let clients: [(String, any PolishStreaming)] = [
        ("openai", OpenAICompatibleClient(session: session)),
        ("anthropic", AnthropicClient(session: session)),
    ]

    for (name, client) in clients {
        let recorder = HangingURLProtocol.recorder
        recorder.reset()
        let stream = client.stream(request)
        let consumer = Task {
            do {
                for try await chunk in stream {
                    if case .delta = chunk {
                        recorder.recordDelta()
                    }
                }
            } catch {
                // Cancellation is expected here; it is not a failure in this check.
            }
        }

        // Wait until the first delta arrives, so the stream is definitely mid-flight.
        let started = Date()
        while recorder.deltaCount == 0, Date().timeIntervalSince(started) < 3 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        expect(recorder.deltaCount >= 1, "\(name) streamed a delta before cancel")

        let deltasAtCancel = recorder.deltaCount
        let cancelledAt = Date()
        consumer.cancel()

        while recorder.stopCount == 0, Date().timeIntervalSince(cancelledAt) < 0.3 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        expect(recorder.stopCount >= 1, "\(name) stopLoading within 0.3s of cancel")

        try? await Task.sleep(for: .milliseconds(200))
        expect(recorder.deltaCount == deltasAtCancel, "\(name) delivers no delta after cancel")
        await consumer.value
    }

    // Three parallel tones via PolishSessionRunner must all tear down within 0.3 s and emit no failure.
    for (name, client) in clients {
        let recorder = HangingURLProtocol.recorder
        recorder.reset()
        let stream = PolishSessionRunner().run(
            sessionID: UUID(),
            client: client,
            sourceText: "hi",
            credentials: credentials,
            tones: TonePreset.allCases,
            attempts: [:]
        )
        let consumer = Task { () -> [PolishSessionEvent] in
            var events: [PolishSessionEvent] = []
            for await event in stream {
                if case .delta = event.kind {
                    recorder.recordDelta()
                }
                events.append(event)
            }
            return events
        }

        let started = Date()
        while recorder.deltaCount < 3, Date().timeIntervalSince(started) < 3 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        expect(recorder.deltaCount >= 3, "\(name) three parallel streams all started")

        let deltasAtCancel = recorder.deltaCount
        let cancelledAt = Date()
        consumer.cancel()

        while recorder.stopCount < 3, Date().timeIntervalSince(cancelledAt) < 0.3 {
            try? await Task.sleep(for: .milliseconds(5))
        }
        expect(recorder.stopCount >= 3, "\(name) all three parallel streams stopLoading within 0.3s")

        try? await Task.sleep(for: .milliseconds(150))
        expect(recorder.deltaCount == deltasAtCancel, "\(name) parallel session delivers no delta after cancel")
        let events = await consumer.value
        let failures = events.filter {
            if case .failed = $0.kind { true } else { false }
        }
        expect(failures.isEmpty, "\(name) parallel cancel emits no failure")
    }
}
