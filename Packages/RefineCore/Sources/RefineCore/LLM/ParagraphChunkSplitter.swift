import Foundation

public struct ParagraphChunk: Sendable, Equatable {
    public let index: Int
    public let text: String

    public init(index: Int, text: String) {
        self.index = index
        self.text = text
    }
}

public struct ChunkedPolishPlan: Sendable, Equatable {
    public let chunks: [ParagraphChunk]
    public let maxConcurrency: Int

    public init(chunks: [ParagraphChunk], maxConcurrency: Int = 3) {
        self.chunks = chunks
        self.maxConcurrency = max(1, maxConcurrency)
    }
}

/// Splits long multi-paragraph drafts only at safe `\n\n` paragraph boundaries outside fenced code blocks.
public enum ParagraphChunkSplitter {
    public static func plan(
        for sourceText: String,
        allowsSkip: Bool = false,
        minLength: Int = 1_000,
        maxChunks: Int = 4,
        maxConcurrency: Int = 3
    ) -> ChunkedPolishPlan? {
        guard !allowsSkip,
              sourceText.count >= minLength,
              maxChunks >= 2
        else {
            return nil
        }

        let normalized = sourceText.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [String] = []
        var currentLines: [String] = []
        var activeFenceMarker: String?

        func flushCurrentBlock() {
            let block = currentLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !block.isEmpty {
                blocks.append(block)
            }
            currentLines.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let marker = activeFenceMarker {
                currentLines.append(line)
                if trimmed.hasPrefix(marker) {
                    activeFenceMarker = nil
                }
                continue
            }

            if trimmed.hasPrefix("```") {
                activeFenceMarker = "```"
                currentLines.append(line)
                continue
            }
            if trimmed.hasPrefix("~~~") {
                activeFenceMarker = "~~~"
                currentLines.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushCurrentBlock()
            } else {
                currentLines.append(line)
            }
        }
        flushCurrentBlock()

        // Unclosed fenced code block or single paragraph -> fall back to single-stream.
        guard activeFenceMarker == nil, blocks.count >= 2 else {
            return nil
        }

        let merged = mergeBlocks(blocks, maxChunks: maxChunks)
        guard merged.count >= 2 else {
            return nil
        }

        let chunks = merged.enumerated().map { ParagraphChunk(index: $0.offset, text: $0.element) }
        return ChunkedPolishPlan(chunks: chunks, maxConcurrency: maxConcurrency)
    }

    private static func mergeBlocks(_ blocks: [String], maxChunks: Int) -> [String] {
        var result = blocks
        // First merge very short adjacent paragraphs (< 180 chars) to avoid tiny fragments.
        var idx = 0
        while idx < result.count - 1 {
            if result[idx].count < 180 || result[idx + 1].count < 180, result.count > 2 {
                result[idx] = result[idx] + "\n\n" + result[idx + 1]
                result.remove(at: idx + 1)
            } else {
                idx += 1
            }
        }

        // If still above maxChunks, greedily merge the shortest adjacent pair.
        while result.count > maxChunks {
            var bestIndex = 0
            var bestCombinedLength = Int.max
            for i in 0..<(result.count - 1) {
                let combined = result[i].count + result[i + 1].count
                if combined < bestCombinedLength {
                    bestCombinedLength = combined
                    bestIndex = i
                }
            }
            result[bestIndex] = result[bestIndex] + "\n\n" + result[bestIndex + 1]
            result.remove(at: bestIndex + 1)
        }
        return result
    }
}
