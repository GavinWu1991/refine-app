import Foundation
import RefineCore

func runRedactionChecks() {
    tier1SecretsAreRedactedAndRestored()
    tier2PIIValidationAndLowFalsePositives()
    placeholderLexerAndWordDiffStayWhole()
    streamDisplayBufferHandlesSplitChunks()
    restoreGuardRejectsMissingOrAlteredPlaceholders()
    historySafeAndDisabledMasterGuard()
    customRulesCompileAndIsolateInvalidRegex()
    ruleValidatorGuardsErrorsWarningsAndReDoS()
    importExportMergeAndExcludeSecrets()
    logDescriptionsNeverExposeSecrets()
    performanceBenchmarkUnder50ms()
}

private func tier1SecretsAreRedactedAndRestored() {
    let engine = RedactionEngine()
    let apiKey = "sk-proj-abc1234567890XYZ987654"
    let githubToken = "ghp_1234567890abcdefghij123456"
    let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    let uri = "postgres://admin:S3cr3tPass@db.internal:5432/prod"
    let draft = """
    Please rotate \(apiKey) and \(githubToken).
    Also check \(uri), token \(jwt), and password=MySuperSecret99!
    Repeated key: \(apiKey).
    """

    let result = engine.redact(draft, preferences: .default)
    expect(result.hasRedactions, "tier1 detects secrets")
    expect(!result.redactedText.contains(apiKey), "redactedText hides apiKey")
    expect(!result.redactedText.contains(githubToken), "redactedText hides githubToken")
    expect(!result.redactedText.contains(jwt), "redactedText hides jwt")
    expect(!result.redactedText.contains("S3cr3tPass"), "redactedText hides URI password")
    expect(!result.redactedText.contains("MySuperSecret99!"), "redactedText hides explicit password")
    expect(result.redactedText.contains("password={{SECRET_PASSWORD_1}}"), "keeps password key name")

    // Same API key reused as same placeholder.
    expect(result.redactedText.components(separatedBy: "{{SECRET_API_KEY_1}}").count == 3, "same apiKey reuses placeholder")

    let outcome = engine.restore(result.redactedText, using: result.map)
    expect(outcome == .restored(draft), "full restore matches original exactly")
}

private func tier2PIIValidationAndLowFalsePositives() {
    let engine = RedactionEngine()
    // Valid ISO 7064 MOD 11-2 ID card (11010519491231002X) and invalid 18-digit number.
    let validID = "11010519491231002X"
    let invalidID = "110105194912310021"
    // Valid Luhn card (4532015112830366) and invalid 16-digit number.
    let validCard = "4532 0151 1283 0366"
    let invalidCard = "4532 0151 1283 0367"
    let phone = "13812345678"
    let email = "alice@example.com"

    let text = "ID \(validID) vs order \(invalidID), card \(validCard) vs ref \(invalidCard), tel \(phone), mail \(email), ip 192.168.1.42."
    let defaultResult = engine.redact(text, preferences: .default)
    expect(!defaultResult.redactedText.contains(validID), "valid ID card redacted")
    expect(defaultResult.redactedText.contains(invalidID), "invalid 18-digit order number NOT redacted")
    expect(!defaultResult.redactedText.contains("4532 0151 1283 0366"), "valid Luhn bank card redacted")
    expect(defaultResult.redactedText.contains(invalidCard), "invalid Luhn number NOT redacted")
    expect(!defaultResult.redactedText.contains(phone), "CN phone redacted")
    expect(defaultResult.redactedText.contains(email), "email preserved in preserveOnly default mode")
    expect(defaultResult.redactedText.contains("192.168.1.42"), "private IP off by default")

    var strictPrefs = RedactionPreferences.default
    strictPrefs.emailMode = .redact
    strictPrefs.enableNetworkIdentifiers = true
    let strictResult = engine.redact(text, preferences: strictPrefs)
    expect(!strictResult.redactedText.contains(email), "email redacted when emailMode == .redact")
    expect(!strictResult.redactedText.contains("192.168.1.42"), "private IP redacted when enabled")
}

private func placeholderLexerAndWordDiffStayWhole() {
    let source = "Use {{SECRET_API_KEY_1}} for auth."
    let spans = ProtectedSpanLexer.spans(in: source)
    expect(spans.count == 1 && spans[0].kind == .redactionPlaceholder && spans[0].text == "{{SECRET_API_KEY_1}}", "placeholder is protected span")
    let tokens = WordDiffEngine.tokenize(source)
    expect(tokens.contains("{{SECRET_API_KEY_1}}"), "WordDiffEngine keeps placeholder whole")
}

private func streamDisplayBufferHandlesSplitChunks() {
    let engine = RedactionEngine()
    let apiKey = "sk-proj-1234567890abcdef1234"
    let result = engine.redact("Key is \(apiKey)!", preferences: .default)
    var buffer = RedactionStreamDisplayBuffer(map: result.map)

    let c1 = buffer.append("Key is {{SECRET_")
    expect(c1 == "Key is ", "buffer holds incomplete placeholder prefix")
    expect(!c1.contains("{{"), "no half-formed placeholder leaked")

    let c2 = buffer.append("API_KEY_1}} and {normal}!")
    let expectedMask = result.map.entries["{{SECRET_API_KEY_1}}"]!.maskedDisplay
    expect(c2 == "\(expectedMask) and {normal}!", "completed placeholder replaced with mask and normal braces preserved")
    expect(buffer.finish().isEmpty, "nothing left to flush")
}

private func restoreGuardRejectsMissingOrAlteredPlaceholders() {
    let engine = RedactionEngine()
    let result = engine.redact("Use sk-proj-1234567890abcdef1234 now.", preferences: .default)
    let dropped = engine.restore("Use the key now.", using: result.map)
    if case .incompletePlaceholders(let missing, _) = dropped {
        expect(missing == ["{{SECRET_API_KEY_1}}"], "missing placeholder reported")
    } else {
        expect(false, "dropped placeholder must fail restore")
    }
}

private func historySafeAndDisabledMasterGuard() {
    let engine = RedactionEngine()
    let secret = "sk-proj-9999888877776666aaaa"
    let phone = "13900001234"
    let text = "Call \(phone) with \(secret)."
    let result = engine.redact(text, preferences: .default)
    let safe = engine.historySafeText(from: result.redactedText, using: result.map)
    expect(!safe.contains(secret), "historySafeText masks high-risk API key")
    expect(safe.contains(phone), "historySafeText restores non-high-risk phone for readability")

    let standaloneSafe = engine.maskHighRiskForHistory("Pass password=TopSecret999 and \(secret)")
    expect(!standaloneSafe.contains("TopSecret999") && !standaloneSafe.contains(secret), "standalone history guard masks secrets")
}

private func customRulesCompileAndIsolateInvalidRegex() {
    let good = CustomRedactionRule(pattern: "Project Apollo", matchMode: .literal, wholeWord: true, semanticTag: .project)
    let cjk = CustomRedactionRule(pattern: "星辰计划", matchMode: .literal, semanticTag: .project)
    let broken = CustomRedactionRule(pattern: "[unclosed", matchMode: .regex, semanticTag: .term)
    let emptyMatch = CustomRedactionRule(pattern: ".*", matchMode: .regex, semanticTag: .term)

    let compiled = CompiledCustomRules.compile([good, cjk, broken, emptyMatch])
    expect(compiled.activeCount == 2, "only 2 valid rules compiled")
    expect(compiled.invalidRuleIDs.contains(broken.id) && compiled.invalidRuleIDs.contains(emptyMatch.id), "broken and empty-match regex isolated")

    let engine = RedactionEngine()
    let text = "Project Apollo 和 星辰计划 正在推进，但 ProjectApolloX 不应命中整词。"
    let res = engine.redact(text, preferences: .default, customRules: compiled)
    expect(res.redactedText.contains("{{CUSTOM_PROJECT_1}}"), "literal English rule matched")
    expect(res.redactedText.contains("{{CUSTOM_PROJECT_2}}"), "CJK substring rule matched")
    expect(res.redactedText.contains("ProjectApolloX"), "wholeWord prevents partial English hit")
}

private func ruleValidatorGuardsErrorsWarningsAndReDoS() {
    let existing = CustomRedactionRule(pattern: "Apollo", matchMode: .literal, caseInsensitive: true, semanticTag: .project)

    let empty = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: "   "), existingRules: [existing])
    expect(!empty.canSave && empty.errors.first?.kind == .emptyPattern, "empty pattern blocked")

    let dup = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: "apollo"), existingRules: [existing])
    expect(dup.duplicateRuleID == existing.id, "case-insensitive duplicate detected")

    let stopword = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: "the"), existingRules: [])
    expect(stopword.canSave && stopword.warnings.contains(where: { $0.kind == .shortOrStopword }), "stopword triggers warning")

    let redos = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: "(a+)+", matchMode: .regex), existingRules: [])
    expect(!redos.canSave && redos.errors.contains(where: { $0.kind == .catastrophicBacktracking }), "ReDoS nested quantifier blocked")

    let emptyRegex = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: "a*", matchMode: .regex), existingRules: [])
    expect(!emptyRegex.canSave && emptyRegex.errors.contains(where: { $0.kind == .emptyMatchRegex }), "empty-match regex blocked")

    let tooLong = RedactionRuleValidator.validate(draft: CustomRedactionRuleDraft(pattern: String(repeating: "a", count: 513), matchMode: .regex), existingRules: [])
    expect(!tooLong.canSave && tooLong.errors.contains(where: { $0.kind == .regexTooLong }), "overlong regex blocked")
}

private func importExportMergeAndExcludeSecrets() {
    let existing = CustomRedactionRule(pattern: "Apollo", semanticTag: .project)
    let secretRule = CustomRedactionRule(pattern: "INTERNAL_MASTER_KEY", semanticTag: .secret)

    let bulk = """
    # comment line
    Apollo
    Mercury
    Mercury
    """
    let preview = RedactionImportExport.parseBulkLines(
        bulk,
        semanticTag: .project,
        caseInsensitive: true,
        wholeWord: true,
        redactInHistory: false,
        existingRules: [existing]
    )
    expect(preview.toInsert.count == 1 && preview.toInsert[0].pattern == "Mercury", "incremental merge inserts only new rule")
    expect(preview.skippedDuplicateCount == 2, "skips existing and in-batch duplicate")

    let json = try! RedactionImportExport.exportJSON([existing, secretRule], excludeSecrets: true)
    let jsonStr = String(data: json, encoding: .utf8)!
    expect(jsonStr.contains("Apollo") && !jsonStr.contains("INTERNAL_MASTER_KEY"), "export excludes SECRET rules when requested")
}

private func logDescriptionsNeverExposeSecrets() {
    let engine = RedactionEngine()
    let secret = "sk-proj-NEVERLOGTHISSECRET12345"
    let result = engine.redact("key: \(secret)", preferences: .default)
    expect(!String(describing: result.map).contains(secret), "SessionRedactionMap description hides secret")
    expect(!String(reflecting: result.map).contains(secret), "SessionRedactionMap debugDescription hides secret")

    let rule = CustomRedactionRule(pattern: "TOP_SECRET_CODENAME", semanticTag: .secret)
    expect(!String(describing: rule).contains("TOP_SECRET_CODENAME"), "CustomRedactionRule description hides pattern")
}

private func performanceBenchmarkUnder50ms() {
    let rules = (0..<200).map { i in
        CustomRedactionRule(pattern: "InternalCodeName\(i)", matchMode: .literal, semanticTag: .project)
    }
    let compiled = CompiledCustomRules.compile(rules)
    let engine = RedactionEngine()
    let paragraph = "Please review InternalCodeName42 with key sk-proj-1234567890abcdef1234 and phone 13812345678. "
    let text = String(repeating: paragraph, count: 22) // ~2,000 chars

    // Warmup
    _ = engine.redact(text, preferences: .default, customRules: compiled)

    let clock = ContinuousClock()
    let elapsed = clock.measure {
        _ = engine.redact(text, preferences: .default, customRules: compiled)
    }
    expect(elapsed < .milliseconds(50), "2000 chars + 200 custom rules redaction took \(elapsed), expected < 50ms")
}
