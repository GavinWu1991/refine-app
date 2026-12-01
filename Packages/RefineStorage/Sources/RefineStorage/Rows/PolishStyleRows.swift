import Foundation
import GRDB
import RefineCore

struct PolishStyleRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "polish_styles"

    var id: String
    var name: String
    var summary: String?
    var instruction: String
    var targetLocale: String?
    var advancedConfigJSON: String?
    var createdAt: String
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case summary
        case instruction
        case targetLocale = "target_locale"
        case advancedConfigJSON = "advanced_config_json"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    func toDomain() -> PolishStyle {
        PolishStyle(
            id: id,
            source: .custom,
            name: name,
            summary: summary,
            instruction: instruction,
            targetLocale: targetLocale,
            advancedConfigJSON: advancedConfigJSON,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    static func fromDomain(_ style: PolishStyle) -> PolishStyleRow {
        PolishStyleRow(
            id: style.id,
            name: style.name,
            summary: style.summary,
            instruction: style.instruction,
            targetLocale: style.targetLocale,
            advancedConfigJSON: style.advancedConfigJSON,
            createdAt: style.createdAt,
            updatedAt: style.updatedAt,
            deletedAt: style.deletedAt
        )
    }
}

struct PolishStyleOrderRow: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "polish_style_order"

    var id: String
    var sortRank: Double
    var updatedAt: String
    var deletedAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case sortRank = "sort_rank"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }

    func toDomain() -> StyleOrderEntry {
        StyleOrderEntry(
            styleID: id,
            sortRank: sortRank,
            updatedAt: updatedAt,
            deletedAt: deletedAt
        )
    }

    static func fromDomain(_ entry: StyleOrderEntry) -> PolishStyleOrderRow {
        PolishStyleOrderRow(
            id: entry.styleID,
            sortRank: entry.sortRank,
            updatedAt: entry.updatedAt,
            deletedAt: entry.deletedAt
        )
    }
}
