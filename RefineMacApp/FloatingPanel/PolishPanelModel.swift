import Foundation
import RefineCore
import RefineMacSystem

enum PolishPhase: Equatable {
    case idle
    case streaming
    case ready
    case failed(String)
}

@MainActor
@Observable
final class PolishPanelModel {
    var sourceText = ""
    var polishedText = ""
    var tone: TonePreset = .technical
    var provider: ModelProvider = .openai
    private(set) var phase: PolishPhase = .idle
    private(set) var diff = WordDiff(changes: [])
    private(set) var message: String?
    private(set) var appName: String?
    private(set) var isDraft = true
    private(set) var isPartialPreview = false
    private(set) var accessibilityTrusted = AccessibilityPermission.isTrusted()

    private let records: any PolishRecordRepository
    private let credentials: any ModelCredentialProviding
    private let replacer: any TextReplacing
    private let copyText: @MainActor (String) -> Void
    private let onAdopted: @MainActor (PolishRecord, LLMCredentials) -> Void
    private var polishTask: Task<Void, Never>?
    private var bundleID: String?

    init(
        records: any PolishRecordRepository,
        credentials: any ModelCredentialProviding,
        replacer: any TextReplacing,
        copyText: @escaping @MainActor (String) -> Void,
        onAdopted: @escaping @MainActor (PolishRecord, LLMCredentials) -> Void
    ) {
        self.records = records
        self.credentials = credentials
        self.replacer = replacer
        self.copyText = copyText
        self.onAdopted = onAdopted
    }

    func apply(_ selection: CapturedSelection) {
        cancel()
        sourceText = selection.text
        polishedText = ""
        diff = WordDiff(changes: [])
        appName = selection.appName
        bundleID = selection.bundleIdentifier
        isDraft = selection.isDraft
        isPartialPreview = selection.isPartialPreview
        phase = .idle
        if selection.isPartialPreview {
            message = "选区过长，这里只显示开头，不是全文。"
        } else if selection.isDraft {
            message = "没有选区，可以直接输入草稿。"
        } else {
            message = nil
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        accessibilityTrusted = AccessibilityPermission.isTrusted()
    }

    func polish() {
        polishTask?.cancel()
        if isPartialPreview {
            phase = .failed("选区过长，这里只显示开头，不能当作全文润色。")
            return
        }
        let source = sourceText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            phase = .failed("没有可润色的文本。")
            return
        }
        phase = .streaming
        polishedText = ""
        diff = WordDiff(changes: [])
        message = nil
        let tone = tone
        let provider = provider
        polishTask = Task { [weak self, credentials] in
            guard let self else { return }
            do {
                guard let ready = try credentials.credentials(for: provider) else {
                    self.phase = .failed("还没有保存这个提供商的 API Key。")
                    return
                }
                let client: any PolishStreaming = switch provider {
                case .openai: OpenAICompatibleClient()
                case .anthropic: AnthropicClient()
                }
                let request = PolishRequest(
                    sourceText: source,
                    tone: tone,
                    targetLocale: nil,
                    credentials: ready
                )
                var assembled = ""
                for try await delta in client.stream(request) {
                    try Task.checkCancellation()
                    assembled += delta
                    self.polishedText = assembled
                }
                guard !Task.isCancelled else { return }
                self.diff = WordDiffEngine.diff(original: source, polished: assembled)
                self.phase = .ready
                self.warnIfProtectedSpansMissing(source: source, polished: assembled)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(userMessage(for: error))
            }
        }
    }

    func cancel() {
        polishTask?.cancel()
        polishTask = nil
        if phase == .streaming {
            phase = .idle
            message = "已取消，没有写回。"
        }
    }

    func adopt(replacing: Bool) {
        let text = polishedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            phase = .failed("还没有可采纳的润色结果。")
            return
        }
        polishTask?.cancel()
        let source = sourceText
        let tone = tone
        let provider = provider
        let bundleID = bundleID
        let appName = appName
        Task { [weak self, records, credentials, replacer, copyText, onAdopted] in
            guard let self else { return }
            if replacing {
                let outcome = await replacer.replaceSelection(with: text)
                if case .failed(let message) = outcome {
                    self.message = "\(message) 可以改用复制。"
                    return
                }
            } else {
                copyText(text)
            }
            do {
                guard let ready = try credentials.credentials(for: provider) else {
                    self.phase = .failed("还没有保存这个提供商的 API Key。")
                    return
                }
                let draft = PolishRecord.pendingDraft(
                    sourceText: source,
                    polishedText: text,
                    tone: tone,
                    targetLocale: nil,
                    provider: provider,
                    model: ready.model,
                    sourceAppBundleID: bundleID,
                    sourceAppName: appName
                )
                let adopted = try await AdoptPolish(records: records).execute(draft)
                self.phase = .ready
                self.message = replacing ? "已替换并保存。" : "已复制并保存。"
                onAdopted(adopted, ready)
            } catch is CancellationError {
                return
            } catch {
                self.phase = .failed(userMessage(for: error))
            }
        }
    }

    private func warnIfProtectedSpansMissing(source: String, polished: String) {
        let protected = WordDiffEngine.tokenize(source).filter { token in
            token.contains("_") || token.contains("`") || token.contains("-") && token.first?.isUppercase == true
        }
        let missing = protected.contains { !polished.contains($0) }
        if missing {
            message = "有标识符或单号没有原样保留。"
        }
    }
}
