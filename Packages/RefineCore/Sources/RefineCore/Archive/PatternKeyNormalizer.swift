import Foundation

public enum PatternKeyNormalizer {
    public static func normalize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }

        var collapsed = ""
        collapsed.reserveCapacity(trimmed.count)
        var lastWasHyphen = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "_" {
                if !lastWasHyphen {
                    collapsed.append("-")
                    lastWasHyphen = true
                }
                continue
            }
            if scalar == "-" {
                if !lastWasHyphen {
                    collapsed.append("-")
                    lastWasHyphen = true
                }
                continue
            }
            collapsed.unicodeScalars.append(scalar)
            lastWasHyphen = false
        }

        while collapsed.hasPrefix("-") {
            collapsed.removeFirst()
        }
        while collapsed.hasSuffix("-") {
            collapsed.removeLast()
        }
        return collapsed
    }
}
