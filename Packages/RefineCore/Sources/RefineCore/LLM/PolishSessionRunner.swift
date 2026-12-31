import Foundation

/// Runs one polish session: one stream per tone, all in parallel under one task group.
///
/// Each tone reports its own `started`, `delta`, and `finished` / `failed` events. A failing tone
/// never affects the others. Cancelling the consumer's task cancels every tone stream, and a
/// cancelled tone reports nothing (cancellation is not a failure).
public struct PolishSessionRunner: Sendable {
    public init() {}

    public func run(
        sessionID: UUID,
        client: any PolishStreaming,
        sourceText: String,
        targetLocale: String? = nil,
        credentials: LLMCredentials,
        tones: [TonePreset],
        attempts: [TonePreset: Int]
    ) -> AsyncStream<PolishSessionEvent> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for tone in tones {
                        let attempt = attempts[tone] ?? 1
                        let request = PolishRequest(
                            sourceText: sourceText,
                            tone: tone,
                            targetLocale: targetLocale,
                            credentials: credentials
                        )
                        group.addTask {
                            await Self.runTone(
                                sessionID: sessionID,
                                client: client,
                                request: request,
                                attempt: attempt,
                                continuation: continuation
                            )
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    public func runStyle(
        sessionID: UUID,
        client: any PolishStreaming,
        sourceText: String,
        targetLocale: String? = nil,
        voiceProfileSummary: String? = nil,
        intensity: RewriteIntensity = .balanced,
        protectedTerms: [String] = [],
        allowsSkip: Bool = false,
        richTextMode: Bool = false,
        accelerationMode: PolishAccelerationMode = .polish,
        resultCache: PolishResultCache? = .shared,
        credentials: LLMCredentials,
        style: PolishStyle,
        attempt: Int = 1
    ) -> AsyncStream<StyleSessionEvent> {
        AsyncStream { continuation in
            let task = Task {
                let request = PolishRequest(
                    sourceText: sourceText,
                    style: style,
                    targetLocale: targetLocale,
                    voiceProfileSummary: voiceProfileSummary,
                    allowsSkip: allowsSkip,
                    richTextMode: richTextMode,
                    intensity: intensity,
                    protectedTerms: protectedTerms,
                    accelerationMode: accelerationMode,
                    credentials: credentials
                )
                await Self.runSingleStyle(
                    sessionID: sessionID,
                    client: client,
                    request: request,
                    attempt: attempt,
                    resultCache: resultCache,
                    continuation: continuation
                )
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    private static func runSingleStyle(
        sessionID: UUID,
        client: any PolishStreaming,
        request: PolishRequest,
        attempt: Int,
        resultCache: PolishResultCache?,
        continuation: AsyncStream<StyleSessionEvent>.Continuation
    ) async {
        let styleID = request.style.id
        func emit(_ kind: StyleSessionEvent.Kind, isCacheHit: Bool = false) {
            guard !Task.isCancelled else { return }
            continuation.yield(
                StyleSessionEvent(
                    sessionID: sessionID,
                    styleID: styleID,
                    attempt: attempt,
                    kind: kind,
                    isCacheHit: isCacheHit
                )
            )
        }

        let cacheKey = PolishCacheKey(request: request)
        if request.accelerationMode != .disabled,
           let cached = resultCache?.get(cacheKey)
        {
            emit(.started, isCacheHit: true)
            emit(.delta(cached.text), isCacheHit: true)
            emit(.finished(truncated: false), isCacheHit: true)
            return
        }

        emit(.started)
        var sawDelta = false
        var accumulated = ""
        do {
            for try await chunk in client.stream(request) {
                try Task.checkCancellation()
                switch chunk {
                case .delta(let piece):
                    guard !piece.isEmpty else { continue }
                    sawDelta = true
                    accumulated.append(piece)
                    emit(.delta(piece))
                case .usage(let usage):
                    emit(.usage(usage))
                case .finished(let truncated):
                    if sawDelta {
                        if !truncated,
                           request.accelerationMode != .disabled,
                           accumulated.trimmingCharacters(in: .whitespacesAndNewlines) != SkipStreamGate.sentinel
                        {
                            resultCache?.set(accumulated, for: cacheKey)
                        }
                        emit(.finished(truncated: truncated))
                    } else {
                        emit(.failed(.emptyOrMalformed))
                    }
                    return
                }
            }
            guard !Task.isCancelled else { return }
            emit(.failed(sawDelta ? .network : .emptyOrMalformed))
        } catch {
            if PolishFailure.isCancellation(error) || Task.isCancelled { return }
            emit(.failed(PolishFailure.classify(error: error)))
        }
    }

    private static func runTone(
        sessionID: UUID,
        client: any PolishStreaming,
        request: PolishRequest,
        attempt: Int,
        continuation: AsyncStream<PolishSessionEvent>.Continuation
    ) async {
        let tone = request.tone
        // Cancelled tones emit nothing: cancellation discards output and is never a failure.
        func emit(_ kind: PolishSessionEvent.Kind) {
            guard !Task.isCancelled else { return }
            continuation.yield(PolishSessionEvent(sessionID: sessionID, tone: tone, attempt: attempt, kind: kind))
        }

        emit(.started)
        var sawDelta = false
        do {
            for try await chunk in client.stream(request) {
                try Task.checkCancellation()
                switch chunk {
                case .delta(let piece):
                    guard !piece.isEmpty else { continue }
                    sawDelta = true
                    emit(.delta(piece))
                case .usage:
                    break
                case .finished(let truncated):
                    if sawDelta {
                        emit(.finished(truncated: truncated))
                    } else {
                        emit(.failed(.emptyOrMalformed))
                    }
                    return
                }
            }
            // The stream ended without a terminal chunk. A cancelled stream may end this way too.
            guard !Task.isCancelled else { return }
            emit(.failed(sawDelta ? .network : .emptyOrMalformed))
        } catch {
            if PolishFailure.isCancellation(error) || Task.isCancelled { return }
            emit(.failed(PolishFailure.classify(error: error)))
        }
    }
}
