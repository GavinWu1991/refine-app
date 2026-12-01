import Foundation

public enum EndpointValidationError: Error, Sendable, Equatable {
    case invalidURL
    case missingAPIKey
    case unauthenticatedRemoteRequiresConfirmation
}

public enum EndpointPolicy {
    /// Validates `http` / `https` scheme and non-empty host after trimming whitespace.
    public static func validateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url
        else {
            return nil
        }
        return url
    }

    /// Returns `true` ONLY when `url.host` (lowercased, stripping IPv6 brackets)
    /// is `"127.0.0.1"`, `"localhost"`, or `"::1"`.
    public static func isLoopbackHost(_ url: URL) -> Bool {
        guard let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty
        else {
            return false
        }
        let normalized = rawHost
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .lowercased()
        return normalized == "127.0.0.1" || normalized == "localhost" || normalized == "::1"
    }

    /// Determines whether an empty API key is permitted for the given category, URL, and opt-in flag.
    public static func allowsEmptyAPIKey(
        category: ProviderCategory,
        url: URL,
        allowUnauthenticatedRemote: Bool
    ) -> Bool {
        switch category {
        case .cloud:
            return false
        case .local, .custom:
            return isLoopbackHost(url) || allowUnauthenticatedRemote
        }
    }

    /// Validates endpoint + credential combination before saving or probing.
    public static func validateCredentialsRequirement(
        preset: ProviderPreset,
        url: URL,
        effectiveAPIKey: String?,
        allowUnauthenticatedRemote: Bool
    ) -> EndpointValidationError? {
        let hasKey = effectiveAPIKey
            .map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
        if hasKey {
            return nil
        }
        switch preset.category {
        case .cloud:
            return .missingAPIKey
        case .local, .custom:
            if isLoopbackHost(url) {
                return nil
            }
            return allowUnauthenticatedRemote ? nil : .unauthenticatedRemoteRequiresConfirmation
        }
    }
}
