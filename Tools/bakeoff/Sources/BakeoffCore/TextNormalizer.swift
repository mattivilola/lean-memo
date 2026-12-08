// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Text normalisation shared by every metric: Unicode NFC, lowercase,
/// punctuation removed, whitespace collapsed.
public enum TextNormalizer {
    /// Returns the normalised text.
    ///
    /// Letters (including å ä ö), digits and combining marks are kept.
    /// An apostrophe is kept only between two letters or digits (`don't`).
    /// Every other character is treated as a separator, so `10.000` becomes
    /// `10 000` and `EU-maiden` becomes `eu maiden`.
    public static func normalize(_ text: String) -> String {
        let scalars = Array(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars)
        var output = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            if isWordCharacter(scalar) {
                output.append(scalar)
            } else if isApostrophe(scalar),
                index > 0, index + 1 < scalars.count,
                isWordCharacter(scalars[index - 1]), isWordCharacter(scalars[index + 1])
            {
                output.append("'")
            } else {
                output.append(" ")
            }
        }
        return String(output).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The words of the normalised text.
    public static func words(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    private static func isWordCharacter(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        return properties.isAlphabetic || properties.numericType != nil
            || properties.generalCategory == .nonspacingMark || properties.generalCategory == .spacingMark
    }

    private static func isApostrophe(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "'" || scalar == "\u{2019}"
    }
}
