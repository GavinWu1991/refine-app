import Foundation
import RefineCore

/// Unified facade coordinating Mechanism 2 (`SystemNERRecognizer`) and Mechanism 3 (`LocalPIIModelManager`).
public struct OnDevicePIIRecognizer: Sendable {
    private let ner: SystemNERRecognizer
    private let localModel: LocalPIIModelManager

    public init(
        ner: SystemNERRecognizer = SystemNERRecognizer(),
        localModel: LocalPIIModelManager = LocalPIIModelManager()
    ) {
        self.ner = ner
        self.localModel = localModel
    }

    public func detect(in text: String, preferences: RedactionPreferences) -> [ExternalRedactionSpan] {
        guard preferences.isEnabled, !text.isEmpty else { return [] }
        var spans: [ExternalRedactionSpan] = []
        if preferences.enableSystemNER {
            spans.append(contentsOf: ner.detect(in: text))
        }
        if preferences.enableLocalPIIModel {
            spans.append(contentsOf: localModel.detectIfReady(in: text))
        }
        return spans
    }
}
