import Foundation

struct RawRedactionCandidate: Sendable {
    let range: Range<String.Index>
    let category: RedactionCategory
    let source: RedactionSource
    let priority: Int
    let isHighRisk: Bool
}

/// Deterministic, offline, Foundation-only built-in detectors for Tier 1 (secrets) and Tier 2 (PII).
enum BuiltInRedactionDetectors {
    private static let tier1Priority = 300
    private static let tier2Priority = 200

    private static let pemPrivateKeyRegex = compile(#"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#)
    private static let apiKeyRegex = compile(#"(?<![A-Za-z0-9_-])(?:sk-ant-[A-Za-z0-9_-]{16,}|sk-(?:proj-|live-|test-)?[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{22,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{12,}|rk_(?:live|test)_[A-Za-z0-9]{16,}|pk_(?:live|test)_[A-Za-z0-9]{16,}|AIza[0-9A-Za-z_-]{35})(?![A-Za-z0-9_-])"#)
    private static let jwtRegex = compile(#"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{6,}\.[A-Za-z0-9_-]{6,}\.[A-Za-z0-9_-]{6,}(?![A-Za-z0-9_-])"#)
    private static let connectionURIRegex = compile(#"(?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|rediss|amqp|amqps|mssql|sqlserver)://[^\s'"`<>]+:[^\s'"`<>@]+@[^\s'"`<>]+"#)
    private static let passwordKVRegex = compile(#"(?i)(?:password|passwd|pwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token|client[_-]?secret|密码|口令)\s*[:=：]\s*["']?([^\s"'`,;)}\]]{4,})["']?"#)

    private static let cnIDCardRegex = compile(#"(?<![0-9])[1-9]\d{5}(?:19|20)\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\d|3[01])\d{3}[\dXx](?![0-9])"#)
    private static let passportRegex = compile(#"(?<![A-Za-z0-9])(?:E|G|P|S|D|PE|DE|SE)[0-9]{7,8}(?![A-Za-z0-9])"#)
    private static let ssnRegex = compile(#"(?<![0-9])(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}(?![0-9])"#)
    private static let bankCardRegex = compile(#"(?<![0-9])(?:\d[ -]?){13,19}(?![0-9])"#)
    private static let cnPhoneRegex = compile(#"(?<![0-9])(?:\+?86[\s-]?)?1[3-9]\d{9}(?![0-9])"#)
    private static let intlPhoneRegex = compile(#"(?<![0-9A-Za-z])\+[1-9]\d{0,2}[\s.-]?\(?\d{2,4}\)?[\s.-]?\d{3,4}[\s.-]?\d{3,4}(?![0-9])"#)
    private static let emailRegex = compile(#"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?![A-Za-z0-9._%+-])"#)
    private static let privateIPv4Regex = compile(#"(?<![0-9.])(?:10\.(?:\d{1,3}\.){2}\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}|127\.(?:\d{1,3}\.){2}\d{1,3})(?![0-9]|\.[0-9])"#)
    private static let ipv6Regex = compile(#"(?<![0-9A-Fa-f:])(?:fe80:|fc[0-9a-fA-F]{2}:|fd[0-9a-fA-F]{2}:|::1\b)[0-9A-Fa-f:]*"#)
    private static let macRegex = compile(#"(?<![0-9A-Fa-f:-])(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:-])"#)

    private static let webURLRegex = compile(#"(?i)\bhttps?://[^\s<>"'`]+"#)
    private static let mailtoRegex = compile(#"(?i)\bmailto:[^\s<>"'`]+"#)
    private static let fileURLRegex = compile(#"(?i)\bfile://[^\s<>"'`]+"#)
    private static let uncPathRegex = compile(#"(?<![A-Za-z0-9\\])\\\\[A-Za-z0-9._-]+\\[A-Za-z0-9._$-]+(?:\\[^\s<>"'`|*?]+)*"#)
    private static let windowsPathRegex = compile(#"(?<![A-Za-z0-9_])[A-Za-z]:\\[^\s<>"'`|*?]+"#)
    private static let posixPathRegex = compile(#"(?<![A-Za-z0-9_./~:-])(?:~/(?:[^\s<>"'`()\[\]{},;:!?]+)|/(?:Users|home|var|tmp|etc|opt|usr|Volumes|Applications|Library|System|private|mnt|srv|root|data|workspace|projects)/[^\s<>"'`()\[\]{},;:!?]+|/(?:[A-Za-z0-9._-]+/){2,}[^\s<>"'`()\[\]{},;:!?]+)"#)
    private static let highEntropyCandidateRegex = compile(#"(?<![A-Za-z0-9+/=_-])[A-Za-z0-9+/=_-]{20,}(?![A-Za-z0-9+/=_-])"#)

    private static let sensitiveQueryKeys: Set<String> = [
        "token", "sig", "signature", "access_key", "access_token",
        "auth_token", "api_key", "apikey", "password", "passwd", "pwd",
        "secret", "auth", "key", "email",
        "x-amz-signature", "x-amz-credential", "x-amz-security-token",
        "x-goog-signature",
    ]

    private static func compile(_ pattern: String) -> NSRegularExpression {
        // Built-in patterns are static compile-time constants verified by RefineCoreChecks.
        try! NSRegularExpression(pattern: pattern, options: [])
    }

    static func detect(
        in text: String,
        preferences: RedactionPreferences,
        highRiskOnly: Bool = false,
        excludedHost: (String) -> Bool = { _ in false }
    ) -> [RawRedactionCandidate] {
        guard !text.isEmpty else { return [] }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var candidates: [RawRedactionCandidate] = []

        if highRiskOnly || preferences.enableTier1Secrets {
            appendMatches(pemPrivateKeyRegex, in: text, nsRange: nsRange, category: .privateKey, priority: tier1Priority + 20, isHighRisk: true, into: &candidates)
            appendMatches(connectionURIRegex, in: text, nsRange: nsRange, category: .connectionURI, priority: tier1Priority + 15, isHighRisk: true, into: &candidates)
            appendMatches(jwtRegex, in: text, nsRange: nsRange, category: .jwt, priority: tier1Priority + 10, isHighRisk: true, into: &candidates)
            appendMatches(apiKeyRegex, in: text, nsRange: nsRange, category: .apiKey, priority: tier1Priority + 10, isHighRisk: true, into: &candidates)

            for match in passwordKVRegex.matches(in: text, options: [], range: nsRange) {
                guard match.numberOfRanges > 1,
                      let valueRange = Range(match.range(at: 1), in: text)
                else { continue }
                let value = String(text[valueRange])
                // Skip if the value is already a placeholder.
                if value.hasPrefix("{{") && value.hasSuffix("}}") { continue }
                candidates.append(RawRedactionCandidate(
                    range: valueRange,
                    category: .password,
                    source: .builtIn,
                    priority: tier1Priority,
                    isHighRisk: true
                ))
            }

            detectHighEntropyTokens(in: text, nsRange: nsRange, into: &candidates)
        }

        if highRiskOnly || preferences.enableIDAndBankCard {
            for match in bankCardRegex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                let trimmed = trimEdgeSeparators(range, in: text)
                let slice = String(text[trimmed])
                if isValidBankCard(slice) {
                    candidates.append(RawRedactionCandidate(
                        range: trimmed,
                        category: .bankCard,
                        source: .builtIn,
                        priority: tier2Priority + 15,
                        isHighRisk: true
                    ))
                }
            }
        }

        if !highRiskOnly && preferences.enableIDAndBankCard {
            for match in cnIDCardRegex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                if isValidChineseIDCard(String(text[range])) {
                    candidates.append(RawRedactionCandidate(
                        range: range,
                        category: .idCard,
                        source: .builtIn,
                        priority: tier2Priority + 10,
                        isHighRisk: false
                    ))
                }
            }
            appendMatches(ssnRegex, in: text, nsRange: nsRange, category: .ssn, priority: tier2Priority + 5, isHighRisk: false, into: &candidates)
            appendMatches(passportRegex, in: text, nsRange: nsRange, category: .passport, priority: tier2Priority, isHighRisk: false, into: &candidates)
        }

        if !highRiskOnly && preferences.enablePhone {
            appendMatches(cnPhoneRegex, in: text, nsRange: nsRange, category: .phone, priority: tier2Priority + 5, isHighRisk: false, into: &candidates)
            appendMatches(intlPhoneRegex, in: text, nsRange: nsRange, category: .phone, priority: tier2Priority, isHighRisk: false, into: &candidates)
        }

        if !highRiskOnly && preferences.emailMode == .redact {
            appendMatches(emailRegex, in: text, nsRange: nsRange, category: .email, priority: tier2Priority, isHighRisk: false, into: &candidates)
        }

        if !highRiskOnly && preferences.enableNetworkIdentifiers {
            for match in privateIPv4Regex.matches(in: text, options: [], range: nsRange) {
                guard let range = Range(match.range, in: text) else { continue }
                if isValidIPv4(String(text[range])) {
                    candidates.append(RawRedactionCandidate(
                        range: range,
                        category: .ipAddress,
                        source: .builtIn,
                        priority: tier2Priority - 10,
                        isHighRisk: false
                    ))
                }
            }
            appendMatches(ipv6Regex, in: text, nsRange: nsRange, category: .ipAddress, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
            appendMatches(macRegex, in: text, nsRange: nsRange, category: .macAddress, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
        }

        if highRiskOnly || preferences.enableURLAndPaths {
            for match in webURLRegex.matches(in: text, options: [], range: nsRange) {
                guard let rawRange = Range(match.range, in: text) else { continue }
                let trimmed = trimTrailingPunctuation(rawRange, in: text)
                guard !trimmed.isEmpty else { continue }
                let urlString = String(text[trimmed])
                let highRisk = isHighRiskURL(urlString)
                if highRiskOnly && !highRisk { continue }
                if !highRisk, let host = extractHost(from: urlString), excludedHost(host) {
                    continue
                }
                candidates.append(RawRedactionCandidate(
                    range: trimmed,
                    category: .url,
                    source: .builtIn,
                    priority: highRisk ? (tier1Priority + 5) : (tier2Priority - 10),
                    isHighRisk: highRisk
                ))
            }
        }

        if !highRiskOnly && preferences.enableURLAndPaths {
            appendTrimmedMatches(mailtoRegex, in: text, nsRange: nsRange, category: .url, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
            appendTrimmedMatches(fileURLRegex, in: text, nsRange: nsRange, category: .url, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
            appendTrimmedMatches(uncPathRegex, in: text, nsRange: nsRange, category: .filePath, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
            appendTrimmedMatches(windowsPathRegex, in: text, nsRange: nsRange, category: .filePath, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
            appendTrimmedMatches(posixPathRegex, in: text, nsRange: nsRange, category: .filePath, priority: tier2Priority - 10, isHighRisk: false, into: &candidates)
        }

        return candidates
    }

    private static func appendTrimmedMatches(
        _ regex: NSRegularExpression,
        in text: String,
        nsRange: NSRange,
        category: RedactionCategory,
        priority: Int,
        isHighRisk: Bool,
        into candidates: inout [RawRedactionCandidate]
    ) {
        for match in regex.matches(in: text, options: [], range: nsRange) {
            guard let rawRange = Range(match.range, in: text) else { continue }
            let trimmed = trimTrailingPunctuation(rawRange, in: text)
            guard !trimmed.isEmpty else { continue }
            candidates.append(RawRedactionCandidate(
                range: trimmed,
                category: category,
                source: .builtIn,
                priority: priority,
                isHighRisk: isHighRisk
            ))
        }
    }

    private static func trimTrailingPunctuation(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var upper = range.upperBound
        let sentencePunctuation: Set<Character> = [".", ",", ";", "!", "?", ":", "。", "，", "；", "！", "？", "、", "’", "”", "'"]
        let bracketPairs: [(close: Character, open: Character)] = [
            (")", "("), ("]", "["), ("}", "{"), ("）", "（"), ("】", "【"), ("》", "《")
        ]

        while upper > range.lowerBound {
            let prev = text.index(before: upper)
            let ch = text[prev]
            if sentencePunctuation.contains(ch) {
                upper = prev
                continue
            }
            if let pair = bracketPairs.first(where: { $0.close == ch }) {
                let slice = text[range.lowerBound..<upper]
                let openCount = slice.filter { $0 == pair.open }.count
                let closeCount = slice.filter { $0 == pair.close }.count
                if closeCount > openCount {
                    upper = prev
                    continue
                }
            }
            break
        }
        return range.lowerBound..<upper
    }

    private static func isHighRiskURL(_ urlString: String) -> Bool {
        if let schemeRange = urlString.range(of: "://") {
            let afterScheme = urlString[schemeRange.upperBound...]
            let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
            let authority = afterScheme[..<authorityEnd]
            if let atIndex = authority.firstIndex(of: "@") {
                let userinfo = authority[..<atIndex]
                if userinfo.contains(":") {
                    return true
                }
            }
        }
        if let qIndex = urlString.firstIndex(of: "?") {
            let afterQuery = urlString[urlString.index(after: qIndex)...]
            let queryEnd = afterQuery.firstIndex(of: "#") ?? afterQuery.endIndex
            let query = afterQuery[..<queryEnd]
            for param in query.split(separator: "&") {
                let key = param.split(separator: "=", maxSplits: 1).first.map { String($0).lowercased() } ?? ""
                if sensitiveQueryKeys.contains(key) {
                    return true
                }
            }
        }
        return false
    }

    private static func extractHost(from urlString: String) -> String? {
        guard let schemeRange = urlString.range(of: "://") else { return nil }
        let afterScheme = urlString[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        var authority = afterScheme[..<authorityEnd]
        if let atIndex = authority.firstIndex(of: "@") {
            authority = authority[authority.index(after: atIndex)...]
        }
        if let colonIndex = authority.firstIndex(of: ":") {
            authority = authority[..<colonIndex]
        }
        let host = String(authority).lowercased()
        return host.isEmpty ? nil : host
    }

    private static func detectHighEntropyTokens(
        in text: String,
        nsRange: NSRange,
        into candidates: inout [RawRedactionCandidate]
    ) {
        for match in highEntropyCandidateRegex.matches(in: text, options: [], range: nsRange) {
            guard let range = Range(match.range, in: text) else { continue }
            let token = String(text[range])
            guard isHighEntropySecretToken(token) else { continue }
            candidates.append(RawRedactionCandidate(
                range: range,
                category: .highEntropyToken,
                source: .builtIn,
                priority: tier1Priority - 5,
                isHighRisk: true
            ))
        }
    }

    static func isHighEntropySecretToken(_ token: String) -> Bool {
        guard token.count >= 20 else { return false }
        if token.hasPrefix("{{") && token.hasSuffix("}}") { return false }

        var hasLower = false
        var hasUpper = false
        var hasDigit = false
        var hasSymbol = false
        for scalar in token.unicodeScalars {
            switch scalar.value {
            case 97...122: hasLower = true
            case 65...90: hasUpper = true
            case 48...57: hasDigit = true
            default: hasSymbol = true
            }
        }
        let classCount = (hasLower ? 1 : 0) + (hasUpper ? 1 : 0) + (hasDigit ? 1 : 0) + (hasSymbol ? 1 : 0)

        // Exclude pure alphabetic / camelCase / PascalCase / snake_case identifiers without digits.
        if !hasDigit && !hasSymbol {
            return false
        }
        if !hasDigit && token.count < 32 {
            return false
        }
        guard classCount >= 3 || (token.count >= 32 && hasDigit && (hasLower || hasUpper)) else {
            return false
        }

        return shannonEntropy(of: token) >= 4.0
    }

    static func shannonEntropy(of string: String) -> Double {
        guard !string.isEmpty else { return 0 }
        var counts: [Character: Int] = [:]
        var total = 0
        for ch in string {
            counts[ch, default: 0] += 1
            total += 1
        }
        let length = Double(total)
        var entropy = 0.0
        for count in counts.values {
            let p = Double(count) / length
            entropy -= p * log2(p)
        }
        return entropy
    }

    private static func appendMatches(
        _ regex: NSRegularExpression,
        in text: String,
        nsRange: NSRange,
        category: RedactionCategory,
        priority: Int,
        isHighRisk: Bool,
        into candidates: inout [RawRedactionCandidate]
    ) {
        for match in regex.matches(in: text, options: [], range: nsRange) {
            guard let range = Range(match.range, in: text) else { continue }
            candidates.append(RawRedactionCandidate(
                range: range,
                category: category,
                source: .builtIn,
                priority: priority,
                isHighRisk: isHighRisk
            ))
        }
    }

    private static func trimEdgeSeparators(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper && (text[lower] == " " || text[lower] == "-") {
            lower = text.index(after: lower)
        }
        while upper > lower {
            let prev = text.index(before: upper)
            if text[prev] == " " || text[prev] == "-" {
                upper = prev
            } else {
                break
            }
        }
        return lower..<upper
    }

    /// ISO 7064:1983 MOD 11-2 checksum for Mainland China 18-digit Resident ID card.
    static func isValidChineseIDCard(_ id: String) -> Bool {
        let chars = Array(id.uppercased())
        guard chars.count == 18 else { return false }
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        let checkChars = Array("10X98765432")
        var sum = 0
        for i in 0..<17 {
            guard let digit = chars[i].wholeNumberValue else { return false }
            sum += digit * weights[i]
        }
        let expected = checkChars[sum % 11]
        return chars[17] == expected
    }

    /// Luhn checksum for 13-19 digit bank card numbers, excluding trivial repeated digits.
    static func isValidBankCard(_ raw: String) -> Bool {
        let digits = raw.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        // Exclude all-identical digit strings like 0000000000000000.
        if Set(digits).count <= 1 { return false }
        var sum = 0
        var shouldDouble = false
        for digit in digits.reversed() {
            var value = digit
            if shouldDouble {
                value *= 2
                if value > 9 { value -= 9 }
            }
            sum += value
            shouldDouble.toggle()
        }
        return sum % 10 == 0
    }

    private static func isValidIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard let value = Int(part), (0...255).contains(value) else { return false }
            return true
        }
    }
}
