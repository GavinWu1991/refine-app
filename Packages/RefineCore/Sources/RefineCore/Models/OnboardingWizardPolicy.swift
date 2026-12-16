import Foundation

public enum OnboardingStep: String, Sendable, Codable, Equatable, CaseIterable {
    case accessibility
    case modelSetup
    case ready
}

public struct OnboardingReadiness: Sendable, Equatable {
    public var accessibilityGranted: Bool
    public var modelConfigured: Bool
    public var completedPreviously: Bool

    public var isComplete: Bool {
        accessibilityGranted && modelConfigured
    }

    public init(
        accessibilityGranted: Bool,
        modelConfigured: Bool,
        completedPreviously: Bool
    ) {
        self.accessibilityGranted = accessibilityGranted
        self.modelConfigured = modelConfigured
        self.completedPreviously = completedPreviously
    }
}

public struct OnboardingLaunchDecision: Sendable, Equatable {
    public var shouldAutoPresent: Bool
    public var initialStep: OnboardingStep
    public var shouldMarkCompletedSilently: Bool

    public init(
        shouldAutoPresent: Bool,
        initialStep: OnboardingStep,
        shouldMarkCompletedSilently: Bool
    ) {
        self.shouldAutoPresent = shouldAutoPresent
        self.initialStep = initialStep
        self.shouldMarkCompletedSilently = shouldMarkCompletedSilently
    }
}

public enum OnboardingWizardPolicy {
    public static func evaluateLaunch(_ readiness: OnboardingReadiness) -> OnboardingLaunchDecision {
        if readiness.accessibilityGranted && readiness.modelConfigured {
            return OnboardingLaunchDecision(
                shouldAutoPresent: false,
                initialStep: .ready,
                shouldMarkCompletedSilently: !readiness.completedPreviously
            )
        }

        if !readiness.accessibilityGranted {
            return OnboardingLaunchDecision(
                shouldAutoPresent: true,
                initialStep: .accessibility,
                shouldMarkCompletedSilently: false
            )
        }

        return OnboardingLaunchDecision(
            shouldAutoPresent: true,
            initialStep: .modelSetup,
            shouldMarkCompletedSilently: false
        )
    }
}
