import AVFoundation
import Foundation
import RefineCore

@MainActor
public final class OfflineSpeechSynthesizer: OfflineSpeechSynthesizing {
    private let synthesizer = AVSpeechSynthesizer()

    public init() {}

    public func speak(text: String, accent: OfflineSpeechAccent, slowMode: Bool) async -> OfflineSpeechResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .emptyText }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: trimmed)
        let preferredVoice = AVSpeechSynthesisVoice(language: accent.rawValue)
        var usedFallback = false
        if let preferredVoice {
            utterance.voice = preferredVoice
        } else if let fallback = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.language.hasPrefix("en") }) {
            utterance.voice = fallback
            usedFallback = true
        } else {
            return .voiceUnavailable
        }

        utterance.rate = slowMode
            ? AVSpeechUtteranceDefaultSpeechRate * 0.8
            : AVSpeechUtteranceDefaultSpeechRate

        synthesizer.speak(utterance)
        return .started(usedFallbackVoice: usedFallback)
    }

    nonisolated public func stop() {
        Task { @MainActor in
            if synthesizer.isSpeaking {
                synthesizer.stopSpeaking(at: .immediate)
            }
        }
    }
}
