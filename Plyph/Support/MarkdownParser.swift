import Foundation
import SwiftUI

struct MarkdownSpan: Equatable {
    let text: String
    let bold: Bool
    let italic: Bool
    let strikethrough: Bool
    let monospace: Bool
    let headingLevel: Int

    init(
        _ text: String,
        bold: Bool = false,
        italic: Bool = false,
        strikethrough: Bool = false,
        monospace: Bool = false,
        headingLevel: Int = 0
    ) {
        self.text = text
        self.bold = bold
        self.italic = italic
        self.strikethrough = strikethrough
        self.monospace = monospace
        self.headingLevel = headingLevel
    }
}

enum MarkdownParser {
    private static let escapableChars = Set("\\`*_{}[]()#+-.!>~")
    private static let emphasisMarkers = ["***", "___", "**", "__", "~~", "*", "_"]

    static func requestsMarkdownOutput(_ instruction: String?) -> Bool {
        guard let instruction else { return false }
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let patterns = [
            #"(?i)\b(markdown|gfm|commonmark)\b"#,
            #"(?i)\b(?:in|as|to|into|use|using|format(?:ted)?\s+(?:as|in))\s+\.?md\b"#,
            #"(?i)\b\.md\b"#,
        ]
        return patterns.contains {
            trimmed.range(of: $0, options: .regularExpression) != nil
        }
    }

    static func containsMarkdownSource(_ text: String) -> Bool {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        if hasExplicitMarkdownConstructs(normalized) {
            return true
        }
        var bulletCount = 0
        for line in normalized.components(separatedBy: "\n") {
            if matchBullet(line) != nil {
                bulletCount += 1
                if bulletCount >= 2 { return true }
            }
        }
        return false
    }

    static func containsMarkdownFormatting(_ text: String) -> Bool {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

        if hasExplicitMarkdownConstructs(normalized) {
            return true
        }
        if normalized.range(of: #"(?<!\*)\*[^*\n]+\*(?!\*)"#, options: .regularExpression) != nil {
            return true
        }
        for line in normalized.components(separatedBy: "\n") {
            if matchBullet(line) != nil {
                return true
            }
        }
        return false
    }

    static func shouldPreferRawMarkdown(
        userInstruction: String?,
        actionPrompt: String?,
        sourceText: String?
    ) -> Bool {
        requestsMarkdownOutput(userInstruction)
            || requestsMarkdownOutput(actionPrompt)
            || containsMarkdownSource(sourceText ?? "")
    }

    private static func hasExplicitMarkdownConstructs(_ normalized: String) -> Bool {
        let lines = normalized.components(separatedBy: "\n")
        for line in lines {
            if matchFenceOpen(line) != nil { return true }
            if matchHeading(line) != nil { return true }
            if isHorizontalRule(line) { return true }
            if line.range(of: #"^\s{0,3}>\s+\S"#, options: .regularExpression) != nil { return true }
            if line.range(of: #"^\s*[-*+]\s+\[[ xX]\]\s+"#, options: .regularExpression) != nil { return true }
            if line.range(of: #"^\s*\|?\s*:?-{3,}:?(\s*\|\s*:?-{3,}:?)+\s*\|?\s*$"#, options: .regularExpression) != nil {
                return true
            }
        }
        let inlinePatterns = [
            #"\*\*[^*\n]+\*\*"#,
            #"__[^_\n]+__"#,
            #"~~[^~\n]+~~"#,
            #"`[^`\n]+`"#,
            #"!?\[[^\]\n]+\]\([^\)\s]+\)"#,
        ]
        return inlinePatterns.contains {
            normalized.range(of: $0, options: .regularExpression) != nil
        }
    }

    static func parseToSpans(_ markdownText: String) -> [MarkdownSpan] {
        let normalized = markdownText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var spans: [MarkdownSpan] = []
        var index = 0
        while index < lines.count {
            if index > 0 {
                appendSpan(&spans, MarkdownSpan("\n"))
            }
            let line = lines[index]

            if let fence = matchFenceOpen(line) {
                var codeLines: [String] = []
                index += 1
                while index < lines.count && !isFenceClose(lines[index], char: fence.char, length: fence.length) {
                    codeLines.append(lines[index])
                    index += 1
                }
                appendSpan(&spans, MarkdownSpan(codeLines.joined(separator: "\n"), monospace: true))
                index += 1
                continue
            }

            if let heading = matchHeading(line) {
                parseInline(
                    heading.text,
                    bold: true,
                    italic: false,
                    strikethrough: false,
                    headingLevel: heading.level,
                    depth: 0,
                    into: &spans)
                index += 1
                continue
            }

            if let bullet = matchBullet(line) {
                appendSpan(&spans, MarkdownSpan("\(bullet.indent)• "))
                parseInline(
                    bullet.content,
                    bold: false,
                    italic: false,
                    strikethrough: false,
                    headingLevel: 0,
                    depth: 0,
                    into: &spans)
                index += 1
                continue
            }

            if isHorizontalRule(line) {
                appendSpan(&spans, MarkdownSpan("────────"))
                index += 1
                continue
            }

            let quoted = stripBlockquotePrefix(line)
            parseInline(
                quoted,
                bold: false,
                italic: false,
                strikethrough: false,
                headingLevel: 0,
                depth: 0,
                into: &spans)
            index += 1
        }

        return spans
    }

    static func attributedString(from markdown: String, fontSize: CGFloat = 13) -> AttributedString {
        let spans = parseToSpans(markdown)
        var output = AttributedString()
        for span in spans {
            var segment = AttributedString(span.text)
            if span.monospace {
                segment.font = .system(size: max(11, fontSize - 0.5), design: .monospaced)
                segment.backgroundColor = Color.primary.opacity(0.09)
            } else {
                let effectiveSize: CGFloat
                let weight: Font.Weight
                if span.headingLevel > 0 {
                    let bump: CGFloat = span.headingLevel == 1 ? 3 : (span.headingLevel == 2 ? 2 : 1)
                    effectiveSize = fontSize + bump
                    weight = .bold
                } else {
                    effectiveSize = fontSize
                    weight = span.bold ? .bold : .regular
                }
                var font = Font.system(size: effectiveSize, weight: weight)
                if span.italic {
                    font = font.italic()
                }
                segment.font = font
            }
            if span.strikethrough {
                segment.strikethroughStyle = .single
            }
            output.append(segment)
        }
        return output
    }

    // MARK: - Block helpers

    private static func matchFenceOpen(_ line: String) -> (char: Character, length: Int)? {
        let trimmedLeading = dropUpToThreeSpaces(line)
        guard let first = trimmedLeading.first, first == "`" || first == "~" else { return nil }
        var count = 0
        for ch in trimmedLeading {
            if ch == first { count += 1 } else { break }
        }
        guard count >= 3 else { return nil }
        return (first, count)
    }

    private static func isFenceClose(_ line: String, char: Character, length: Int) -> Bool {
        let trimmedLeading = dropUpToThreeSpaces(line)
        var count = 0
        var idx = trimmedLeading.startIndex
        while idx < trimmedLeading.endIndex && trimmedLeading[idx] == char {
            count += 1
            idx = trimmedLeading.index(after: idx)
        }
        guard count >= length else { return false }
        return trimmedLeading[idx...].trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func matchHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmedLeading = dropUpToThreeSpaces(line)
        var count = 0
        var idx = trimmedLeading.startIndex
        while idx < trimmedLeading.endIndex && trimmedLeading[idx] == "#" {
            count += 1
            idx = trimmedLeading.index(after: idx)
        }
        guard count >= 1 && count <= 6, idx < trimmedLeading.endIndex, trimmedLeading[idx].isWhitespace else {
            return nil
        }
        var content = String(trimmedLeading[idx...]).trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let trimmedHashes = content.dropLast().trimmingCharacters(in: .whitespaces)
            if trimmedHashes.isEmpty || content.hasSuffix(" #") {
                content = trimmedHashes
            } else {
                break
            }
        }
        return content.isEmpty ? nil : (count, content)
    }

    private static func matchBullet(_ line: String) -> (indent: String, content: String)? {
        var idx = line.startIndex
        while idx < line.endIndex && (line[idx] == " " || line[idx] == "\t") {
            idx = line.index(after: idx)
        }
        guard idx < line.endIndex else { return nil }
        let marker = line[idx]
        guard marker == "-" || marker == "+" || marker == "*" else { return nil }
        let afterMarker = line.index(after: idx)
        guard afterMarker < line.endIndex && line[afterMarker].isWhitespace else { return nil }
        let contentStart = line[afterMarker...].firstIndex(where: { !$0.isWhitespace })
        guard let contentStart else { return nil }
        return (String(line[..<idx]), String(line[contentStart...]))
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let compact = line.filter { !$0.isWhitespace }
        guard compact.count >= 3, let first = compact.first, first == "-" || first == "*" || first == "_" else {
            return false
        }
        return compact.allSatisfy { $0 == first }
    }

    private static func stripBlockquotePrefix(_ line: String) -> String {
        let trimmedLeading = dropUpToThreeSpaces(line)
        guard trimmedLeading.first == ">" else { return line }
        var rest = trimmedLeading.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return "│ " + rest
    }

    private static func dropUpToThreeSpaces(_ line: String) -> Substring {
        var idx = line.startIndex
        var count = 0
        while count < 3 && idx < line.endIndex && line[idx] == " " {
            idx = line.index(after: idx)
            count += 1
        }
        return line[idx...]
    }

    // MARK: - Inline parser

    private static func parseInline(
        _ text: String,
        bold: Bool,
        italic: Bool,
        strikethrough: Bool,
        headingLevel: Int,
        depth: Int,
        into spans: inout [MarkdownSpan]
    ) {
        if depth > 6 {
            appendSpan(&spans, MarkdownSpan(text, bold: bold, italic: italic, strikethrough: strikethrough, headingLevel: headingLevel))
            return
        }

        let chars = Array(text)
        var i = 0
        var plainBuffer = ""

        func flushPlain() {
            guard !plainBuffer.isEmpty else { return }
            appendSpan(&spans, MarkdownSpan(plainBuffer, bold: bold, italic: italic, strikethrough: strikethrough, headingLevel: headingLevel))
            plainBuffer.removeAll(keepingCapacity: true)
        }

        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count, escapableChars.contains(chars[i + 1]) {
                plainBuffer.append(chars[i + 1])
                i += 2
                continue
            }

            if chars[i] == "`" {
                var length = 1
                while i + length < chars.count && chars[i + length] == "`" {
                    length += 1
                }
                if let end = findSequence(Array(repeating: "`", count: length), in: chars, from: i + length) {
                    flushPlain()
                    let code = String(chars[(i + length)..<end])
                    appendSpan(&spans, MarkdownSpan(code, bold: bold, italic: italic, strikethrough: strikethrough, monospace: true, headingLevel: headingLevel))
                    i = end + length
                    continue
                }
            }

            if chars[i] == "[" || (chars[i] == "!" && i + 1 < chars.count && chars[i + 1] == "[") {
                if let link = parseLink(in: chars, from: i) {
                    flushPlain()
                    if link.isImage {
                        appendSpan(&spans, MarkdownSpan(link.label, bold: bold, italic: italic, strikethrough: strikethrough, headingLevel: headingLevel))
                    } else {
                        parseInline(link.label, bold: bold, italic: italic, strikethrough: strikethrough, headingLevel: headingLevel, depth: depth + 1, into: &spans)
                        appendSpan(&spans, MarkdownSpan(" (\(link.target))", bold: bold, italic: italic, strikethrough: strikethrough, headingLevel: headingLevel))
                    }
                    i = link.nextIndex
                    continue
                }
            }

            if let marker = matchingEmphasisMarker(in: chars, at: i) {
                let markerChars = Array(marker)
                let blockedUnderscore = marker.contains("_") && i > 0 && isWordOrNumber(chars[i - 1])
                if !blockedUnderscore,
                   let end = findSequence(markerChars, in: chars, from: i + markerChars.count),
                   end > i + markerChars.count
                {
                    flushPlain()
                    let inner = String(chars[(i + markerChars.count)..<end])
                    let nextBold = bold || marker.count == 3 || (marker.count == 2 && marker != "~~")
                    let nextItalic = italic || marker.count == 3 || marker.count == 1
                    let nextStrike = strikethrough || marker == "~~"
                    parseInline(inner, bold: nextBold, italic: nextItalic, strikethrough: nextStrike, headingLevel: headingLevel, depth: depth + 1, into: &spans)
                    i = end + markerChars.count
                    continue
                }
            }

            plainBuffer.append(chars[i])
            i += 1
        }

        flushPlain()
    }

    private static func matchingEmphasisMarker(in chars: [Character], at index: Int) -> String? {
        for marker in emphasisMarkers {
            let m = Array(marker)
            guard index + m.count <= chars.count else { continue }
            var matched = true
            for k in 0..<m.count where chars[index + k] != m[k] {
                matched = false
                break
            }
            if matched { return marker }
        }
        return nil
    }

    private static func findSequence(_ needle: [Character], in haystack: [Character], from start: Int) -> Int? {
        guard !needle.isEmpty, start + needle.count <= haystack.count else { return nil }
        for idx in start...(haystack.count - needle.count) {
            var match = true
            for k in 0..<needle.count where haystack[idx + k] != needle[k] {
                match = false
                break
            }
            if match { return idx }
        }
        return nil
    }

    private static func parseLink(
        in chars: [Character],
        from start: Int
    ) -> (isImage: Bool, label: String, target: String, nextIndex: Int)? {
        let isImage = chars[start] == "!"
        let openBracket = isImage ? start + 1 : start
        guard openBracket < chars.count && chars[openBracket] == "[" else { return nil }

        var closeBracket = openBracket + 1
        while closeBracket < chars.count && chars[closeBracket] != "]" && chars[closeBracket] != "\n" {
            closeBracket += 1
        }
        guard closeBracket < chars.count, chars[closeBracket] == "]", closeBracket > openBracket + 1 else {
            return nil
        }

        let openParen = closeBracket + 1
        guard openParen < chars.count, chars[openParen] == "(" else { return nil }

        var closeParen = openParen + 1
        while closeParen < chars.count && chars[closeParen] != ")" && !chars[closeParen].isWhitespace {
            closeParen += 1
        }
        guard closeParen < chars.count, chars[closeParen] == ")", closeParen > openParen + 1 else {
            return nil
        }

        let label = String(chars[(openBracket + 1)..<closeBracket])
        let target = String(chars[(openParen + 1)..<closeParen])
        return (isImage, label, target, closeParen + 1)
    }

    private static func isWordOrNumber(_ char: Character) -> Bool {
        char.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter,
                 .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                return true
            default:
                return false
            }
        }
    }

    private static func appendSpan(_ spans: inout [MarkdownSpan], _ span: MarkdownSpan) {
        guard !span.text.isEmpty else { return }
        if let last = spans.last,
           last.bold == span.bold,
           last.italic == span.italic,
           last.strikethrough == span.strikethrough,
           last.monospace == span.monospace,
           last.headingLevel == span.headingLevel
        {
            spans[spans.count - 1] = MarkdownSpan(
                last.text + span.text,
                bold: last.bold,
                italic: last.italic,
                strikethrough: last.strikethrough,
                monospace: last.monospace,
                headingLevel: last.headingLevel)
        } else {
            spans.append(span)
        }
    }
}
