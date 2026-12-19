import Foundation

public enum RichIntegrityViolation: Sendable, Equatable {
    case missingAttachment(id: String)
    case duplicateAttachment(id: String)
    case fabricatedAttachment(id: String)
    case movedAttachmentParagraph(id: String, expectedParagraph: Int, actualParagraph: Int)
    case missingLink(id: String)
    case duplicateLink(id: String)
    case fabricatedLink(id: String)
    case missingProtectedSpan(span: String)
    case malformedMarkup(reason: String)

    public var userDescription: String {
        switch self {
        case let .missingAttachment(id):
            return "缺少附件锚点 \(id)"
        case let .duplicateAttachment(id):
            return "附件锚点 \(id) 出现重复"
        case let .fabricatedAttachment(id):
            return "出现未在原文中的附件锚点 \(id)"
        case let .movedAttachmentParagraph(id, expected, actual):
            return "附件 \(id) 跨段落移动（原第 \(expected + 1) 段 -> 第 \(actual + 1) 段）"
        case let .missingLink(id):
            return "缺少超链接标识 \(id)"
        case let .duplicateLink(id):
            return "超链接标识 \(id) 出现重复"
        case let .fabricatedLink(id):
            return "出现未在原文中的超链接标识 \(id)"
        case let .missingProtectedSpan(span):
            return "受保护片段「\(span)」被修改或丢失"
        case let .malformedMarkup(reason):
            return "富文本标记结构异常：\(reason)"
        }
    }
}

public enum RichIntegrityResult: Sendable, Equatable {
    case valid(RichDocumentIR)
    case invalid([RichIntegrityViolation])

    public var isValid: Bool {
        if case .valid = self { return true }
        return false
    }

    public var document: RichDocumentIR? {
        if case let .valid(doc) = self { return doc }
        return nil
    }

    public var violations: [RichIntegrityViolation] {
        if case let .invalid(list) = self { return list }
        return []
    }
}

public enum RichIntegrityVerifier {
    public static func verify(original: RichDocumentIR, candidateMarkup: String) -> RichIntegrityResult {
        let decoded: RichDocumentIR
        do {
            decoded = try RichMarkupCodec.decode(candidateMarkup, original: original)
        } catch let error as RichMarkupError {
            switch error {
            case let .malformed(reason):
                return .invalid([.malformedMarkup(reason: reason)])
            }
        } catch {
            return .invalid([.malformedMarkup(reason: error.localizedDescription)])
        }

        var violations: [RichIntegrityViolation] = []

        // 1. Attachment 1:1 conservation & paragraph boundary lock
        let origAttachments = original.allAttachments
        let candAttachments = decoded.allAttachments
        let origAttByID = Dictionary(origAttachments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var candAttCounts: [String: [RichAttachmentAnchor]] = [:]
        for att in candAttachments {
            candAttCounts[att.id, default: []].append(att)
        }

        for origAtt in origAttachments {
            let matches = candAttCounts[origAtt.id] ?? []
            if matches.isEmpty {
                violations.append(.missingAttachment(id: origAtt.id))
            } else {
                if matches.count > 1 {
                    violations.append(.duplicateAttachment(id: origAtt.id))
                }
                if let first = matches.first, first.paragraphIndex != origAtt.paragraphIndex {
                    violations.append(.movedAttachmentParagraph(
                        id: origAtt.id,
                        expectedParagraph: origAtt.paragraphIndex,
                        actualParagraph: first.paragraphIndex
                    ))
                }
            }
        }
        for (id, _) in candAttCounts where origAttByID[id] == nil {
            violations.append(.fabricatedAttachment(id: id))
        }

        // 2. Link 1:1 conservation
        let origLinks = original.allLinks
        let candLinks = decoded.allLinks
        let origLinkIDs = Set(origLinks.map(\.id))
        var candLinkCounts: [String: Int] = [:]
        for link in candLinks {
            candLinkCounts[link.id, default: 0] += 1
        }

        for origLink in origLinks {
            let count = candLinkCounts[origLink.id] ?? 0
            if count == 0 {
                violations.append(.missingLink(id: origLink.id))
            } else if count > 1 {
                violations.append(.duplicateLink(id: origLink.id))
            }
        }
        for (id, _) in candLinkCounts where !origLinkIDs.contains(id) {
            violations.append(.fabricatedLink(id: id))
        }

        // 3. Bare URLs & protected spans in natural language runs
        let missingSpans = ProtectedSpanLexer.missing(
            source: original.plainTextSummary,
            polished: decoded.plainTextSummary
        )
        for span in missingSpans where span.kind == .url {
            violations.append(.missingProtectedSpan(span: span.text))
        }

        if violations.isEmpty {
            return .valid(decoded)
        }
        return .invalid(violations)
    }
}
