import Foundation
import GRDB
import RefineCore

public final class GRDBPolishRecordRepository: PolishRecordRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ record: PolishRecord) async throws {
        let row = PolishRecordRow.fromDomain(record)
        try await pool.write { db in
            try row.insert(db)
        }
    }

    public func insertAdopted(_ record: PolishRecord, at timestamp: String) async throws -> PolishRecord {
        try await insertAdopted(record, at: timestamp, startExtraction: true)
    }

    public func insertAdopted(
        _ record: PolishRecord,
        at timestamp: String,
        startExtraction: Bool
    ) async throws -> PolishRecord {
        var stored = record
        stored.adoptionState = AdoptionState.adopted
        stored.adoptedAt = timestamp
        stored.extractionState = startExtraction ? ExtractionState.running : ExtractionState.notStarted
        stored.createdAt = timestamp
        stored.updatedAt = timestamp
        stored.deletedAt = nil
        let row = PolishRecordRow.fromDomain(stored)
        try await pool.write { db in
            try row.insert(db)
        }
        return stored
    }

    public func record(id: String) async throws -> PolishRecord? {
        try await pool.read { db in
            guard let row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else {
                return nil
            }
            return row.toDomain()
        }
    }

    public func recent(limit: Int) async throws -> [PolishRecord] {
        try await pool.read { db in
            try PolishRecordRow
                .filter(Column("deleted_at") == nil)
                .order(Column("created_at").desc)
                .limit(limit)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func search(_ query: String, limit: Int) async throws -> [PolishRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try await pool.read { db in
                try PolishRecordRow.fetchAll(db, sql: """
                    SELECT *
                    FROM polish_records
                    WHERE deleted_at IS NULL AND adoption_state = ?
                    ORDER BY adopted_at DESC
                    LIMIT ?
                    """, arguments: [AdoptionState.adopted, limit])
                    .map { $0.toDomain() }
            }
        }
        let tokens = trimmed
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return [] }
        let match = tokens
            .map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            .joined(separator: " AND ")
        do {
            return try await pool.read { db in
                try PolishRecordRow.fetchAll(db, sql: """
                    SELECT p.*
                    FROM polish_records_fts
                    JOIN polish_records AS p ON p.rowid = polish_records_fts.rowid
                    WHERE polish_records_fts MATCH ?
                      AND p.deleted_at IS NULL
                      AND p.adoption_state = ?
                    ORDER BY rank
                    LIMIT ?
                    """, arguments: [match, AdoptionState.adopted, limit])
                    .map { $0.toDomain() }
            }
        } catch let error as DatabaseError where error.resultCode == .SQLITE_ERROR {
            return []
        }
    }

    public func search(
        filter: HistorySearchFilter,
        now: Date = Date(),
        calendar: Calendar = .current,
        limit: Int
    ) async throws -> [PolishRecord] {
        try await searchPage(filter: filter, now: now, calendar: calendar, after: nil, limit: limit).items
    }

    public func searchPage(
        filter: HistorySearchFilter,
        now: Date = Date(),
        calendar: Calendar = .current,
        after cursor: PolishRecordPageCursor? = nil,
        limit: Int
    ) async throws -> PolishRecordPage {
        let safeLimit = max(1, limit)
        var clauses: [String] = [
            "p.deleted_at IS NULL",
            "p.adoption_state = ?",
        ]
        var args: [DatabaseValueConvertible] = [AdoptionState.adopted]
        var joinFTS = false

        if let bounds = filter.dateRange.utcBounds(now: now, calendar: calendar) {
            clauses.append("COALESCE(p.adopted_at, p.created_at) >= ?")
            args.append(bounds.start)
            clauses.append("COALESCE(p.adopted_at, p.created_at) < ?")
            args.append(bounds.end)
        }

        if let bundleID = filter.sourceAppBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleID.isEmpty {
            clauses.append("p.source_app_bundle_id = ?")
            args.append(bundleID)
        }

        if let styleFilter = filter.styleFilter?.trimmingCharacters(in: .whitespacesAndNewlines),
           !styleFilter.isEmpty {
            clauses.append("(p.style_id = ? OR p.tone = ? OR p.style_name_snapshot = ?)")
            args.append(styleFilter)
            args.append(styleFilter)
            args.append(styleFilter)
        }

        if let extractionState = filter.extractionState?.trimmingCharacters(in: .whitespacesAndNewlines),
           !extractionState.isEmpty {
            if extractionState == "pending_or_running" {
                clauses.append("p.extraction_state IN (?, ?)")
                args.append(ExtractionState.notStarted)
                args.append(ExtractionState.running)
            } else {
                clauses.append("p.extraction_state = ?")
                args.append(extractionState)
            }
        }

        if let knowledgeKind = filter.knowledgeKind?.trimmingCharacters(in: .whitespacesAndNewlines),
           !knowledgeKind.isEmpty {
            clauses.append("""
                EXISTS (
                    SELECT 1 FROM knowledge_points AS kp
                    WHERE kp.polish_record_id = p.id
                      AND kp.deleted_at IS NULL
                      AND kp.kind = ?
                )
                """)
            args.append(knowledgeKind)
        }

        if let cursor {
            clauses.append("(COALESCE(p.adopted_at, p.created_at) < ? OR (COALESCE(p.adopted_at, p.created_at) = ? AND p.id < ?))")
            args.append(cursor.sortTimestamp)
            args.append(cursor.sortTimestamp)
            args.append(cursor.id)
        }

        let trimmedQuery = filter.trimmedQuery
        if !trimmedQuery.isEmpty {
            if let ftsQuery = Self.ftsMatchExpressionIfSafe(trimmedQuery),
               (filter.scope == .sourceText || filter.scope == .polishedText) {
                joinFTS = true
                let colPrefix = filter.scope == .sourceText ? "source_text:" : "polished_text:"
                clauses.append("polish_records_fts MATCH ?")
                args.append(colPrefix + ftsQuery)
            } else {
                let escaped = Self.escapeLikePattern(trimmedQuery)
                let pattern = "%\(escaped)%"
                switch filter.scope {
                case .sourceText:
                    clauses.append("p.source_text LIKE ? ESCAPE '\\'")
                    args.append(pattern)
                case .polishedText:
                    clauses.append("COALESCE(p.polished_text, '') LIKE ? ESCAPE '\\'")
                    args.append(pattern)
                case .knowledgePoints:
                    clauses.append("""
                        EXISTS (
                            SELECT 1 FROM knowledge_points AS kp
                            WHERE kp.polish_record_id = p.id
                              AND kp.deleted_at IS NULL
                              AND (
                                  kp.title LIKE ? ESCAPE '\\'
                                  OR COALESCE(kp.title_zh, '') LIKE ? ESCAPE '\\'
                                  OR kp.preferred_text LIKE ? ESCAPE '\\'
                                  OR COALESCE(kp.preferred_zh, '') LIKE ? ESCAPE '\\'
                                  OR COALESCE(kp.rationale, '') LIKE ? ESCAPE '\\'
                                  OR COALESCE(kp.rationale_zh, '') LIKE ? ESCAPE '\\'
                                  OR COALESCE(kp.source_span, '') LIKE ? ESCAPE '\\'
                              )
                        )
                        """)
                    for _ in 0..<7 {
                        args.append(pattern)
                    }
                case .all:
                    clauses.append("""
                        (
                            p.source_text LIKE ? ESCAPE '\\'
                            OR COALESCE(p.polished_text, '') LIKE ? ESCAPE '\\'
                            OR EXISTS (
                                SELECT 1 FROM knowledge_points AS kp
                                WHERE kp.polish_record_id = p.id
                                  AND kp.deleted_at IS NULL
                                  AND (
                                      kp.title LIKE ? ESCAPE '\\'
                                      OR COALESCE(kp.title_zh, '') LIKE ? ESCAPE '\\'
                                      OR kp.preferred_text LIKE ? ESCAPE '\\'
                                      OR COALESCE(kp.preferred_zh, '') LIKE ? ESCAPE '\\'
                                      OR COALESCE(kp.rationale, '') LIKE ? ESCAPE '\\'
                                      OR COALESCE(kp.rationale_zh, '') LIKE ? ESCAPE '\\'
                                      OR COALESCE(kp.source_span, '') LIKE ? ESCAPE '\\'
                                  )
                            )
                        )
                        """)
                    for _ in 0..<9 {
                        args.append(pattern)
                    }
                }
            }
        }

        let fromClause = joinFTS
            ? "FROM polish_records_fts JOIN polish_records AS p ON p.rowid = polish_records_fts.rowid"
            : "FROM polish_records AS p"
        let sql = """
            SELECT p.*
            \(fromClause)
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY COALESCE(p.adopted_at, p.created_at) DESC, p.id DESC
            LIMIT ?
            """
        args.append(safeLimit + 1)
        let statementArgs = StatementArguments(args) ?? StatementArguments()
        let fetched = try await pool.read { db in
            try PolishRecordRow.fetchAll(db, sql: sql, arguments: statementArgs)
                .map { $0.toDomain() }
        }
        let hasMore = fetched.count > safeLimit
        let items = hasMore ? Array(fetched.dropLast()) : fetched
        let nextCursor = hasMore ? items.last.map {
            PolishRecordPageCursor(sortTimestamp: $0.adoptedAt ?? $0.createdAt, id: $0.id)
        } : nil
        return PolishRecordPage(items: items, nextCursor: nextCursor, hasMore: hasMore)
    }

    /// Returns a safe FTS5 `unicode61` MATCH expression only for pure ASCII alphanumeric/space queries
    /// so CJK substring queries keep exact `LIKE` matching without regressions.
    private static func ftsMatchExpressionIfSafe(_ query: String) -> String? {
        guard !query.isEmpty else { return nil }
        for scalar in query.unicodeScalars {
            let isASCIIWord = (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
                || scalar.value == 32
            if !isASCIIWord {
                return nil
            }
        }
        let tokens = query.split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }

    public func availableFilterFacets() async throws -> HistoryFilterFacets {
        try await pool.read { db in
            let appRows = try Row.fetchAll(db, sql: """
                SELECT source_app_bundle_id, MAX(source_app_name) AS app_name
                FROM polish_records
                WHERE deleted_at IS NULL
                  AND adoption_state = ?
                  AND source_app_bundle_id IS NOT NULL
                  AND TRIM(source_app_bundle_id) != ''
                GROUP BY source_app_bundle_id
                ORDER BY COALESCE(MAX(source_app_name), source_app_bundle_id) ASC
                """, arguments: [AdoptionState.adopted])
            let apps = appRows.compactMap { row -> HistoryFilterFacets.AppFacet? in
                guard let bundleID: String = row["source_app_bundle_id"], !bundleID.isEmpty else { return nil }
                let rawName: String? = row["app_name"]
                let displayName = (rawName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? bundleID
                return HistoryFilterFacets.AppFacet(bundleID: bundleID, displayName: displayName)
            }

            let styleRows = try Row.fetchAll(db, sql: """
                SELECT DISTINCT
                    COALESCE(NULLIF(TRIM(style_id), ''), NULLIF(TRIM(tone), '')) AS style_key,
                    NULLIF(TRIM(style_name_snapshot), '') AS style_name
                FROM polish_records
                WHERE deleted_at IS NULL
                  AND adoption_state = ?
                  AND (
                      (style_id IS NOT NULL AND TRIM(style_id) != '')
                      OR (tone IS NOT NULL AND TRIM(tone) != '')
                  )
                ORDER BY style_key ASC
                """, arguments: [AdoptionState.adopted])
            var seenStyleKeys = Set<String>()
            var styles: [HistoryFilterFacets.StyleFacet] = []
            for row in styleRows {
                guard let key: String = row["style_key"], !key.isEmpty, !seenStyleKeys.contains(key) else {
                    continue
                }
                seenStyleKeys.insert(key)
                let snapshot: String? = row["style_name"]
                let title: String
                if let snapshot, !snapshot.isEmpty {
                    title = snapshot
                } else if let builtin = PolishStyleID.builtinTone(for: key) {
                    title = builtin.title
                } else if let preset = TonePreset(rawValue: key) {
                    title = preset.title
                } else {
                    title = key
                }
                styles.append(HistoryFilterFacets.StyleFacet(key: key, title: title))
            }
            return HistoryFilterFacets(apps: apps, styles: styles)
        }
    }

    private static func escapeLikePattern(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    public func softDelete(id: String, at timestamp: String) async throws {
        _ = try await hideRecord(id: id, at: timestamp)
    }

    public func hideRecord(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.user, id]
            )
            return db.changesCount == 1
        }
    }

    public func restoreRecord(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET deleted_at = NULL, deletion_cause = NULL, updated_at = ?
                WHERE id = ? AND deletion_cause = ?
                """,
                arguments: [timestamp, id, DeletionCause.user]
            )
            return db.changesCount == 1
        }
    }

    public func userHiddenRecords() async throws -> [PolishRecord] {
        try await pool.read { db in
            try PolishRecordRow
                .filter(Column("deletion_cause") == DeletionCause.user)
                .order(Column("deleted_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func markAdopted(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            guard var row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else {
                return false
            }
            let started = row.extractionState == ExtractionState.notStarted
            row.adoptionState = AdoptionState.adopted
            row.adoptedAt = timestamp
            row.updatedAt = timestamp
            if started {
                row.extractionState = ExtractionState.running
            }
            try row.update(db)
            return started
        }
    }

    public func markExtraction(id: String, state: String, at timestamp: String) async throws {
        try await pool.write { db in
            guard var row = try PolishRecordRow.fetchOne(db, key: id), row.deletedAt == nil else { return }
            row.extractionState = state
            row.updatedAt = timestamp
            try row.update(db)
        }
    }

    public func completeExtraction(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.succeeded, timestamp, id, ExtractionState.running]
            )
            guard db.changesCount == 1 else {
                return false
            }
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE polish_record_id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.replaced, id]
            )
            for point in points {
                var clean = point
                clean.deletedAt = nil
                clean.deletionCause = nil
                try KnowledgePointRow.fromDomain(clean).insert(db)
            }
            return true
        }
    }

    public func replaceExtractedPoints(id: String, points: [KnowledgePoint], at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [ExtractionState.succeeded, timestamp, id]
            )
            guard db.changesCount == 1 else {
                return false
            }
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE polish_record_id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.replaced, id]
            )
            for point in points {
                var clean = point
                clean.deletedAt = nil
                clean.deletionCause = nil
                try KnowledgePointRow.fromDomain(clean).insert(db)
            }
            return true
        }
    }

    public func failExtraction(id: String, error: ExtractionFailure, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = ?, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.failed, error.rawValue, timestamp, id, ExtractionState.running]
            )
            return db.changesCount == 1
        }
    }

    public func claimRetry(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NULL AND extraction_state = ?
                """,
                arguments: [ExtractionState.running, timestamp, id, ExtractionState.failed]
            )
            return db.changesCount == 1
        }
    }

    public func failStaleExtractions(olderThan timestamp: String, at now: String) async throws {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE polish_records
                SET extraction_state = ?, extraction_error = ?, updated_at = ?
                WHERE extraction_state = ? AND deleted_at IS NULL AND updated_at < ?
                """,
                arguments: [
                    ExtractionState.failed,
                    ExtractionFailure.interrupted.rawValue,
                    now,
                    ExtractionState.running,
                    timestamp,
                ]
            )
        }
    }
}

public final class GRDBKnowledgePointRepository: KnowledgePointRepository, Sendable {
    private let pool: DatabasePool

    public init(pool: DatabasePool) {
        self.pool = pool
    }

    public func insert(_ points: [KnowledgePoint]) async throws {
        let rows = points.map(KnowledgePointRow.fromDomain)
        try await pool.write { db in
            for row in rows {
                try row.insert(db)
            }
        }
    }

    public func points(recordID: String) async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow
                .filter(Column("polish_record_id") == recordID && Column("deleted_at") == nil)
                .order(Column("created_at").asc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func archivePoints() async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow.fetchAll(db, sql: """
                SELECT kp.*
                FROM knowledge_points AS kp
                JOIN polish_records AS pr ON kp.polish_record_id = pr.id
                WHERE kp.deleted_at IS NULL
                  AND pr.deleted_at IS NULL
                  AND pr.adoption_state = ?
                  AND pr.extraction_state = ?
                """, arguments: [AdoptionState.adopted, ExtractionState.succeeded])
                .map { $0.toDomain() }
        }
    }

    public func fetchKnowledgeArchiveEntries() async throws -> [KnowledgeArchiveEntry] {
        try await pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT kp.*,
                       pr.source_text AS archive_source_text,
                       pr.polished_text AS archive_polished_text,
                       pr.source_app_bundle_id AS archive_source_app_bundle_id,
                       pr.source_app_name AS archive_source_app_name,
                       pr.created_at AS archive_record_created_at,
                       pr.adopted_at AS archive_adopted_at
                FROM knowledge_points AS kp
                JOIN polish_records AS pr ON kp.polish_record_id = pr.id
                WHERE kp.deleted_at IS NULL
                  AND pr.deleted_at IS NULL
                  AND pr.adoption_state = ?
                ORDER BY COALESCE(pr.adopted_at, pr.created_at) DESC, kp.created_at DESC
                """, arguments: [AdoptionState.adopted])
            return rows.compactMap { row -> KnowledgeArchiveEntry? in
                guard let pointRow = try? KnowledgePointRow(row: row) else { return nil }
                let sourceText: String = row["archive_source_text"] ?? ""
                let polishedText: String = row["archive_polished_text"] ?? ""
                let bundleID: String? = row["archive_source_app_bundle_id"]
                let appName: String? = row["archive_source_app_name"]
                let createdAt: String = row["archive_record_created_at"] ?? pointRow.createdAt
                let adoptedAt: String? = row["archive_adopted_at"]
                return KnowledgeArchiveEntry(
                    point: pointRow.toDomain(),
                    sourceText: sourceText,
                    polishedText: polishedText,
                    sourceAppBundleID: bundleID,
                    sourceAppName: appName,
                    recordCreatedAt: createdAt,
                    adoptedAt: adoptedAt
                )
            }
        }
    }

    public func hidePoint(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = ?, updated_at = ?, deletion_cause = ?
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [timestamp, timestamp, DeletionCause.user, id]
            )
            return db.changesCount == 1
        }
    }

    public func restorePoint(id: String, at timestamp: String) async throws -> Bool {
        try await pool.write { db in
            try db.execute(
                sql: """
                UPDATE knowledge_points
                SET deleted_at = NULL, deletion_cause = NULL, updated_at = ?
                WHERE id = ? AND deletion_cause = ?
                """,
                arguments: [timestamp, id, DeletionCause.user]
            )
            return db.changesCount == 1
        }
    }

    public func userHiddenPoints() async throws -> [KnowledgePoint] {
        try await pool.read { db in
            try KnowledgePointRow
                .filter(Column("deletion_cause") == DeletionCause.user)
                .order(Column("deleted_at").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
        }
    }

    public func updatePointCanonicalFields(
        updates: [KnowledgePointAssignmentUpdate],
        at timestamp: String
    ) async throws {
        guard !updates.isEmpty else { return }
        let items = updates
        let ts = timestamp
        try await pool.write { db in
            for item in items {
                try db.execute(
                    sql: """
                    UPDATE knowledge_points
                    SET canonical_key = ?, assignment_source = ?, updated_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                    arguments: [item.canonicalKey, item.assignmentSource, ts, item.pointID]
                )
            }
        }
    }

    public func ungroupedOrSingletonPoints(includeAll: Bool) async throws -> [KnowledgePoint] {
        try await pool.read { db in
            let all = try KnowledgePointRow
                .filter(sql: "deleted_at IS NULL AND COALESCE(assignment_source, '') != 'user_manual'")
                .order(Column("created_at").desc, Column("id").desc)
                .fetchAll(db)
                .map { $0.toDomain() }
            if includeAll {
                return all
            }
            let countsByConcept = Dictionary(
                grouping: all.compactMap(\.conceptID),
                by: { $0 }
            ).mapValues(\.count)
            return all.filter { point in
                guard let cid = point.conceptID else { return true }
                return (countsByConcept[cid] ?? 0) <= 1
            }
        }
    }
}
