import Foundation

public protocol ReadWriteDiagnosisRepository: Sendable {
    func fetchReadWriteDiagnosisInputs() async throws -> ReadWriteDiagnosisInputs
}
