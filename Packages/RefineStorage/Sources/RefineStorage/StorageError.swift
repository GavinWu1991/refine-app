import Foundation

public enum StorageError: Error, Sendable, Equatable {
    case forbiddenLocation(String)
    case walRequired(String)
}
