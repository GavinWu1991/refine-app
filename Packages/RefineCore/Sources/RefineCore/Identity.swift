import Foundation

public enum AppIdentity {
    public static let bundleIdentifier = "com.refine.mac"
    public static let keychainService = "com.refine.mac.apikey"
}

public enum Timestamp {
    public static func string(for date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}
