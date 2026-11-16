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

private func openAIDeltaAndDone() {
    let line = #"data: {"choices":[{"index":0,"delta":{"content":"Hi"},"finish_reason":null}]}"#
    expect(OpenAISSE.consume(line) == .delta("Hi"), "openai delta")
    expect(OpenAISSE.consume("data: [DONE]") == .done, "openai done")
}
