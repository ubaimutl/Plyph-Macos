import AppKit
import Foundation
import SwiftUI

struct DiffPart: Equatable {
    enum Kind: String, Equatable {
        case equal
        case added
        case removed
    }

    let kind: Kind
    var text: String

    init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

enum DiffEngine {
    private static let maxMatrixCells = 1_000_000

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value == 0x5F { // '_'
            return true
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter,
             .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }

    private static func isWhitespaceScalar(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    static func tokenize(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let scalars = Array(text.unicodeScalars)
        var result: [String] = []
        result.reserveCapacity(scalars.count / 4)

        var i = 0
        while i < scalars.count {
            if isWordScalar(scalars[i]) {
                let start = i
                while i < scalars.count && isWordScalar(scalars[i]) {
                    i += 1
                }
                result.append(String(String.UnicodeScalarView(scalars[start..<i])))
            } else if isWhitespaceScalar(scalars[i]) {
                let start = i
                while i < scalars.count && isWhitespaceScalar(scalars[i]) {
                    i += 1
                }
                result.append(String(String.UnicodeScalarView(scalars[start..<i])))
            } else {
                result.append(String(scalars[i]))
                i += 1
            }
        }
        return result
    }

    static func diffText(original: String, result: String) -> [DiffPart] {
        let before = tokenize(original)
        let after = tokenize(result)

        var start = 0
        while start < before.count && start < after.count && before[start] == after[start] {
            start += 1
        }

        var endBefore = before.count
        var endAfter = after.count
        while endBefore > start && endAfter > start && before[endBefore - 1] == after[endAfter - 1] {
            endBefore -= 1
            endAfter -= 1
        }

        var parts: [DiffPart] = []
        func append(_ kind: DiffPart.Kind, _ text: String) {
            guard !text.isEmpty else { return }
            if let last = parts.last, last.kind == kind {
                parts[parts.count - 1].text += text
            } else {
                parts.append(DiffPart(kind, text))
            }
        }

        if start > 0 {
            append(.equal, before[0..<start].joined())
        }

        let rows = endBefore - start
        let columns = endAfter - start

        if (rows + 1) * (columns + 1) > maxMatrixCells {
            if rows > 0 {
                append(.removed, before[start..<endBefore].joined())
            }
            if columns > 0 {
                append(.added, after[start..<endAfter].joined())
            }
        } else if rows > 0 || columns > 0 {
            let rowWidth = columns + 1
            var lengths = [UInt32](repeating: 0, count: (rows + 1) * rowWidth)
            if rows > 0 && columns > 0 {
                for r in stride(from: rows - 1, through: 0, by: -1) {
                    for c in stride(from: columns - 1, through: 0, by: -1) {
                        if before[start + r] == after[start + c] {
                            lengths[r * rowWidth + c] = lengths[(r + 1) * rowWidth + (c + 1)] + 1
                        } else {
                            let down = lengths[(r + 1) * rowWidth + c]
                            let right = lengths[r * rowWidth + (c + 1)]
                            lengths[r * rowWidth + c] = max(down, right)
                        }
                    }
                }
            }

            var i = 0
            var j = 0
            while i < rows || j < columns {
                if i < rows && j < columns && before[start + i] == after[start + j] {
                    append(.equal, before[start + i])
                    i += 1
                    j += 1
                } else if i < rows && (j == columns || lengths[(i + 1) * rowWidth + j] >= lengths[i * rowWidth + (j + 1)]) {
                    append(.removed, before[start + i])
                    i += 1
                } else {
                    append(.added, after[start + j])
                    j += 1
                }
            }
        }

        if endBefore < before.count {
            append(.equal, before[endBefore...].joined())
        }

        return parts
    }

    static func attributedDiff(original: String, result: String, fontSize: CGFloat = 13.5) -> AttributedString {
        let parts = diffText(original: original, result: result)
        var output = AttributedString()

        for part in parts {
            var segment = AttributedString(part.text)
            switch part.kind {
            case .equal:
                segment.font = .system(size: fontSize, weight: .regular)
                segment.foregroundColor = .primary
            case .added:
                segment.font = .system(size: fontSize, weight: .semibold)
                segment.foregroundColor = Color(nsColor: .systemGreen)
                segment.backgroundColor = Color(nsColor: .systemGreen).opacity(0.16)
                segment.underlineStyle = .single
            case .removed:
                segment.font = .system(size: fontSize, weight: .regular)
                segment.foregroundColor = Color(nsColor: .systemRed)
                segment.backgroundColor = Color(nsColor: .systemRed).opacity(0.14)
                segment.strikethroughStyle = .single
            }
            output.append(segment)
        }
        return output
    }
}
