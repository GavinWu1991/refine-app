import Foundation

/// Decorator over `PolishStreaming` that parallelizes safe multi-paragraph long drafts
/// while emitting deltas strictly in original paragraph order.
public struct ParallelChunkedPolishClient: PolishStreaming, Sendable {
    private let base: any PolishStreaming
    private let minLength: Int
    private let maxChunks: Int
    private let maxConcurrency: Int

    public init(
        base: any PolishStreaming,
        minLength: Int = 1_000,
        maxChunks: Int = 4,
        maxConcurrency: Int = 3
    ) {
        self.base = base
        self.minLength = minLength
        self.maxChunks = maxChunks
        self.maxConcurrency = max(1, maxConcurrency)
    }

    public func stream(_ request: PolishRequest) -> AsyncThrowingStream<PolishChunk, Error> {
        guard request.accelerationMode.isPolishOrSyntaxFix,
              request.systemPromptOverride == nil,
              request.userMessageOverride == nil,
              let plan = ParagraphChunkSplitter.plan(
                  for: request.sourceText,
                  allowsSkip: request.allowsSkip,
                  minLength: minLength,
                  maxChunks: maxChunks,
                  maxConcurrency: maxConcurrency
              )
        else {
            return base.stream(request)
        }

        let baseClient = base
        return AsyncThrowingStream { continuation in
            let task = Task {
                let coordinator = ChunkStreamCoordinator(totalChunks: plan.chunks.count)
                do {
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        var nextToLaunch = 0
                        let initialBatch = min(plan.maxConcurrency, plan.chunks.count)

                        func enqueue(_ chunk: ParagraphChunk) {
                            var subRequest = request
                            subRequest.sourceText = chunk.text
                            group.addTask {
                                var sawDelta = false
                                for try await event in baseClient.stream(subRequest) {
                                    try Task.checkCancellation()
                                    switch event {
                                    case .delta(let piece):
                                        guard !piece.isEmpty else { continue }
                                        sawDelta = true
                                        await coordinator.receiveDelta(piece, for: chunk.index) { text in
                                            continuation.yield(.delta(text))
                                        }
                                    case .usage(let usage):
                                        await coordinator.addUsage(usage)
                                    case .finished(let truncated):
                                        guard sawDelta else {
                                            throw PolishFailure.emptyOrMalformed
                                        }
                                        await coordinator.markFinished(
                                            chunkIndex: chunk.index,
                                            truncated: truncated
                                        ) { text in
                                            continuation.yield(.delta(text))
                                        }
                                        return
                                    }
                                }
                                try Task.checkCancellation()
                                throw sawDelta ? PolishFailure.network : PolishFailure.emptyOrMalformed
                            }
                        }

                        while nextToLaunch < initialBatch {
                            enqueue(plan.chunks[nextToLaunch])
                            nextToLaunch += 1
                        }

                        while try await group.next() != nil {
                            try Task.checkCancellation()
                            if nextToLaunch < plan.chunks.count {
                                enqueue(plan.chunks[nextToLaunch])
                                nextToLaunch += 1
                            }
                        }
                    }

                    try Task.checkCancellation()
                    if let aggregatedUsage = await coordinator.aggregatedUsage() {
                        continuation.yield(.usage(aggregatedUsage))
                    }
                    let anyTruncated = await coordinator.anyTruncated
                    continuation.yield(.finished(truncated: anyTruncated))
                    continuation.finish()
                } catch {
                    if PolishFailure.isCancellation(error) || Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                    } else {
                        continuation.finish(throwing: PolishFailure.classify(error: error))
                    }
                }
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }
}

private actor ChunkStreamCoordinator {
    private let totalChunks: Int
    private var nextEmitIndex = 0
    private var needsSeparatorBeforeNextChunk = false
    private var buffers: [Int: String] = [:]
    private var completed: Set<Int> = []
    private(set) var anyTruncated = false

    private var promptTokens = 0
    private var completionTokens = 0
    private var cachedTokens = 0
    private var hasCachedTokens = false
    private var reasoningTokens = 0
    private var hasReasoningTokens = false
    private var hasUsage = false
    private var usageSource: UsageSource = .providerReported

    init(totalChunks: Int) {
        self.totalChunks = totalChunks
    }

    func receiveDelta(_ piece: String, for index: Int, emit: (String) -> Void) {
        if index == nextEmitIndex {
            if needsSeparatorBeforeNextChunk {
                emit("\n\n")
                needsSeparatorBeforeNextChunk = false
            }
            emit(piece)
        } else {
            buffers[index, default: ""].append(piece)
        }
    }

    func markFinished(chunkIndex: Int, truncated: Bool, emit: (String) -> Void) {
        if truncated { anyTruncated = true }
        completed.insert(chunkIndex)
        while completed.contains(nextEmitIndex) {
            nextEmitIndex += 1
            guard nextEmitIndex < totalChunks else { break }
            needsSeparatorBeforeNextChunk = true
            if let buffered = buffers.removeValue(forKey: nextEmitIndex), !buffered.isEmpty {
                emit("\n\n")
                needsSeparatorBeforeNextChunk = false
                emit(buffered)
            }
        }
    }

    func addUsage(_ usage: LLMTokenUsage) {
        hasUsage = true
        promptTokens += usage.promptTokens
        completionTokens += usage.completionTokens
        if let cached = usage.cachedTokens {
            hasCachedTokens = true
            cachedTokens += cached
        }
        if let reasoning = usage.reasoningTokens {
            hasReasoningTokens = true
            reasoningTokens += reasoning
        }
        if usage.source == .estimated {
            usageSource = .estimated
        }
    }

    func aggregatedUsage() -> LLMTokenUsage? {
        guard hasUsage else { return nil }
        return LLMTokenUsage(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: promptTokens + completionTokens,
            cachedTokens: hasCachedTokens ? cachedTokens : nil,
            reasoningTokens: hasReasoningTokens ? reasoningTokens : nil,
            source: usageSource
        )
    }
}
