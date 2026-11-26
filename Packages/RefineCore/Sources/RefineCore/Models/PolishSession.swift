import Foundation

/// Where the polished text came from. Decides what adoption means (`replace` vs `copy`).
public enum PolishSessionOrigin: String, Sendable, Equatable {
    case selection
    case draft
}

/// One event from a polish session. `attempt` lets a card drop events from a superseded retry.
public struct PolishSessionEvent: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case started
        case delta(String)
        case finished(truncated: Bool)
        case failed(PolishFailure)
    }

    public var sessionID: UUID
    public var tone: TonePreset
    public var attempt: Int
    public var kind: Kind

    public init(sessionID: UUID, tone: TonePreset, attempt: Int, kind: Kind) {
        self.sessionID = sessionID
        self.tone = tone
        self.attempt = attempt
        self.kind = kind
    }
}

public enum ToneCardStatus: Sendable, Equatable {
    case queued
    case streaming
    case completed
    case failed(PolishFailure)
    case empty
    case cancelled
}

/// One tone's card in a polish session. Only `completed` cards may be adopted.
public struct ToneCard: Sendable, Equatable, Identifiable {
    public var id: TonePreset { tone }
    public let tone: TonePreset
    public private(set) var attempt: Int
    public private(set) var status: ToneCardStatus
    public private(set) var text: String
    public private(set) var truncated: Bool
    /// Written by the panel model only after `completed`; cleared on any other transition.
    public var diff: WordDiff?
    /// Written by the panel model only after `completed`; cleared on any other transition.
    public var missingSpans: [ProtectedSpan]

    public init(tone: TonePreset) {
        self.tone = tone
        self.attempt = 1
        self.status = .queued
        self.text = ""
        self.truncated = false
        self.diff = nil
        self.missingSpans = []
    }

    public var isAdoptable: Bool {
        status == .completed
    }

    /// Applies an event that belongs to this card's current attempt. Returns `false` if the event
    /// was for another tone or an older attempt, or the card is already cancelled.
    @discardableResult
    public mutating func apply(_ event: PolishSessionEvent) -> Bool {
        guard event.tone == tone, event.attempt == attempt, status != .cancelled else { return false }
        switch event.kind {
        case .started:
            if status == .queued { status = .streaming }
        case .delta(let piece):
            status = .streaming
            text += piece
        case .finished(let wasTruncated):
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                status = .empty
                diff = nil
                missingSpans = []
            } else {
                status = .completed
                truncated = wasTruncated
            }
        case .failed(let failure):
            status = .failed(failure)
            diff = nil
            missingSpans = []
        }
        return true
    }

    /// Starts a new attempt for this tone (initial start or a single-card retry). Clears all output.
    public mutating func restart(attempt: Int) {
        self.attempt = attempt
        status = .queued
        text = ""
        truncated = false
        diff = nil
        missingSpans = []
    }

    /// Ends this card's stream as part of a session cancel. Output is discarded from adoption.
    public mutating func cancel() {
        switch status {
        case .queued, .streaming:
            status = .cancelled
            diff = nil
            missingSpans = []
        case .completed, .failed, .empty, .cancelled:
            break
        }
    }
}
