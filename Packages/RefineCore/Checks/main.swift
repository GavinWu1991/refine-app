import Foundation
import RefineCore

@main
enum RefineCoreChecks {
    static func main() {
        identicalTextIsAllEqual()
        emptyDiffProducesNoChanges()
        protectedTokensStayWhole()
        applyingDifferenceRebuildsPolishedTokens()
        emptyKnowledgeArrayIsSuccess()
        invalidKnowledgeItemsFailValidation()
        openAIDeltaAndDone()
        capturePreviewKeepsShortText()
        capturePreviewTruncatesLongText()
        blankCaptureBecomesDraft()
        shortcutPolicyAcceptsCommandOrControl()
        shortcutPolicyRejectsOptionOnly()
        keyMaskHidesLongSecrets()
        keyMaskHidesShortSecrets()
        connectivityClassifiesHTTPStatus()
        print("RefineCore checks passed")
    }
}

private func expect(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL \(message)\n", stderr)
        exit(1)
    }
}

private func identicalTextIsAllEqual() {
    let diff = WordDiffEngine.diff(original: "hello world", polished: "hello world")
    expect(diff.changes == [.equal("hello"), .equal(" "), .equal("world")], "identical diff")
}

private func emptyDiffProducesNoChanges() {
    expect(WordDiffEngine.diff(original: "", polished: "").changes.isEmpty, "empty diff")
}

private func protectedTokensStayWhole() {
    let tokens = WordDiffEngine.tokenize("use user_id in PROJ-123 and !482")
    expect(tokens.contains("user_id"), "snake_case token")
    expect(tokens.contains("PROJ-123"), "jira token")
    expect(tokens.contains("!482"), "merge request token")
}

private func applyingDifferenceRebuildsPolishedTokens() {
    let original = "hello world"
    let polished = "hello there"
    let originalTokens = WordDiffEngine.tokenize(original)
    let polishedTokens = WordDiffEngine.tokenize(polished)
    let difference = polishedTokens.difference(from: originalTokens).inferringMoves()
    expect(originalTokens.applying(difference) == polishedTokens, "collection difference applies")
    let rendered = WordDiffEngine.diff(original: original, polished: polished)
        .changes
        .filter {
            switch $0 {
            case .delete: false
            default: true
            }
        }
        .map(\.text)
        .joined()
    expect(rendered == polished, "rendered polished text")
}

private func emptyKnowledgeArrayIsSuccess() {
    let json = Data(#"{"schema_version":"1","knowledge_points":[]}"#.utf8)
    do {
        let points = try SlowLoopValidator.validate(jsonData: json)
        expect(points.isEmpty, "empty knowledge list")
    } catch {
        expect(false, "empty knowledge list threw \(error)")
    }
}

private func invalidKnowledgeItemsFailValidation() {
    let json = Data(#"{"schema_version":"1","knowledge_points":[{"kind":"nope","title":"","source_span":"","preferred_text":"","rationale":"","confidence":2}]}"#.utf8)
    do {
        _ = try SlowLoopValidator.validate(jsonData: json)
        expect(false, "invalid items should fail")
    } catch let error as SlowLoopValidationError {
        expect(error == .emptyAfterFilter, "expected emptyAfterFilter")
    } catch {
        expect(false, "unexpected error \(error)")
    }
}

private func capturePreviewKeepsShortText() {
    let selection = CapturePresentation.make(
        rawText: "hello",
        route: .direct,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(selection.text == "hello", "short text kept")
    expect(!selection.isPartialPreview && !selection.isDraft && selection.route == .direct, "short text is complete")
}

private func capturePreviewTruncatesLongText() {
    let selection = CapturePresentation.make(
        rawText: String(repeating: "a", count: 20_001),
        route: .clipboard,
        bundleIdentifier: nil,
        appName: nil,
        frame: nil
    )
    expect(selection.isPartialPreview, "long text is partial")
    expect(selection.text.count == CapturePresentation.previewLength, "preview length")
    expect(selection.route == .clipboard && !selection.isDraft, "partial keeps route")
}

private func blankCaptureBecomesDraft() {
    let selection = CapturePresentation.make(
        rawText: " \n\t",
        route: .direct,
        bundleIdentifier: "com.example",
        appName: "Example",
        frame: nil
    )
    expect(selection.isDraft && selection.route == .unavailable && selection.text.isEmpty, "blank is draft")
    expect(!selection.isPartialPreview, "blank is not partial")
}

private func shortcutPolicyAcceptsCommandOrControl() {
    expect(
        GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: true, hasControl: false),
        "command shortcut"
    )
    expect(
        GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: false, hasControl: true),
        "control shortcut"
    )
}

private func shortcutPolicyRejectsOptionOnly() {
    expect(
        !GlobalShortcutPolicy.allows(hasPrimaryKey: true, hasCommand: false, hasControl: false),
        "option or shift-option"
    )
    expect(
        !GlobalShortcutPolicy.allows(hasPrimaryKey: false, hasCommand: true, hasControl: false),
        "modifiers without a key"
    )
}

private func keyMaskHidesLongSecrets() {
    let masked = KeyMask.display("sk-12345678")
    expect(masked.hasSuffix("5678"), "long key suffix")
    expect(masked.count == 11, "long key length")
    expect(!masked.contains("sk-"), "long key prefix hidden")
}

private func keyMaskHidesShortSecrets() {
    let masked = KeyMask.display("short")
    expect(masked == "•••••", "short key dots")
    expect(!masked.contains("s") && !masked.contains("h"), "short key has no original characters")
}

private func connectivityClassifiesHTTPStatus() {
    expect(ConnectivityStatus.classify(httpStatus: 200) == .accepted, "200 accepted")
    expect(ConnectivityStatus.classify(httpStatus: 204) == .accepted, "204 accepted")
    expect(ConnectivityStatus.classify(httpStatus: 401) == .rejected, "401 rejected")
    expect(ConnectivityStatus.classify(httpStatus: 403) == .rejected, "403 rejected")
    expect(ConnectivityStatus.classify(httpStatus: nil) == .unreachable, "timeout unreachable")
    expect(ConnectivityStatus.classify(httpStatus: 404) == .unreachable, "404 unreachable")
}

private func openAIDeltaAndDone() {
    let line = #"data: {"choices":[{"index":0,"delta":{"content":"Hi"},"finish_reason":null}]}"#
    expect(OpenAISSE.consume(line) == .delta("Hi"), "openai delta")
    expect(OpenAISSE.consume("data: [DONE]") == .done, "openai done")
}
