import Foundation

/// A span of the source text that must survive polishing verbatim.
/// Produced by `ProtectedSpanLexer`; never persisted.
public struct ProtectedSpan: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable, CaseIterable {
        case redactionPlaceholder
        case backtickCode
        case url
        case email
        case jiraKey
        case gitlabMergeRequest
        case prefixedMergeRequest
        case githubNumber
        case mention
        case screamingSnake
        case snakeCase
        case camelOrPascal
    }

    public var kind: Kind
    public var text: String
    public var range: Range<String.Index>

    public init(kind: Kind, text: String, range: Range<String.Index>) {
        self.kind = kind
        self.text = text
        self.range = range
    }
}
