import Foundation

public struct RedactionDisplayText: Sendable, Equatable {
    public var text: String
    public var markUTF16Ranges: [Range<Int>]

    public static let empty = RedactionDisplayText(text: "", markUTF16Ranges: [])

    public init(text: String, markUTF16Ranges: [Range<Int>]) {
        self.text = text
        self.markUTF16Ranges = markUTF16Ranges
    }

    public mutating func append(_ chunk: RedactionDisplayText) {
        let base = text.utf16.count
        text += chunk.text
        markUTF16Ranges.append(contentsOf: chunk.markUTF16Ranges.map { range in
            (range.lowerBound + base)..<(range.upperBound + base)
        })
    }
}

public enum RedactionRestoreOutcome: Sendable, Equatable {
    case restored(String)
    case incompletePlaceholders(missing: [String], safeRedactedText: String)
}

/// 100% offline, pure-memory, deterministic sensitive-information redaction and restoration engine.
public struct RedactionEngine: Sendable {
    public init() {}

    public func redact(
        _ text: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules = .empty,
        externalSpans: [ExternalRedactionSpan] = []
    ) -> RedactionResult {
        guard preferences.isEnabled, !text.isEmpty else {
            return .unchanged(text)
        }

        var candidates = BuiltInRedactionDetectors.detect(
            in: text,
            preferences: preferences,
            highRiskOnly: false,
            excludedHost: { customRules.isHostExcluded($0) }
        )
        if preferences.enableCustomLibrary {
            candidates.append(contentsOf: customRules.detect(in: text, highRiskOnly: false))
        }

        if !externalSpans.isEmpty {
            let excluded = customRules.excludedRanges(in: text)
            for span in externalSpans {
                guard span.range.lowerBound >= text.startIndex,
                      span.range.upperBound <= text.endIndex,
                      span.range.lowerBound < span.range.upperBound
                else { continue }
                if excluded.contains(where: { $0.overlaps(span.range) }) {
                    continue
                }
                switch span.source {
                case .systemNER:
                    guard preferences.enableSystemNER else { continue }
                    candidates.append(RawRedactionCandidate(
                        range: span.range,
                        category: span.category,
                        source: .systemNER,
                        priority: 150,
                        isHighRisk: false
                    ))
                case .localModel:
                    guard preferences.enableLocalPIIModel else { continue }
                    candidates.append(RawRedactionCandidate(
                        range: span.range,
                        category: span.category,
                        source: .localModel,
                        priority: 120,
                        isHighRisk: false
                    ))
                case .builtIn, .custom:
                    break
                }
            }
        }

        return buildResult(from: text, candidates: candidates)
    }

    /// Independently masks high-risk secrets for local history storage even when outbound redaction is off.
    public func maskHighRiskForHistory(
        _ text: String,
        customRules: CompiledCustomRules = .empty
    ) -> String {
        guard !text.isEmpty else { return text }
        var candidates = BuiltInRedactionDetectors.detect(in: text, preferences: .default, highRiskOnly: true)
        candidates.append(contentsOf: customRules.detect(in: text, highRiskOnly: true))
        let result = buildResult(from: text, candidates: candidates)
        guard result.hasRedactions else { return text }
        return historySafeText(from: result.redactedText, using: result.map)
    }

    public func restore(
        _ polishedRedactedText: String,
        using map: SessionRedactionMap
    ) -> RedactionRestoreOutcome {
        guard !map.isEmpty else { return .restored(polishedRedactedText) }

        var missing: [String] = []
        for (placeholder, entry) in map.entries.sorted(by: { $0.key < $1.key }) {
            let found = countOccurrences(of: placeholder, in: polishedRedactedText)
            if found < entry.occurrenceCount {
                missing.append(placeholder)
            }
        }

        if !missing.isEmpty {
            return .incompletePlaceholders(missing: missing, safeRedactedText: polishedRedactedText)
        }

        var restored = polishedRedactedText
        for (placeholder, entry) in map.entries {
            restored = restored.replacingOccurrences(of: placeholder, with: entry.originalText)
        }
        return .restored(restored)
    }

    /// Produces a history-safe string: high-risk placeholders become masked forms;
    /// `.url` / `.filePath` default to masked unless `preferences.allowPlainURLInHistory` is enabled;
    /// other non-high-risk placeholders are restored so normal history remains readable.
    public func historySafeText(
        from redactedText: String,
        using map: SessionRedactionMap,
        preferences: RedactionPreferences = .default
    ) -> String {
        guard !map.isEmpty else { return redactedText }
        var output = redactedText
        for (placeholder, entry) in map.entries {
            let replacement: String
            if entry.isHighRisk {
                replacement = entry.maskedDisplay
            } else if entry.category == .personName || entry.category == .organizationName || entry.category == .placeName {
                replacement = entry.maskedDisplay
            } else if entry.category == .url || entry.category == .filePath {
                replacement = preferences.allowPlainURLInHistory ? entry.originalText : entry.maskedDisplay
            } else {
                replacement = entry.originalText
            }
            output = output.replacingOccurrences(of: placeholder, with: replacement)
        }
        return output
    }

    /// Screen text for the candidate panel. `.masked` matches `maskedDisplayText` and has no marks.
    /// `.original` restores complete placeholders and records each restored span.
    public func displayText(
        from redactedText: String,
        using map: SessionRedactionMap,
        mode: RedactionDisplayMode
    ) -> RedactionDisplayText {
        guard !map.isEmpty else {
            return RedactionDisplayText(text: redactedText, markUTF16Ranges: [])
        }
        if mode == .masked {
            return RedactionDisplayText(
                text: maskedDisplayText(from: redactedText, using: map),
                markUTF16Ranges: []
            )
        }

        var pieces: [(range: Range<String.Index>, replacement: String)] = []
        for (placeholder, entry) in map.entries {
            var search = redactedText.startIndex
            while search < redactedText.endIndex,
                  let found = redactedText.range(of: placeholder, range: search..<redactedText.endIndex) {
                pieces.append((found, entry.originalText))
                search = found.upperBound
            }
        }
        pieces.sort { $0.range.lowerBound < $1.range.lowerBound }

        var output = ""
        var marks: [Range<Int>] = []
        var cursor = redactedText.startIndex
        for piece in pieces {
            if piece.range.lowerBound < cursor { continue }
            output.append(contentsOf: redactedText[cursor..<piece.range.lowerBound])
            let start = output.utf16.count
            output.append(piece.replacement)
            let end = output.utf16.count
            if start < end {
                marks.append(start..<end)
            }
            cursor = piece.range.upperBound
        }
        output.append(contentsOf: redactedText[cursor..<redactedText.endIndex])
        return RedactionDisplayText(text: output, markUTF16Ranges: marks)
    }

    /// Read-time mask for stored history text. Does not write, and does not consult `isEnabled`.
    public func readingMaskedText(
        _ storedText: String,
        preferences: RedactionPreferences,
        customRules: CompiledCustomRules = .empty
    ) -> String {
        guard !storedText.isEmpty else { return storedText }
        var reading = preferences
        reading.isEnabled = true
        let result = redact(storedText, preferences: reading, customRules: customRules)
        guard result.hasRedactions else { return storedText }
        return maskedDisplayText(from: result.redactedText, using: result.map)
    }

    /// Produces a screen-safe masked preview for the candidate panel and word diff.
    public func maskedDisplayText(
        from redactedText: String,
        using map: SessionRedactionMap
    ) -> String {
        guard !map.isEmpty else { return redactedText }
        var output = redactedText
        for (placeholder, entry) in map.entries {
            output = output.replacingOccurrences(of: placeholder, with: entry.maskedDisplay)
        }
        return output
    }

    private func buildResult(from text: String, candidates: [RawRedactionCandidate]) -> RedactionResult {
        guard !candidates.isEmpty else { return .unchanged(text) }

        // Ignore any candidate overlapping an existing {{...}} placeholder in the input.
        let existingPlaceholders = ProtectedSpanLexer.spans(in: text)
            .filter { $0.kind == .redactionPlaceholder }
            .map(\.range)

        let filtered = candidates.filter { candidate in
            !existingPlaceholders.contains { $0.overlaps(candidate.range) }
        }
        guard !filtered.isEmpty else { return .unchanged(text) }

        // Deterministic sort: start asc -> length desc (longest match wins) -> priority desc.
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            let lhsLen = text.distance(from: lhs.range.lowerBound, to: lhs.range.upperBound)
            let rhsLen = text.distance(from: rhs.range.lowerBound, to: rhs.range.upperBound)
            if lhsLen != rhsLen {
                return lhsLen > rhsLen
            }
            return lhs.priority > rhs.priority
        }

        // Greedy non-overlapping selection.
        var selected: [RawRedactionCandidate] = []
        var lastEnd = text.startIndex
        for candidate in sorted {
            if candidate.range.lowerBound >= lastEnd {
                selected.append(candidate)
                lastEnd = candidate.range.upperBound
            }
        }
        guard !selected.isEmpty else { return .unchanged(text) }

        struct ValueKey: Hashable {
            let prefix: String
            let value: String
        }

        var prefixCounters: [String: Int] = [:]
        var valueToPlaceholder: [ValueKey: String] = [:]
        var entryBuilders: [String: (original: String, masked: String, category: RedactionCategory, source: RedactionSource, isHighRisk: Bool, count: Int)] = [:]

        var redactedText = ""
        var cursor = text.startIndex
        var pendingMatchRecords: [(sourceRange: Range<String.Index>, redactedStartOffset: Int, placeholder: String, masked: String, category: RedactionCategory, source: RedactionSource, isHighRisk: Bool)] = []

        for item in selected {
            if item.range.lowerBound > cursor {
                redactedText.append(contentsOf: text[cursor..<item.range.lowerBound])
            }
            let original = String(text[item.range])
            let prefix = item.category.placeholderPrefix
            let key = ValueKey(prefix: prefix, value: original)

            let placeholder: String
            let indexNumber: Int
            if let existing = valueToPlaceholder[key] {
                placeholder = existing
                let existingBuilder = entryBuilders[placeholder]!
                entryBuilders[placeholder] = (
                    existingBuilder.original,
                    existingBuilder.masked,
                    existingBuilder.category,
                    existingBuilder.source,
                    existingBuilder.isHighRisk || item.isHighRisk,
                    existingBuilder.count + 1
                )
            } else {
                indexNumber = prefixCounters[prefix, default: 0] + 1
                prefixCounters[prefix] = indexNumber
                placeholder = "{{\(prefix)_\(indexNumber)}}"
                valueToPlaceholder[key] = placeholder
                let masked = Self.maskedForm(for: original, category: item.category, isHighRisk: item.isHighRisk, index: indexNumber)
                entryBuilders[placeholder] = (original, masked, item.category, item.source, item.isHighRisk, 1)
            }

            let startOffset = redactedText.count
            redactedText.append(placeholder)
            let builder = entryBuilders[placeholder]!
            pendingMatchRecords.append((
                sourceRange: item.range,
                redactedStartOffset: startOffset,
                placeholder: placeholder,
                masked: builder.masked,
                category: item.category,
                source: item.source,
                isHighRisk: builder.isHighRisk
            ))
            cursor = item.range.upperBound
        }

        if cursor < text.endIndex {
            redactedText.append(contentsOf: text[cursor..<text.endIndex])
        }

        var matches: [RedactionMatch] = []
        matches.reserveCapacity(pendingMatchRecords.count)
        for record in pendingMatchRecords {
            let startIdx = redactedText.index(redactedText.startIndex, offsetBy: record.redactedStartOffset)
            let endIdx = redactedText.index(startIdx, offsetBy: record.placeholder.count)
            matches.append(RedactionMatch(
                sourceRange: record.sourceRange,
                redactedRange: startIdx..<endIdx,
                placeholder: record.placeholder,
                maskedDisplay: record.masked,
                category: record.category,
                source: record.source,
                isHighRisk: record.isHighRisk
            ))
        }

        var entries: [String: SessionRedactionMap.Entry] = [:]
        for (placeholder, builder) in entryBuilders {
            entries[placeholder] = SessionRedactionMap.Entry(
                placeholder: placeholder,
                originalText: builder.original,
                maskedDisplay: builder.masked,
                category: builder.category,
                source: builder.source,
                isHighRisk: builder.isHighRisk,
                occurrenceCount: builder.count
            )
        }

        var summaryMap: [String: RedactionCategorySummary] = [:]
        var summaryOrder: [String] = []
        for match in matches {
            let key = "\(match.category.placeholderPrefix)-\(match.source.originLabel)"
            if var existing = summaryMap[key] {
                existing.count += 1
                summaryMap[key] = existing
            } else {
                summaryOrder.append(key)
                summaryMap[key] = RedactionCategorySummary(
                    category: match.category,
                    isCustom: match.source.isCustom,
                    sourceOrigin: match.source.originLabel,
                    count: 1
                )
            }
        }
        let categoryCounts = summaryOrder.compactMap { summaryMap[$0] }

        return RedactionResult(
            originalText: text,
            redactedText: redactedText,
            matches: matches,
            map: SessionRedactionMap(entries: entries),
            categoryCounts: categoryCounts
        )
    }

    private static func maskedForm(for original: String, category: RedactionCategory, isHighRisk: Bool, index: Int) -> String {
        switch category {
        case .privateKey:
            return "[已脱敏：私钥 #\(index)]"
        case .password:
            return "[已脱敏：密码 #\(index)]"
        case .connectionURI:
            return "[已脱敏：连接串 #\(index)]"
        case .url:
            return isHighRisk ? "[高危链接 #\(index)]" : "[链接 #\(index)]"
        case .filePath:
            return "[路径 #\(index)]"
        case .apiKey, .jwt, .highEntropyToken:
            let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 10 {
                let prefix = String(trimmed.prefix(3))
                let suffix = String(trimmed.suffix(4))
                return "\(prefix)****\(suffix)"
            }
            return "[已脱敏：\(category.displayName) #\(index)]"
        case .bankCard:
            let digits = original.filter(\.isNumber)
            if digits.count >= 8 {
                return "****\(digits.suffix(4))"
            }
            return "[已脱敏：银行卡 #\(index)]"
        case .idCard:
            if original.count >= 10 {
                return "\(original.prefix(3))***********\(original.suffix(4))"
            }
            return "[已脱敏：身份证 #\(index)]"
        case .phone:
            if original.count >= 7 {
                return "\(original.prefix(3))****\(original.suffix(4))"
            }
            return "[已脱敏：手机号 #\(index)]"
        case .custom(let tag):
            return "[已脱敏：\(tag.displayName) #\(index)]"
        default:
            return "[已脱敏：\(category.displayName) #\(index)]"
        }
    }

    private func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            count += 1
            searchStart = range.upperBound
        }
        return count
    }
}
