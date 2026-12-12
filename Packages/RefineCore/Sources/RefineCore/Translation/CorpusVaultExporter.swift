import Foundation

public enum CorpusVaultExportFormat: String, Sendable, CaseIterable {
    case markdown
    case csv
}

public enum CorpusVaultExporter {
    public static func markdown(from expressions: [SavedExpression]) -> String {
        var lines: [String] = [
            "# Refine 个人语料素材本",
            "",
            "共 \(expressions.count) 条有效素材",
            "",
        ]
        for item in expressions {
            lines.append("## \(item.expressionText)")
            lines.append("- **分类**: \(item.kind.displayTitle)")
            lines.append("- **释义 / 译文**: \(item.meaningOrTranslation)")
            if let phonetic = item.phonetic?.trimmingCharacters(in: .whitespacesAndNewlines), !phonetic.isEmpty {
                lines.append("- **音标**: \(phonetic)")
            }
            if let usage = item.usageNote?.trimmingCharacters(in: .whitespacesAndNewlines), !usage.isEmpty {
                lines.append("- **用法备注**: \(usage)")
            }
            if !item.examples.isEmpty {
                lines.append("- **例句**: \(item.examples.joined(separator: " | "))")
            }
            if let context = item.sourceContext?.trimmingCharacters(in: .whitespacesAndNewlines), !context.isEmpty {
                lines.append("- **原句上下文**: \(context)")
            }
            if let app = item.sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty {
                lines.append("- **来源应用**: \(app)")
            }
            lines.append("- **查询次数快照**: \(item.lookupCountSnapshot)")
            lines.append("- **收藏时间**: \(item.createdAt)")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func csv(from expressions: [SavedExpression]) -> String {
        let header = [
            "id",
            "kind",
            "expression_text",
            "meaning_or_translation",
            "examples",
            "source_context",
            "source_app_name",
            "lookup_count_snapshot",
            "created_at",
        ].joined(separator: ",")
        var rows = [header]
        for item in expressions {
            let fields = [
                item.id,
                item.kind.rawValue,
                item.expressionText,
                item.meaningOrTranslation,
                item.examples.joined(separator: " | "),
                item.sourceContext ?? "",
                item.sourceAppName ?? "",
                String(item.lookupCountSnapshot),
                item.createdAt,
            ]
            rows.append(fields.map(escapeCSVField).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    private static func escapeCSVField(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r") {
            let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return raw
    }
}
