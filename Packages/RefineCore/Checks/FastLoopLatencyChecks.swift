import Foundation
import RefineCore

func runFastLoopLatencyChecks() async {
    let configuration = PolishTransport.session.configuration
    expect(!configuration.waitsForConnectivity, "polish session does not wait for connectivity")
    expect(configuration.httpMaximumConnectionsPerHost > 1, "polish session allows more than one connection per host")
    expect(configuration.urlCache == nil, "polish session does not cache responses")
    expect(
        configuration.requestCachePolicy == .reloadIgnoringLocalCacheData,
        "polish session ignores the local cache"
    )

    let base = URL(string: "https://api.openai.com/v1/chat/completions")!
    let request = PolishTransport.warmupRequest(for: base)
    expect(request?.httpMethod == "GET", "warmup is a GET")
    expect(request?.httpBody == nil, "warmup has no body")
    expect(request?.timeoutInterval == 2, "warmup times out in about two seconds")
    expect(request?.url?.host == "api.openai.com", "warmup keeps the provider host")
    expect(request?.url?.path.isEmpty == true, "warmup drops the chat path")
    expect(request?.url?.absoluteString.contains("chat") == false, "warmup does not call the chat endpoint")
    expect(request?.url?.absoluteString.contains("messages") == false, "warmup does not call the messages endpoint")
    expect(request?.value(forHTTPHeaderField: "Authorization") == nil, "warmup does not send an API key")

    let local = URL(string: "http://127.0.0.1:11434/api/chat")!
    let localRequest = PolishTransport.warmupRequest(for: local)
    expect(localRequest?.url?.port == 11434, "warmup keeps the origin port")
    expect(localRequest?.url?.path.isEmpty == true, "warmup drops a local chat path")

    expect(PolishTransport.warmupRequest(for: URL(string: "relative")!) == nil, "warmup ignores a URL without a host")

    final class HangingWarmupProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var stopCount = 0

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.scheme == "warmup"
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {}

        override func stopLoading() {
            Self.stopCount += 1
        }
    }

    HangingWarmupProtocol.stopCount = 0
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [HangingWarmupProtocol.self]
    config.waitsForConnectivity = false
    let session = URLSession(configuration: config)
    let warmup = PolishTransport.warm(
        baseURL: URL(string: "warmup://example.com/v1/chat/completions")!,
        session: session
    )
    warmup.cancel()
    try? await Task.sleep(for: .milliseconds(50))
    expect(HangingWarmupProtocol.stopCount >= 1, "cancelling warmup stops only that task")
    session.invalidateAndCancel()

    expect(FastLoopPrompts.version == "fast-loop-v8", "prompt version is fast-loop-v8")
    let marker = "Slack, Teams, Jira, GitLab merge requests, and browsers"
    expect(
        FastLoopPrompts.coreGuardrails.components(separatedBy: marker).count == 2,
        "the workplace list appears once"
    )
    expect(FastLoopPrompts.coreGuardrails.contains("Rewrite the draft"), "guardrails still rewrite")
    expect(FastLoopPrompts.coreGuardrails.contains("{{SECRET_API_KEY_1}}"), "guardrails still protect placeholders")
    expect(FastLoopPrompts.coreGuardrails.contains("PROJ-123"), "guardrails still protect tickets")

    let first = StylePromptComposer.compose(
        style: .builtInTechnical,
        source: "ship the notes",
        voiceProfileSummary: "Keep sentences short."
    )
    let second = StylePromptComposer.compose(
        style: .builtInTechnical,
        source: "ship the other notes",
        voiceProfileSummary: "Keep sentences short."
    )
    expect(first.systemPrompt == second.systemPrompt, "changing only the draft leaves the system prompt unchanged")
    expect(first.userMessage != second.userMessage, "the draft stays in the user message")
    expect(first.userMessage.contains("ship the notes"), "user message carries the draft")
    let guardrails = first.systemPrompt.range(of: "Rewrite the draft")
    let style = first.systemPrompt.range(of: "Active style directive")
    let voice = first.systemPrompt.range(of: "User Voice Profile")
    if let guardrails, let style, let voice {
        expect(
            guardrails.lowerBound < style.lowerBound && style.lowerBound < voice.lowerBound,
            "voice stays after the guardrails and the style"
        )
    } else {
        expect(false, "prompt layers are present")
    }

    expect(SyntaxFixPrompts.version == "fast-loop-syntax-fix-v1", "syntax-fix prompt version is unchanged")
    expect(!SyntaxFixPrompts.system.contains("Rewrite the draft"), "syntax-fix prompt still does not rewrite")
}
