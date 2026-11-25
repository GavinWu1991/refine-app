import Foundation

public enum TonePreset: String, Sendable, Codable, CaseIterable, Identifiable {
    case casual
    case technical
    case formal

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .casual: "Casual"
        case .technical: "Technical"
        case .formal: "Formal"
        }
    }
}
