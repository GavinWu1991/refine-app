import Foundation

public enum ConsolidationScope: Sendable, Equatable {
    case incremental
    case full
    case single(id: String)
}

public enum ConsolidationMode: String, Sendable, Equatable {
    case semanticLLM = "semantic_llm"
    case localFallback = "local_fallback"
}

public struct ConsolidationProgress: Sendable, Equatable {
    public var completedBatches: Int
    public var totalBatches: Int
    public var processedCount: Int

    public init(completedBatches: Int, totalBatches: Int, processedCount: Int) {
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.processedCount = processedCount
    }
}

public struct ConsolidationSummary: Sendable, Equatable {
    public var mode: ConsolidationMode
    public var processedCount: Int
    public var mergedCount: Int
    public var createdConceptCount: Int
    public var assignedClusterTitle: String?

    public init(
        mode: ConsolidationMode,
        processedCount: Int,
        mergedCount: Int,
        createdConceptCount: Int,
        assignedClusterTitle: String? = nil
    ) {
        self.mode = mode
        self.processedCount = processedCount
        self.mergedCount = mergedCount
        self.createdConceptCount = createdConceptCount
        self.assignedClusterTitle = assignedClusterTitle
    }
}
