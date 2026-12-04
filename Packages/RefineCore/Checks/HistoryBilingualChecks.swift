import Foundation
import RefineCore

func runHistoryBilingualChecks() {
    bilingualSlowLoopSchemaAndTolerantValidation()
    bilingualArchiveFoldingStaysStable()
    timelineDateGrouperHandlesLocalTimezoneAndYearBoundaries()
    historySearchFilterDateBoundsAndCount()
}

private func bilingualSlowLoopSchemaAndTolerantValidation() {
    let schema = SlowLoopSchema.schemaObject()
    let props = schema["properties"] as? [String: Any]
    let kp = props?["knowledge_points"] as? [String: Any]
    let items = kp?["items"] as? [String: Any]
    let required = Set((items?["required"] as? [String]) ?? [])
    expect(required.contains("title_zh"), "schema requires title_zh")
    expect(required.contains("preferred_zh"), "schema requires preferred_zh")
    expect(required.contains("rationale_zh"), "schema requires rationale_zh")

    // Bilingual JSON round-trip
    let bilingualJSON = Data("""
    {
      "schema_version": "1",
      "knowledge_points": [
        {
          "kind": "phrasing",
          "title": "Align on timeline",
          "title_zh": "对齐时间线",
          "source_span": "sync on schedule",
          "preferred_text": "align on the timeline",
          "preferred_zh": "就时间线达成一致",
          "rationale": "More idiomatic in cross-functional updates.",
          "rationale_zh": "在跨团队沟通中更地道自然。",
          "confidence": 0.92
        }
      ]
    }
    """.utf8)
    do {
        let items = try SlowLoopValidator.validate(jsonData: bilingualJSON)
        expect(items.count == 1, "bilingual item count")
        expect(items[0].titleZh == "对齐时间线", "title_zh parsed")
        expect(items[0].preferredZh == "就时间线达成一致", "preferred_zh parsed")
        expect(items[0].rationaleZh == "在跨团队沟通中更地道自然。", "rationale_zh parsed")
    } catch {
        expect(false, "bilingual JSON failed: \(error)")
    }

    // Legacy English-only JSON remains valid
    let legacyJSON = Data("""
    {
      "schema_version": "1",
      "knowledge_points": [
        {
          "kind": "term",
          "title": "Latency",
          "source_span": "slow time",
          "preferred_text": "p95 latency",
          "rationale": "Use standard metric terminology.",
          "confidence": 0.85
        }
      ]
    }
    """.utf8)
    do {
        let items = try SlowLoopValidator.validate(jsonData: legacyJSON)
        expect(items.count == 1, "legacy item count")
        expect(items[0].titleZh == nil && items[0].preferredZh == nil && items[0].rationaleZh == nil, "legacy missing zh decodes nil")
    } catch {
        expect(false, "legacy JSON failed: \(error)")
    }
}

private func bilingualArchiveFoldingStaysStable() {
    let legacyPoint = KnowledgePoint(
        id: "kp-1",
        polishRecordID: "rec-1",
        kind: "phrasing",
        title: "Align on timeline",
        sourceSpan: "sync schedule",
        preferredText: "Align on the timeline",
        rationale: "Idiomatic business phrasing.",
        confidence: 0.8,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-01T10:00:00Z",
        updatedAt: "2026-12-01T10:00:00Z",
        deletedAt: nil
    )
    let bilingualPoint = KnowledgePoint(
        id: "kp-2",
        polishRecordID: "rec-2",
        kind: "phrasing",
        title: "Align on timeline",
        titleZh: "对齐时间线",
        sourceSpan: "sync up date",
        preferredText: "align on the timeline",
        preferredZh: "就时间线达成一致",
        rationale: "More concise and direct.",
        rationaleZh: "比直译更简洁地道。",
        confidence: 0.9,
        schemaVersion: "1",
        extractorProvider: "openai",
        extractorModel: "gpt-4o-mini",
        createdAt: "2026-12-04T10:00:00Z",
        updatedAt: "2026-12-04T10:00:00Z",
        deletedAt: nil
    )
    expect(!legacyPoint.hasBilingualDetails, "legacy point hasBilingualDetails is false")
    expect(bilingualPoint.hasBilingualDetails, "bilingual point hasBilingualDetails is true")

    let archive = KnowledgeArchive.build(from: [legacyPoint, bilingualPoint])
    expect(archive.clusters.count == 1, "legacy and bilingual merge into same cluster")
    let cluster = archive.clusters[0]
    expect(cluster.frequency == 2, "merged cluster frequency")
    expect(cluster.displayTitleZh == "对齐时间线", "cluster picks bilingual titleZh")
    expect(cluster.displayPreferredZh == "就时间线达成一致", "cluster picks bilingual preferredZh")
    expect(cluster.rationaleZh == "比直译更简洁地道。", "cluster picks bilingual rationaleZh")
}

private func timelineDateGrouperHandlesLocalTimezoneAndYearBoundaries() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)! // Asia/Shanghai (UTC+8)
    let now = Timestamp.date(from: "2026-12-04T04:00:00Z")! // 2026-12-04 12:00 CST

    func makeRecord(id: String, adoptedAt: String) -> PolishRecord {
        PolishRecord(
            id: id,
            sourceText: "src",
            polishedText: "pol",
            sourceAppBundleID: nil,
            sourceAppName: nil,
            tone: "concise",
            targetLocale: nil,
            provider: "openai",
            model: "gpt-4o-mini",
            promptVersion: "v7",
            adoptionState: AdoptionState.adopted,
            adoptedAt: adoptedAt,
            extractionState: ExtractionState.succeeded,
            createdAt: adoptedAt,
            updatedAt: adoptedAt,
            deletedAt: nil
        )
    }

    // 2026-12-03T16:30:00Z == 2026-12-04 00:30 CST (today in UTC+8!)
    let rTodayEarly = makeRecord(id: "r1", adoptedAt: "2026-12-03T16:30:00Z")
    // 2026-12-03T15:30:00Z == 2026-12-03 23:30 CST (yesterday in UTC+8!)
    let rYesterdayLate = makeRecord(id: "r2", adoptedAt: "2026-12-03T15:30:00Z")
    // 2026-12-01T08:00:00Z == 2026-12-01 16:00 CST (same year)
    let rEarlierSameYear = makeRecord(id: "r3", adoptedAt: "2026-12-01T08:00:00Z")
    // 2025-11-28T08:00:00Z == 2025-11-28 16:00 CST (prior year)
    let rPriorYear = makeRecord(id: "r4", adoptedAt: "2025-11-28T08:00:00Z")

    let sections = TimelineDateGrouper.group(
        [rTodayEarly, rYesterdayLate, rEarlierSameYear, rPriorYear],
        now: now,
        calendar: calendar
    )
    expect(sections.count == 4, "4 distinct local date sections")
    expect(sections[0].title == "今天" && sections[0].records.map(\.id) == ["r1"], "midnight UTC+8 lands in 今天")
    expect(sections[1].title == "昨天" && sections[1].records.map(\.id) == ["r2"], "23:30 UTC+8 lands in 昨天")
    expect(sections[2].title.hasPrefix("12月01日 周"), "same year shows MM月dd日 周X")
    expect(sections[3].title.hasPrefix("2025年11月28日 周"), "prior year shows yyyy年MM月dd日 周X")
    expect(TimelineDateGrouper.localTimeHHmm(for: "2026-12-03T16:30:00Z", calendar: calendar) == "00:30", "local HH:mm formatting")
}

private func historySearchFilterDateBoundsAndCount() {
    var filter = HistorySearchFilter()
    expect(filter.activeFilterCount == 0 && !filter.hasActiveFilters, "empty filter count")
    filter.query = "  对齐  "
    expect(filter.activeFilterCount == 0 && filter.hasActiveFilters, "query activates hasActiveFilters")
    filter.dateRange = .today
    filter.knowledgeKind = "phrasing"
    filter.scope = .knowledgePoints
    expect(filter.activeFilterCount == 3, "activeFilterCount tracks 3 filters")

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Timestamp.date(from: "2026-12-04T12:00:00Z")!
    let bounds = filter.dateRange.utcBounds(now: now, calendar: calendar)
    expect(bounds?.start == "2026-12-04T00:00:00Z" && bounds?.end == "2026-12-05T00:00:00Z", "today UTC bounds")

    filter.resetAll()
    expect(!filter.hasActiveFilters && filter.query.isEmpty, "resetAll clears everything")
}
