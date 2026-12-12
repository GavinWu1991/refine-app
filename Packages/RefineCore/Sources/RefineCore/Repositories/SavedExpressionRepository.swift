import Foundation

public protocol SavedExpressionRepository: Sendable {
    @discardableResult
    func saveOrUpdate(_ expression: SavedExpression) async throws -> SavedExpression
    func list(kindFilter: SavedExpressionKind?, limit: Int) async throws -> [SavedExpression]
    func search(_ query: String, kindFilter: SavedExpressionKind?, limit: Int) async throws -> [SavedExpression]
    func isSaved(normalizedText: String, kind: SavedExpressionKind) async throws -> Bool
    func softDelete(id: String, at timestamp: String) async throws
    func restore(id: String, at timestamp: String) async throws
    func hidden(limit: Int) async throws -> [SavedExpression]
}
