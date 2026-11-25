import Foundation

public protocol SyncEngine: Sendable {
    func start() async
}

public struct NoOpSyncEngine: SyncEngine {
    public init() {}

    public func start() async {}
}
