import Foundation

public enum ConnectivityStatus: String, Sendable, Equatable, Codable {
    case notChecked
    case accepted
    case noModelsInstalled
    case rejected
    case unreachable

    public static func classify(httpStatus: Int?) -> ConnectivityStatus {
        guard let httpStatus else { return .unreachable }
        if (200..<300).contains(httpStatus) { return .accepted }
        if httpStatus == 401 || httpStatus == 403 { return .rejected }
        return .unreachable
    }
}
