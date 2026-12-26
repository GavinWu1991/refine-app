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
    urlAndMetadataRedactionAndHistoryGuard()
    urlMetadataBoundariesAndBackwardCompat()
    entropyAndFourLayerMergePrecedence()
    performanceBenchmarkUnder50ms()
    displayModesMarksAndReadingMask()
    tolerantPlaceholderRestorationAndZeroLeakage()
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
    expect(c1.text == "Key is ", "buffer holds incomplete placeholder prefix")
    expect(!c1.text.contains("{{"), "no half-formed placeholder leaked")
    expect(c1.markUTF16Ranges.isEmpty, "held placeholder has no alias mark")

    let c2 = buffer.append("API_KEY_1}} and {normal}!")
    let expectedMask = result.map.entries["{{SECRET_API_KEY_1}}"]!.maskedDisplay
    expect(c2.text == "\(expectedMask) and {normal}!", "completed placeholder replaced with mask and normal braces preserved")
    expect(c2.markUTF16Ranges.isEmpty, "masked mode has no alias marks")
    expect(buffer.finish().text.isEmpty, "nothing left to flush")

    var originalBuffer = RedactionStreamDisplayBuffer(map: result.map, mode: .original)
    let held = originalBuffer.append("Key is {{SECRET_")
    expect(held.markUTF16Ranges.isEmpty && !held.text.contains(apiKey), "original mode holds an incomplete placeholder")
    let done = originalBuffer.append("API_KEY_1}}!")
    expect(done.text.contains(apiKey), "original mode emits the restored key")
    expect(done.markUTF16Ranges.count == 1, "original mode marks the restored key")
    let mark = done.markUTF16Ranges[0]
    let utf16 = done.text.utf16
    let start = utf16.index(utf16.startIndex, offsetBy: mark.lowerBound)
    let end = utf16.index(utf16.startIndex, offsetBy: mark.upperBound)
    expect(String(decoding: utf16[start..<end], as: UTF16.self) == apiKey, "mark covers the original key")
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

private func urlAndMetadataRedactionAndHistoryGuard() {
    let engine = RedactionEngine()
    let presigned = "https://s3.example.com/bucket/report.pdf?X-Amz-Signature=deadbeef&token=secret123"
    let credURL = "https://alice:hunter2@intranet.corp.local/ticket/42"
    let plainURL = "https://example.com/docs/guide"
    let idnURL = "https://例子.测试/路径"
    let mailto = "mailto:support@example.com?subject=Help"
    let fileURL = "file:///Users/alice/Desktop/secret.txt"
    let posixPath = "/Users/alice/Documents/q4-plan.md"
    let uncPath = #"\\fileserver\shared\roadmap.xlsx"#

    let draft = """
    Download \(presigned) or visit \(credURL).
    Docs: \(plainURL), IDN: \(idnURL), contact \(mailto).
    Local: \(fileURL), \(posixPath), and \(uncPath).
    """

    let result = engine.redact(draft, preferences: .default)
    expect(result.hasRedactions, "url & path metadata redacted")
    expect(!result.redactedText.contains("deadbeef"), "presigned sig hidden")
    expect(!result.redactedText.contains("secret123"), "token param hidden")
    expect(!result.redactedText.contains("hunter2"), "userinfo password hidden")
    expect(!result.redactedText.contains("intranet.corp.local"), "internal host hidden")
    expect(!result.redactedText.contains("example.com"), "plain URL host hidden")
    expect(!result.redactedText.contains("例子.测试"), "IDN host hidden")
    expect(!result.redactedText.contains("support@example.com"), "mailto hidden")
    expect(!result.redactedText.contains("q4-plan.md"), "posix path hidden")
    expect(!result.redactedText.contains("fileserver"), "UNC path hidden")

    let masked = engine.maskedDisplayText(from: result.redactedText, using: result.map)
    expect(masked.contains("[高危链接 #"), "high-risk URL uses high-risk mask")
    expect(masked.contains("[链接 #"), "ordinary URL uses link mask")
    expect(masked.contains("[路径 #"), "file path uses path mask")
    expect(!masked.contains("example.com") && !masked.contains("fileserver"), "mask exposes zero host or path")

    // Atomic protected span in lexer & word diff
    if let firstPlaceholder = result.matches.first?.placeholder {
        let spans = ProtectedSpanLexer.spans(in: result.redactedText)
        expect(spans.contains(where: { $0.kind == .redactionPlaceholder && $0.text == firstPlaceholder }), "URL placeholder is atomic protected span")
        expect(WordDiffEngine.tokenize(result.redactedText).contains(firstPlaceholder), "WordDiffEngine keeps URL placeholder whole")
    }

    // Verbatim restore
    let restored = engine.restore(result.redactedText, using: result.map)
    expect(restored == .restored(draft), "all URLs and paths restore verbatim")

    // Missing placeholder warning
    let broken = engine.restore("Download broken link.", using: result.map)
    if case .incompletePlaceholders(let missing, _) = broken {
        expect(!missing.isEmpty, "missing URL placeholder rejected")
    } else {
        expect(false, "dropped URL placeholder must fail restore")
    }

    // Default historySafeText masks both high-risk and ordinary URLs/paths
    let defaultHistory = engine.historySafeText(from: result.redactedText, using: result.map, preferences: .default)
    expect(!defaultHistory.contains("secret123") && !defaultHistory.contains("hunter2"), "default history masks high-risk URLs")
    expect(!defaultHistory.contains(plainURL) && !defaultHistory.contains(posixPath), "default history masks ordinary URLs and paths")

    // With allowPlainURLInHistory = true: ordinary URLs/paths allowed, high-risk still forced masked
    var plainHistoryPrefs = RedactionPreferences.default
    plainHistoryPrefs.allowPlainURLInHistory = true
    let plainHistory = engine.historySafeText(from: result.redactedText, using: result.map, preferences: plainHistoryPrefs)
    expect(plainHistory.contains(plainURL) && plainHistory.contains(posixPath), "allowPlainURLInHistory restores ordinary URL and path")
    expect(!plainHistory.contains("secret123") && !plainHistory.contains("hunter2"), "high-risk URLs stay forced masked even when allowPlainURLInHistory is true")

    // With enableURLAndPaths = false: ordinary URLs pass outbound, high-risk URLs still masked by maskHighRiskForHistory
    var noURLPrefs = RedactionPreferences.default
    noURLPrefs.enableURLAndPaths = false
    let noURLResult = engine.redact("Visit \(plainURL) and \(credURL)", preferences: noURLPrefs)
    expect(noURLResult.redactedText.contains(plainURL), "ordinary URL passes when enableURLAndPaths is false")
    let standaloneHistory = engine.maskHighRiskForHistory("Visit \(plainURL) and \(credURL)")
    expect(standaloneHistory.contains(plainURL) && !standaloneHistory.contains("hunter2"), "maskHighRiskForHistory catches credential URL even when category is off")
}

private func urlMetadataBoundariesAndBackwardCompat() {
    let engine = RedactionEngine()

    // Ordinary prose, versions, bare hostnames must not trigger URL placeholders
    let prose = "Please upgrade to v2.1.0 and test against localhost or api.internal before release."
    let proseResult = engine.redact(prose, preferences: .default)
    expect(!proseResult.hasRedactions, "ordinary prose, version, and bare hostnames produce zero redactions")

    // Trailing punctuation and balanced parentheses
    let wiki = "See (https://en.wikipedia.org/wiki/Swift_(programming_language))."
    let wikiResult = engine.redact(wiki, preferences: .default)
    expect(wikiResult.matches.count == 1, "single URL matched inside parens")
    expect(wikiResult.matches.first.map { String(wiki[$0.sourceRange]) } == "https://en.wikipedia.org/wiki/Swift_(programming_language)", "preserves balanced parens and trims trailing ).")
    expect(engine.restore(wikiResult.redactedText, using: wikiResult.map) == .restored(wiki), "balanced paren URL restores cleanly")

    // Disabled custom internal domain rule excludes matching URL host
    let disabledDomainRule = CustomRedactionRule(
        pattern: "docs.internal.local",
        matchMode: .literal,
        semanticTag: .project,
        isEnabled: false
    )
    let compiled = CompiledCustomRules.compile([disabledDomainRule])
    let excludedResult = engine.redact("Check https://docs.internal.local/guide for details.", preferences: .default, customRules: compiled)
    expect(!excludedResult.hasRedactions, "disabled custom domain literal excludes matching non-high-risk URL")

    // Tier-1 database connectionURI takes precedence without duplicate placeholder
    let dbText = "Connect via postgres://admin:SecretPass1@db.internal:5432/prod"
    let dbResult = engine.redact(dbText, preferences: .default)
    expect(dbResult.matches.count == 1 && dbResult.matches[0].category == .connectionURI, "postgres URI stays single connectionURI placeholder")

    // Legacy RedactionPreferences JSON without new keys decodes cleanly preserving existing toggles
    let legacyJSON = #"{"isEnabled":true,"protectSecretsInHistoryWhenDisabled":true,"enableTier1Secrets":true,"enableIDAndBankCard":false,"enablePhone":false,"emailMode":"redact","enableNetworkIdentifiers":true,"enableCustomLibrary":true,"maskCustomLibraryByDefault":false}"#
    let decoded = try! JSONDecoder().decode(RedactionPreferences.self, from: Data(legacyJSON.utf8))
    expect(decoded.emailMode == .redact && !decoded.enablePhone, "legacy JSON preserves existing fields")
    expect(decoded.enableURLAndPaths == true && decoded.allowPlainURLInHistory == false, "legacy JSON defaults new URL fields safely")
    expect(decoded.enableSystemNER == true && decoded.enableLocalPIIModel == false, "legacy JSON defaults new NER/localModel fields safely")
    expect(decoded.polishTextDisplay == .masked && decoded.historyTextDisplay == .masked, "legacy JSON defaults both display modes to masked")
}

private func displayModesMarksAndReadingMask() {
    let engine = RedactionEngine()
    let apiKey = "sk-proj-1234567890abcdef1234"
    let result = engine.redact("Key is \(apiKey)!", preferences: .default)

    let masked = engine.displayText(from: result.redactedText, using: result.map, mode: .masked)
    expect(masked.text == engine.maskedDisplayText(from: result.redactedText, using: result.map), "masked display matches the existing mask")
    expect(masked.markUTF16Ranges.isEmpty, "masked display has no alias marks")

    let original = engine.displayText(from: result.redactedText, using: result.map, mode: .original)
    expect(original.text.contains(apiKey) && !original.text.contains("{{"), "original display restores the key")
    expect(original.markUTF16Ranges.count == 1, "original display marks the restored key")

    let broken = engine.displayText(from: "Use {{SECRET_API_KEY_1}} and {{NOPE_1}}", using: result.map, mode: .original)
    expect(broken.text.contains(apiKey) && broken.text.contains("{{NOPE_1}}"), "unknown placeholder stays unmarked text")
    expect(broken.markUTF16Ranges.count == 1, "only the known placeholder is marked")

    var shown = RedactionPreferences.default
    shown.polishTextDisplay = .original
    shown.historyTextDisplay = .masked
    expect(shown.historyTextDisplay == .masked && shown.polishTextDisplay == .original, "the two display fields are independent")
    let safeDefault = engine.historySafeText(from: result.redactedText, using: result.map, preferences: .default)
    let safeShown = engine.historySafeText(from: result.redactedText, using: result.map, preferences: shown)
    expect(safeDefault == safeShown, "display fields do not change historySafeText")

    let badJSON = #"{"polishTextDisplay":"nope","historyTextDisplay":"original","isEnabled":false}"#
    let bad = try! JSONDecoder().decode(RedactionPreferences.self, from: Data(badJSON.utf8))
    expect(bad.polishTextDisplay == .masked && bad.historyTextDisplay == .original && bad.isEnabled == false, "unknown display value falls back to masked")

    var emailPrefs = RedactionPreferences.default
    emailPrefs.emailMode = .redact
    emailPrefs.isEnabled = false
    let stored = "Mail ada@example.com about the plan."
    let maskedRead = engine.readingMaskedText(stored, preferences: emailPrefs)
    expect(!maskedRead.contains("ada@example.com"), "reading mask covers a stored email")
    expect(stored.contains("ada@example.com"), "reading mask does not rewrite the input")

    let secretMask = "[API密钥 #1]"
    expect(engine.readingMaskedText(secretMask, preferences: emailPrefs) == secretMask, "reading mask does not invent a secret from a mask")

    let phone = "Call 13900001234 tomorrow."
    var masterOff = RedactionPreferences.default
    masterOff.isEnabled = false
    expect(!engine.readingMaskedText(phone, preferences: masterOff).contains("13900001234"), "reading mask ignores the master switch")
    var phoneOff = masterOff
    phoneOff.enablePhone = false
    expect(engine.readingMaskedText(phone, preferences: phoneOff).contains("13900001234"), "a disabled category stays visible")
}

private func entropyAndFourLayerMergePrecedence() {
    let engine = RedactionEngine()

    // 1. High-entropy random token detected; ordinary prose & camelCase identifiers untouched
    let randomToken = "9xK2mP7qL4vR8wZ3nB6cF1dG5hJ0tY"
    let proseAndToken = "Please check UserProfileServiceManager and internationalization with token \(randomToken) in staging."
    let tokenResult = engine.redact(proseAndToken, preferences: .default)
    expect(tokenResult.matches.count == 1 && tokenResult.matches[0].category == .highEntropyToken, "high-entropy token detected without camelCase or prose false positives")
    expect(!tokenResult.redactedText.contains(randomToken), "high-entropy token hidden")
    expect(tokenResult.redactedText.contains("UserProfileServiceManager") && tokenResult.redactedText.contains("internationalization"), "camelCase and long English words untouched")
    expect(engine.restore(tokenResult.redactedText, using: tokenResult.map) == .restored(proseAndToken), "high-entropy token restores verbatim")

    // 2. Four-layer priority: custom > M1 (email/cred) > M2 (systemNER) > M3 (localModel), plus excluded words guard
    let sample = "Ask Matt at Kingland Systems via matt@kingland.example for acme_secret_99."
    let mattRange = sample.range(of: "Matt")!
    let kinglandRange = sample.range(of: "Kingland Systems")!
    let overlapEmailRange = sample.range(of: "matt@kingland.example")!
    let excludedWordRange = sample.range(of: "acme_secret_99")!

    let externalSpans: [ExternalRedactionSpan] = [
        ExternalRedactionSpan(range: mattRange, category: .personName, source: .systemNER),
        ExternalRedactionSpan(range: kinglandRange, category: .organizationName, source: .systemNER),
        ExternalRedactionSpan(range: overlapEmailRange, category: .personName, source: .systemNER),
        ExternalRedactionSpan(range: excludedWordRange, category: .personName, source: .localModel),
    ]

    let customDisabledRule = CustomRedactionRule(
        pattern: "acme_secret_99",
        matchMode: .literal,
        semanticTag: .project,
        isEnabled: false
    )
    let compiled = CompiledCustomRules.compile([customDisabledRule])

    var prefs = RedactionPreferences.default
    prefs.emailMode = .redact
    prefs.enableLocalPIIModel = true

    let merged = engine.redact(sample, preferences: prefs, customRules: compiled, externalSpans: externalSpans)
    expect(!merged.redactedText.contains("Matt") && !merged.redactedText.contains("Kingland Systems"), "M2 person & org redacted")
    expect(merged.redactedText.contains("{{PII_EMAIL_1}}"), "M1 email beats overlapping M2 personName")
    expect(merged.redactedText.contains("acme_secret_99"), "disabled custom exclusion word blocks M3 re-flagging")

    // History masks personName, organizationName, and highEntropyToken
    let historySafe = engine.historySafeText(from: merged.redactedText, using: merged.map, preferences: prefs)
    expect(!historySafe.contains("Matt") && !historySafe.contains("Kingland Systems"), "historySafeText masks M2 person & org")

    // Turning off enableSystemNER lets M2 names pass while M1 remains active
    var noNER = prefs
    noNER.enableSystemNER = false
    let noNERResult = engine.redact(sample, preferences: noNER, customRules: compiled, externalSpans: externalSpans)
    expect(noNERResult.redactedText.contains("Matt") && noNERResult.redactedText.contains("Kingland Systems"), "enableSystemNER=false passes names")
    expect(!noNERResult.redactedText.contains("matt@kingland.example"), "M1 email stays redacted when M2 is off")
}

private func tolerantPlaceholderRestorationAndZeroLeakage() {
    let engine = RedactionEngine()
    var prefs = RedactionPreferences.default
    prefs.emailMode = .redact
    let apiKey = "sk-proj-1234567890abcdef1234"
    let email = "alice@example.com"
    let source = "Use \(apiKey), mail \(email), and keep {{customVar}}."
    let result = engine.redact(source, preferences: prefs)

    // Deformed placeholders (whitespace, lowercase, hyphen) still restore cleanly while unknown {{customVar}} is untouched.
    let deformed = "Use {{ secret_api_key_1 }}, mail {{ pii email 1 }}, and keep {{customVar}}."
    let restored = engine.restore(deformed, using: result.map)
    expect(restored == .restored(source), "deformed placeholders restore to original without touching {{customVar}}")

    // History sanitization replaces deformed placeholders with zero {{...}} leakage for session entries.
    let history = engine.historySafeText(from: deformed, using: result.map, preferences: prefs)
    expect(!history.contains("{{ secret_api_key_1 }}") && !history.contains("{{ pii email 1 }}"), "historySafeText removes deformed placeholders")
    expect(!history.contains(apiKey) && history.contains("{{customVar}}"), "historySafeText masks high-risk key and keeps {{customVar}}")

    // Partial placeholder loss still sanitizes remaining placeholders in safeRedactedText.
    let partial = "Use {{ secret_api_key_1 }} only."
    if case .incompletePlaceholders(let missing, let safeText) = engine.restore(partial, using: result.map) {
        expect(missing == ["{{PII_EMAIL_1}}"], "missing email placeholder reported")
        expect(!safeText.contains("{{"), "safeRedactedText never leaks internal placeholders")
    } else {
        expect(false, "partial placeholder loss must return .incompletePlaceholders")
    }

    // Streaming display buffer handles deformed placeholders across chunk boundaries.
    var streamBuffer = RedactionStreamDisplayBuffer(map: result.map, mode: .original)
    let part1 = streamBuffer.append("Use {{ secret_")
    let part2 = streamBuffer.append("api_key 1 }}!")
    let combined = part1.text + part2.text + streamBuffer.finish().text
    expect(combined == "Use \(apiKey)!", "stream buffer resolves deformed placeholder")
}
