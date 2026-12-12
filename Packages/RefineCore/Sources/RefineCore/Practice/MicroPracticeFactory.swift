import Foundation

public enum MicroPracticeFactory {
    public static func makeCloze(
        sentence: String,
        target: String,
        hintZh: String
    ) -> MicroPracticeItem {
        let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSentence.isEmpty, !trimmedTarget.isEmpty else {
            return unavailable(
                cardType: .cloze,
                reason: "找不到稳定挖空点，请换一条语料或改用纠错/回忆题型。"
            )
        }
        guard let range = trimmedSentence.range(of: trimmedTarget, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return unavailable(
                cardType: .cloze,
                reason: "找不到稳定挖空点，请换一条语料或改用纠错/回忆题型。"
            )
        }
        let blanked = trimmedSentence.replacingCharacters(in: range, with: "______")
        let answer = String(trimmedSentence[range])
        let hint = hintZh.trimmingCharacters(in: .whitespacesAndNewlines)
        return MicroPracticeItem(
            cardType: .cloze,
            status: .ready,
            promptText: blanked,
            hintZh: hint.isEmpty ? "根据语境补全被挖空的表达。" : hint,
            answerText: answer
        )
    }

    public static func makeSpotFix(from entry: KnowledgeArchiveEntry) -> MicroPracticeItem {
        let source = entry.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let polished = entry.polishedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !polished.isEmpty else {
            return unavailable(
                cardType: .spotFix,
                reason: "这条润色记录缺少可对照的原文或润色稿。"
            )
        }
        let rationale = firstNonEmpty(entry.point.rationaleZh, entry.point.rationale, entry.point.microTip)
        let hintParts = [
            entry.displayAppName,
            entry.point.resolvedErrorCategory?.titleZh,
            entry.point.patternTitle,
        ].compactMap { value -> String? in
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return nil
            }
            return trimmed
        }
        return MicroPracticeItem(
            cardType: .spotFix,
            status: .ready,
            promptText: source,
            hintZh: hintParts.isEmpty ? "先看自己当时写下的原句，再对照当年润色稿。" : hintParts.joined(separator: " · "),
            answerText: polished,
            contrastText: polished,
            rationaleZh: rationale
        )
    }

    public static func makeActiveRecall(from expression: SavedExpression) -> MicroPracticeItem {
        let answer = expression.expressionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let intent = firstNonEmpty(expression.meaningOrTranslation, expression.usageNote) ?? ""
        guard !answer.isEmpty, !intent.isEmpty else {
            return unavailable(
                cardType: .activeRecall,
                reason: "这条收藏缺少中文意图或原句，暂时无法做主动回忆。"
            )
        }
        var hintParts: [String] = []
        if let app = expression.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
            hintParts.append("来源场景：\(app)")
        }
        if let context = expression.sourceContext?.trimmingCharacters(in: .whitespacesAndNewlines), !context.isEmpty {
            hintParts.append(context)
        }
        if let note = expression.usageNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            hintParts.append(note)
        }
        return MicroPracticeItem(
            cardType: .activeRecall,
            status: .ready,
            promptText: intent,
            hintZh: hintParts.isEmpty ? "根据中文意图回忆收藏的原句。" : hintParts.joined(separator: " · "),
            answerText: answer
        )
    }

    public static func make(from card: ReviewCard) -> MicroPracticeItem {
        let payload = card.promptPayload
        guard payload.isComplete else {
            return unavailable(
                cardType: card.cardType,
                reason: "这张温习卡的题面不完整，暂时无法重出。"
            )
        }
        return MicroPracticeItem(
            id: card.id,
            cardType: payload.cardType,
            status: .ready,
            promptText: payload.promptText,
            hintZh: payload.hintZh,
            answerText: payload.answerText,
            contrastText: payload.contrastText,
            rationaleZh: payload.rationaleZh
        )
    }

    public static func make(
        from expression: SavedExpression,
        preferred: ReviewCardType? = nil
    ) -> MicroPracticeItem {
        let preferredType = preferred ?? defaultType(for: expression)
        switch preferredType {
        case .cloze:
            let sentence = firstNonEmpty(expression.sourceContext, expression.examples.first, expression.expressionText) ?? ""
            let cloze = makeCloze(
                sentence: sentence,
                target: expression.expressionText,
                hintZh: firstNonEmpty(expression.meaningOrTranslation, expression.usageNote) ?? ""
            )
            if cloze.status == .ready { return cloze }
            return makeActiveRecall(from: expression)
        case .activeRecall:
            let recall = makeActiveRecall(from: expression)
            if recall.status == .ready { return recall }
            let sentence = firstNonEmpty(expression.sourceContext, expression.examples.first, expression.expressionText) ?? ""
            return makeCloze(
                sentence: sentence,
                target: expression.expressionText,
                hintZh: firstNonEmpty(expression.meaningOrTranslation, expression.usageNote) ?? ""
            )
        case .spotFix:
            return makeActiveRecall(from: expression)
        }
    }

    public static func defaultType(for expression: SavedExpression) -> ReviewCardType {
        switch expression.kind {
        case .sentence, .highlightPattern:
            return .cloze
        case .vocabulary, .collocation:
            return .activeRecall
        }
    }

    public static func payload(
        from item: MicroPracticeItem,
        sourceAppName: String?,
        sourceCreatedAt: String?
    ) -> ReviewPromptPayload {
        ReviewPromptPayload(
            cardType: item.cardType,
            promptText: item.promptText,
            hintZh: item.hintZh,
            answerText: item.answerText,
            contrastText: item.contrastText,
            rationaleZh: item.rationaleZh,
            sourceAppName: sourceAppName,
            sourceCreatedAt: sourceCreatedAt
        )
    }

    private static func unavailable(cardType: ReviewCardType, reason: String) -> MicroPracticeItem {
        MicroPracticeItem(
            cardType: cardType,
            status: .unavailable,
            promptText: "",
            hintZh: "",
            answerText: "",
            unavailableReason: reason
        )
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        for value in values {
            if let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}
