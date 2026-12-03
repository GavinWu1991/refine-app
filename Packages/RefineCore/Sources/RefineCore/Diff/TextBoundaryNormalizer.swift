import Foundation

/// Pure character normalization helpers shared by word diffing and AX writeback readback checks.
public enum TextBoundaryNormalizer {
    private static let zeroWidthScalars: Set<Unicode.Scalar> = [
        "\u{200B}",
        "\u{200C}",
        "\u{200D}",
        "\u{FEFF}",
    ]

    /// Normalizes invisible spacing differences for diffing: NBSP becomes ASCII space and
    /// zero-width characters are removed so rich-text editors do not cause ghost diffs.
    public static func normalizeForDiff(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if zeroWidthScalars.contains(scalar) {
                continue
            }
            if scalar == "\u{00A0}" {
                scalars.append(" ")
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Normalizes typography and line endings for writeback readback verification:
    /// CRLF/CR -> LF, NBSP -> space, smart quotes -> straight quotes, and strips zero-width chars.
    public static func normalizeForReadback(_ text: String) -> String {
        let lineNormalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(lineNormalized.unicodeScalars.count)
        for scalar in lineNormalized.unicodeScalars {
            if zeroWidthScalars.contains(scalar) {
                continue
            }
            switch scalar {
            case "\u{00A0}":
                scalars.append(" ")
            case "\u{2018}", "\u{2019}":
                scalars.append("'")
            case "\u{201C}", "\u{201D}":
                scalars.append("\"")
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
