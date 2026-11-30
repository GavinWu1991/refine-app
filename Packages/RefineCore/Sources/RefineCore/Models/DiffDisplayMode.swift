import Foundation

public enum DiffDisplayMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case full
    case insertsOnly
    case clean

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .full: "完整对比"
        case .insertsOnly: "仅新增"
        case .clean: "纯净文本"
        }
    }

    public var next: DiffDisplayMode {
        switch self {
        case .full: .insertsOnly
        case .insertsOnly: .clean
        case .clean: .full
        }
    }

    /// Filters an already-computed `WordDiff` without re-tokenizing or calling any model.
    public func apply(to diff: WordDiff) -> WordDiff {
        switch self {
        case .full:
            return diff
        case .insertsOnly:
            let filtered: [WordChange] = diff.changes.compactMap { change in
                switch change {
                case .equal(let text): .equal(text)
                case .insert(let text): .insert(text)
                case .delete: nil
                case .move(let text): .equal(text)
                }
            }
            return WordDiff(changes: filtered)
        case .clean:
            let filtered: [WordChange] = diff.changes.compactMap { change in
                switch change {
                case .equal(let text), .insert(let text), .move(let text): .equal(text)
                case .delete: nil
                }
            }
            return WordDiff(changes: filtered)
        }
    }
}
