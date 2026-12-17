import Foundation
import GRDB
import RefineCore

struct LLMUsageEventRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "llm_usage_events"

    var id: String
    var requestID: String
    var serverRequestID: String?
    var polishRecordID: String?
    var loopType: String
    var provider: String
    var model: String
    var styleID: String?
    var outcome: String
    var ttftMs: Int?
    var durationMs: Int
    var promptTokens: Int
    var completionTokens: Int
    var totalTokens: Int
    var cachedTokens: Int?
    var reasoningTokens: Int?
    var usageSource: String
    var billingMode: String
    var idempotencyKey: String
    var creditsCharged: Int?
    var pricingSnapshotJSON: String?
    var accountID: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?
    var ckSystemFields: String?

    enum CodingKeys: String, CodingKey {
        case id
        case requestID = "request_id"
        case serverRequestID = "server_request_id"
        case polishRecordID = "polish_record_id"
        case loopType = "loop_type"
        case provider
        case model
        case styleID = "style_id"
        case outcome
        case ttftMs = "ttft_ms"
        case durationMs = "duration_ms"
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case cachedTokens = "cached_tokens"
        case reasoningTokens = "reasoning_tokens"
        case usageSource = "usage_source"
        case billingMode = "billing_mode"
        case idempotencyKey = "idempotency_key"
        case creditsCharged = "credits_charged"
        case pricingSnapshotJSON = "pricing_snapshot_json"
        case accountID = "account_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case ckSystemFields = "ck_system_fields"
    }

    static let domainSelectColumns = """
        id, request_id, server_request_id, polish_record_id, loop_type, \
        provider, model, style_id, outcome, ttft_ms, duration_ms, \
        prompt_tokens, completion_tokens, total_tokens, cached_tokens, \
        reasoning_tokens, usage_source, billing_mode, idempotency_key, \
        credits_charged, pricing_snapshot_json, account_id, created_at, \
        updated_at, deleted_at
        """

    /// Decodes `LLMUsageEvent` rows directly from a positional cursor to avoid `Codable` string-keyed lookup overhead.
    static func fetchDomainEvents(
        _ db: Database,
        sql: String,
        arguments: StatementArguments = StatementArguments()
    ) throws -> [LLMUsageEvent] {
        var events: [LLMUsageEvent] = []
        let cursor = try Row.fetchCursor(db, sql: sql, arguments: arguments)
        while let row = try cursor.next() {
            let loopTypeRaw: String = row[4]
            let outcomeRaw: String = row[8]
            let usageSourceRaw: String = row[16]
            let billingModeRaw: String = row[17]
            events.append(
                LLMUsageEvent(
                    id: row[0],
                    requestID: row[1],
                    serverRequestID: row[2],
                    polishRecordID: row[3],
                    loopType: UsageLoopType(rawValue: loopTypeRaw) ?? .fast,
                    provider: row[5],
                    model: row[6],
                    styleID: row[7],
                    outcome: UsageOutcome(rawValue: outcomeRaw) ?? .succeeded,
                    ttftMs: row[9],
                    durationMs: row[10],
                    promptTokens: row[11],
                    completionTokens: row[12],
                    totalTokens: row[13],
                    cachedTokens: row[14],
                    reasoningTokens: row[15],
                    usageSource: UsageSource(rawValue: usageSourceRaw) ?? .estimated,
                    billingMode: BillingMode(rawValue: billingModeRaw) ?? .byok,
                    idempotencyKey: row[18],
                    creditsCharged: row[19],
                    pricingSnapshotJSON: row[20],
                    accountID: row[21],
                    createdAt: row[22],
                    updatedAt: row[23],
                    deletedAt: row[24]
                )
            )
        }
        return events
    }

    func toDomain() -> LLMUsageEvent {
        LLMUsageEvent(
            id: id,
            requestID: requestID,
            serverRequestID: serverRequestID,
            polishRecordID: polishRecordID,
            loopType: UsageLoopType(rawValue: loopType) ?? .fast,
            provider: provider,
            model: model,
            styleID: styleID,
            outcome: UsageOutcome(rawValue: outcome) ?? .succeeded,
            ttftMs: ttftMs,
            durationMs: durationMs,
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: totalTokens,
            cachedTokens: cachedTokens,
            reasoningTokens: reasoningTokens,
            usageSource: UsageSource(rawValue: usageSource) ?? .estimated,
            billingMode: BillingMode(rawValue: billingMode) ?? .byok,
            idempotencyKey: idempotencyKey,
            creditsCharged: creditsCharged,
            pricingSnapshotJSON: pricingSnapshotJSON,
            accountID: accountID,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    static func fromDomain(_ event: LLMUsageEvent) -> LLMUsageEventRow {
        LLMUsageEventRow(
            id: event.id,
            requestID: event.requestID,
            serverRequestID: event.serverRequestID,
            polishRecordID: event.polishRecordID,
            loopType: event.loopType.rawValue,
            provider: event.provider,
            model: event.model,
            styleID: event.styleID,
            outcome: event.outcome.rawValue,
            ttftMs: event.ttftMs,
            durationMs: event.durationMs,
            promptTokens: event.promptTokens,
            completionTokens: event.completionTokens,
            totalTokens: event.totalTokens,
            cachedTokens: event.cachedTokens,
            reasoningTokens: event.reasoningTokens,
            usageSource: event.usageSource.rawValue,
            billingMode: event.billingMode.rawValue,
            idempotencyKey: event.idempotencyKey,
            creditsCharged: event.creditsCharged,
            pricingSnapshotJSON: event.pricingSnapshotJSON,
            accountID: event.accountID,
            createdAt: event.createdAt,
            updatedAt: event.updatedAt,
            deletedAt: event.deletedAt,
            ckSystemFields: nil
        )
    }
}
