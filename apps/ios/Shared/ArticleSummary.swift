import Foundation
import NaturalLanguage

/// A one-sentence stand-in for articles with no short description, so the
/// widget's subtitle ends on a full stop instead of an ellipsis mid-word.
enum ArticleSummary {
    /// Shortest sentence kept on its own. A shorter piece is likely an
    /// abbreviation the tokenizer split at ("c.", "St."), so it joins the
    /// next one.
    static let minimumLength = 25

    static func firstSentence(of extract: String) -> String {
        let text = removingLeadParenthetical(extract)
        guard !text.isEmpty else { return "" }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var end = text.startIndex
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            end = range.upperBound
            let sentence = text[text.startIndex..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            return sentence.count < minimumLength || endsOnAbbreviation(sentence)
        }
        return text[text.startIndex..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "… 2890 a." or "… in St." — a stop after a one- or two-letter word
    /// is far more often an abbreviation than the end of a sentence.
    static func endsOnAbbreviation(_ sentence: String) -> Bool {
        guard sentence.hasSuffix(".") else { return false }
        let lastWord = sentence.dropLast().split(whereSeparator: { $0 == " " || $0 == "." }).last ?? ""
        return (1...2).contains(lastWord.count) && lastWord.allSatisfy(\.isLetter)
    }

    /// Drops the first parenthetical when it opens in the opening clause:
    /// the translation, pronunciation or dates right after the name, as in
    /// "Seijin no Hi (成人の日, Seijin no Hi?) es…".
    static func removingLeadParenthetical(_ text: String) -> String {
        let pairs: [Character: Character] = ["(": ")", "（": "）"]
        guard let open = text.firstIndex(where: { pairs[$0] != nil }),
              text.distance(from: text.startIndex, to: open) <= 80,
              // Only when nothing before it already ended a sentence.
              !text[..<open].contains(where: { ".!?。".contains($0) })
        else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var depth = 0
        var close: String.Index?
        for index in text[open...].indices {
            let char = text[index]
            if pairs[char] != nil { depth += 1 }
            if pairs.values.contains(char) {
                depth -= 1
                if depth == 0 { close = index; break }
            }
        }
        guard let close else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let before = text[..<open].replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        var after = String(text[text.index(after: close)...])
        // "Name (…), is" → "Name, is"; "Name (…) is" → "Name is"
        if let first = after.first, !",.;:".contains(first) { after = " " + after.drop(while: \.isWhitespace) }
        return (before + after)
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Article {
    /// The short description, or the extract's first sentence when there
    /// is none.
    var summary: String {
        description.isEmpty ? ArticleSummary.firstSentence(of: extract) : description
    }
}
