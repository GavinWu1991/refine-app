import Foundation
import RefineCore

func runBoundaryRepairChecks() {
    urlBalancedBracketsAndTrailingPunctuation()
    mentionAndCJKBoundaryChecks()
    horizontalWhitespaceAndNewlineTokenSeparation()
    nbspAndZeroWidthDiffNormalization()
    losslessAndDifferenceInvariants()
    genuineProtectedSpanMutationStillWarns()
    postPolishBoundaryRepairChecks()
    captureFrameAndChromiumFramingChecks()
    selectionDriftDetectorAndReadbackNormalizationChecks()
}

private func urlBalancedBracketsAndTrailingPunctuation() {
    let samples: [(input: String, expectedURL: String)] = [
        ("See https://example.com/pr/12。", "https://example.com/pr/12"),
        ("Check https://a.com/x, then reply.", "https://a.com/x"),
        ("Read https://en.wikipedia.org/wiki/Foo_(bar) today.", "https://en.wikipedia.org/wiki/Foo_(bar)"),
        ("Link: https://en.wikipedia.org/wiki/Foo_(bar)。", "https://en.wikipedia.org/wiki/Foo_(bar)"),
        ("Info (see https://a.com/x).", "https://a.com/x"),
        ("(https://en.wikipedia.org/wiki/Foo_(bar))", "https://en.wikipedia.org/wiki/Foo_(bar)"),
    ]
    for sample in samples {
        let spans = ProtectedSpanLexer.spans(in: sample.input)
        expect(spans.map(\.text) == [sample.expectedURL], "URL boundary failed for \(sample.input): got \(spans.map(\.text))")
    }

    let missing = ProtectedSpanLexer.missing(
        source: "请看 https://example.com/pr/12。",
        polished: "Please check https://example.com/pr/12!"
    )
    expect(missing.isEmpty, "URL trailing punctuation change must not report missing URL")
}

private func mentionAndCJKBoundaryChecks() {
    let mentionSpans = ProtectedSpanLexer.spans(in: "Ping @alice. And @bob-1:")
    expect(mentionSpans.map(\.text) == ["@alice", "@bob-1"], "mention boundary failed: \(mentionSpans.map(\.text))")

    let cjkBacktick = ProtectedSpanLexer.missing(
        source: "请更新`user_id`字段和PROJ-123。",
        polished: "请同步更新`user_id`字段（对应PROJ-123）！"
    )
    expect(cjkBacktick.isEmpty, "CJK adjacent backtick/Jira should not report missing")

    let cjkSnake = ProtectedSpanLexer.missing(
        source: "更新user_id状态",
        polished: "请更新user_id的状态"
    )
    expect(cjkSnake.isEmpty, "CJK adjacent snake_case should not report missing")
}

private func horizontalWhitespaceAndNewlineTokenSeparation() {
    let text = "line one  \r\n  line two\n\nline three"
    let tokens = ProtectedSpanLexer.tokens(in: text).map { String(text[$0.range]) }
    expect(tokens.contains("  "), "horizontal whitespace kept separate")
    expect(tokens.contains("\r\n"), "CRLF kept as atomic newline token")
    expect(tokens.contains("\n\n"), "double LF kept as newline token")

    let diff = WordDiffEngine.diff(
        original: "first line\n  second old word",
        polished: "first line\n  second new word"
    )
    expect(
        diff.changes.contains(.equal("\n")),
        "editing line 2 should not delete/insert newline token"
    )
    expect(
        diff.changes.contains(.equal("  ")),
        "editing line 2 should not delete/insert leading indent token"
    )
}

private func nbspAndZeroWidthDiffNormalization() {
    let original = "hello\u{00A0}world\u{200B}!"
    let polished = "hello world!"
    let diff = WordDiffEngine.diff(original: original, polished: polished)
    expect(diff.isUnchanged, "NBSP and zero-width chars should normalize to unchanged diff")
}

private func losslessAndDifferenceInvariants() {
    let samples = [
        "See https://en.wikipedia.org/wiki/Foo_(bar)。",
        "  line 1\r\n\tline 2\u{00A0}end\n",
        "更新`user_id`字段，ping @alice. (PROJ-123)",
        "",
    ]
    for sample in samples {
        let rebuilt = ProtectedSpanLexer.tokens(in: sample).map { String(sample[$0.range]) }.joined()
        expect(rebuilt == sample, "lossless token roundtrip failed for \(sample.debugDescription)")
        let selfDiff = WordDiffEngine.diff(original: sample, polished: sample)
        expect(selfDiff.isUnchanged, "self diff must be unchanged")
        expect(selfDiff.changes.map(\.text).joined() == sample, "self diff must reconstruct input")
    }

    let orig = "hello\u{00A0}world"
    let pol = "hello there\u{200B}"
    let normOrigTokens = WordDiffEngine.tokenize(TextBoundaryNormalizer.normalizeForDiff(orig))
    let normPolTokens = WordDiffEngine.tokenize(TextBoundaryNormalizer.normalizeForDiff(pol))
    let difference = normPolTokens.difference(from: normOrigTokens).inferringMoves()
    expect(normOrigTokens.applying(difference) == normPolTokens, "applying(difference) invariant failed")
}

private func genuineProtectedSpanMutationStillWarns() {
    let mutated = ProtectedSpanLexer.missing(source: "Fix PROJ-123 now", polished: "Fix PROJ-124 now")
    expect(mutated.map(\.text) == ["PROJ-123"], "mutated Jira key must still warn")

    let deletedURL = ProtectedSpanLexer.missing(
        source: "See https://example.com/pr/12.",
        polished: "See the PR."
    )
    expect(deletedURL.map(\.text) == ["https://example.com/pr/12"], "deleted URL must still warn")
}

private func postPolishBoundaryRepairChecks() {
    let fenced = PostPolishBoundaryRepair.repair(
        original: "Please review the PR.",
        polished: "```markdown\nPlease review the pull request.\n```\n"
    )
    expect(fenced == "Please review the pull request.", "accidental outer code fence must be stripped")

    let originalFenced = PostPolishBoundaryRepair.repair(
        original: "```\nlet x = 1\n```",
        polished: "```\nlet x = 2\n```"
    )
    expect(originalFenced == "```\nlet x = 2\n```", "original code fence must be preserved")

    let doubleQuoted = PostPolishBoundaryRepair.repair(
        original: "I will send it today.",
        polished: "\"I will send it today.\""
    )
    expect(doubleQuoted == "I will send it today.", "accidental outer double quotes must be stripped")

    let smartQuoted = PostPolishBoundaryRepair.repair(
        original: "今天发给你。",
        polished: "“今天发给你。”"
    )
    expect(smartQuoted == "今天发给你。", "accidental outer smart quotes must be stripped")

    let originalQuoted = PostPolishBoundaryRepair.repair(
        original: "\"Hello world\"",
        polished: "\"Hello, world!\""
    )
    expect(originalQuoted == "\"Hello, world!\"", "original outer quotes must be preserved")

    let twoQuotes = PostPolishBoundaryRepair.repair(
        original: "Compare a and b.",
        polished: "\"a\" and \"b\""
    )
    expect(twoQuotes == "\"a\" and \"b\"", "non-outer separate quotes must not be stripped")

    let twoSmartQuotes = PostPolishBoundaryRepair.repair(
        original: "对比甲和乙。",
        polished: "“甲” 和 “乙”"
    )
    expect(twoSmartQuotes == "“甲” 和 “乙”", "separate smart quotes must not be stripped")

    let emptyGuard = PostPolishBoundaryRepair.repair(original: "hi", polished: "\"\"")
    expect(emptyGuard == "\"\"", "empty after strip must fall back safely")
}

private func captureFrameAndChromiumFramingChecks() {
    let crlfFrame = ReplacementPlan.framed(
        original: "  first line\r\n  second line\r\n",
        polished: "First line\nSecond line\n\n"
    )
    expect(crlfFrame == "  First line\r\n  Second line\r\n", "CRLF and uniform indent must be restored")

    let chromiumParagraph = ReplacementPlan.framed(
        original: "This is a paragraph.\n",
        polished: "This is a polished paragraph.",
        bundleIdentifier: "com.google.Chrome"
    )
    expect(chromiumParagraph == "This is a polished paragraph.\n", "Chromium triple-click single trailing newline must be kept")
}

private func selectionDriftDetectorAndReadbackNormalizationChecks() {
    let captured = SelectionAnchorSnapshot(
        selectedText: "hello world",
        selectedRangeLocation: 10,
        selectedRangeLength: 11,
        surroundingPrefix: "prefix ",
        surroundingSuffix: " suffix",
        valueUTF16Length: 40
    )

    let identical = SelectionAnchorSnapshot(
        selectedText: "hello\u{00A0}world\u{200B}",
        selectedRangeLocation: 10,
        selectedRangeLength: 11,
        surroundingPrefix: "prefix ",
        surroundingSuffix: " suffix",
        valueUTF16Length: 40
    )
    expect(SelectionDriftDetector.detect(captured: captured, current: identical) == .unchanged, "normalized match is unchanged")

    let rangeMoved = SelectionAnchorSnapshot(
        selectedText: "hello world",
        selectedRangeLocation: 15,
        selectedRangeLength: 11,
        surroundingPrefix: "prefix ",
        surroundingSuffix: " suffix",
        valueUTF16Length: 40
    )
    expect(SelectionDriftDetector.detect(captured: captured, current: rangeMoved) == .drifted, "moved range must drift")

    let clearedSelection = SelectionAnchorSnapshot(selectedText: "")
    expect(
        SelectionDriftDetector.detect(captured: captured, current: clearedSelection, currentSelectedTextReadable: true) == .drifted,
        "cleared selection must drift"
    )

    let lengthChanged = SelectionAnchorSnapshot(
        selectedText: "",
        valueUTF16Length: 52
    )
    expect(
        SelectionDriftDetector.detect(
            captured: SelectionAnchorSnapshot(selectedText: "", valueUTF16Length: 40),
            current: lengthChanged,
            currentSelectedTextReadable: false
        ) == .drifted,
        "document length change must drift"
    )

    let unreadable = SelectionDriftDetector.detect(
        captured: SelectionAnchorSnapshot(selectedText: ""),
        current: SelectionAnchorSnapshot(selectedText: ""),
        currentSelectedTextReadable: false
    )
    expect(unreadable == .indeterminate, "missing AX metadata is indeterminate")

    let readbackA = TextBoundaryNormalizer.normalizeForReadback("“It’s\u{00A0}fine\u{200B}”\r\n")
    let readbackB = TextBoundaryNormalizer.normalizeForReadback("\"It's fine\"\n")
    expect(readbackA == readbackB, "readback normalizer unifies smart quotes, NBSP, CRLF, and zero-width chars")
}
