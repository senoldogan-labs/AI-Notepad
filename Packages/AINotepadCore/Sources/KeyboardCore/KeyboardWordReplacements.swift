import Foundation

/// A heard → written pair of the user's vocabulary ("jet hub" → "GitHub"): dictation that contains the heard words is
/// written as `written`.
public struct KeyboardWordReplacement: Sendable, Hashable, Codable {
    /// The words as the recogniser writes them, single-spaced ("jet hub").
    public let heard: String
    /// The spelling to write instead ("GitHub").
    public let written: String

    public init(heard: String, written: String) {
        self.heard = heard
        self.written = written
    }
}

/// The separator of a replacement line, in the vocabulary text and in export files: `heard => written`.
public let keyboardReplacementSeparator: String = "=>"

/// The most replacements the keyboard takes (they travel in the shared config file).
public let keyboardReplacementLimit: Int = 200

/// A replacement from `heard` and `written` as typed: whitespace collapsed and trimmed; nil when either side is empty,
/// or one contains the separator or a line break. Pure function.
public func keyboardWordReplacement(heard: String, written: String) -> KeyboardWordReplacement? {
    let cleanHeard: String = collapsedReplacementSide(heard)
    let cleanWritten: String = collapsedReplacementSide(written)
    guard !cleanHeard.isEmpty, !cleanWritten.isEmpty, !heard.contains(keyboardReplacementSeparator), !written.contains(keyboardReplacementSeparator) else {
        return nil
    }
    return KeyboardWordReplacement(heard: cleanHeard, written: cleanWritten)
}

private func collapsedReplacementSide(_ text: String) -> String {
    text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// The replacement a `heard => written` line says; nil for a line without the separator or with an empty side. The
/// first separator splits the line. Pure function.
public func keyboardWordReplacement(line: String) -> KeyboardWordReplacement? {
    guard let range = line.range(of: keyboardReplacementSeparator) else {
        return nil
    }
    return keyboardWordReplacement(heard: String(line[..<range.lowerBound]), written: String(line[range.upperBound...]))
}

/// The vocabulary text split into its two kinds of lines: replacement lines (`heard => written`) and everything else,
/// which stays the plain term list exactly as written (so a term list from before replacements is unchanged).
public struct KeyboardVocabularyParts: Sendable, Hashable {
    /// The term lines, joined with line breaks.
    public let termsText: String
    public let replacements: [KeyboardWordReplacement]

    public init(termsText: String, replacements: [KeyboardWordReplacement]) {
        self.termsText = termsText
        self.replacements = replacements
    }
}

/// Splits the stored vocabulary text. A line with the separator and an empty side says nothing and is dropped; a later
/// replacement of the same heard words (ignoring case and diacritics) wins over an earlier one. Pure function.
public func keyboardVocabularyParts(text: String) -> KeyboardVocabularyParts {
    var terms: [String] = []
    var replacements: [KeyboardWordReplacement] = []
    for line in text.components(separatedBy: "\n") {
        if line.contains(keyboardReplacementSeparator) {
            if let replacement = keyboardWordReplacement(line: line) {
                replacements = keyboardReplacementsMerged(existing: replacements, adding: [replacement])
            }
        } else {
            terms.append(line)
        }
    }
    return KeyboardVocabularyParts(termsText: terms.joined(separator: "\n"), replacements: replacements)
}

/// The vocabulary text for terms and replacements: the term lines, then one `heard => written` line per replacement.
/// The inverse of `keyboardVocabularyParts`. Pure function.
public func keyboardVocabularyText(termsText: String, replacements: [KeyboardWordReplacement]) -> String {
    let trimmedTerms: String = termsText.trimmingCharacters(in: .newlines)
    let lines: [String] = replacements.map { "\($0.heard) \(keyboardReplacementSeparator) \($0.written)" }
    return ([trimmedTerms].filter { !$0.isEmpty } + lines).joined(separator: "\n")
}

/// `existing` with `adding` merged in: a pair whose heard words equal an existing pair's (ignoring case and diacritics)
/// replaces it in place, new pairs go last, at most `keyboardReplacementLimit`. Pure function.
public func keyboardReplacementsMerged(existing: [KeyboardWordReplacement], adding: [KeyboardWordReplacement]) -> [KeyboardWordReplacement] {
    var result: [KeyboardWordReplacement] = existing
    for replacement in adding {
        let key: String = replacementKey(replacement.heard)
        if let index = result.firstIndex(where: { replacementKey($0.heard) == key }) {
            result[index] = replacement
        } else {
            result.append(replacement)
        }
    }
    return Array(result.prefix(keyboardReplacementLimit))
}

/// The file text of an export: one `heard => written` line per replacement, a final line break. Pure function.
public func keyboardReplacementsExport(replacements: [KeyboardWordReplacement]) -> String {
    replacements.map { "\($0.heard) \(keyboardReplacementSeparator) \($0.written)\n" }.joined()
}

/// What an import file held: the replacements it said and how many non-empty lines said none.
public struct KeyboardReplacementsImport: Sendable, Hashable {
    public let replacements: [KeyboardWordReplacement]
    public let skippedLines: Int

    public init(replacements: [KeyboardWordReplacement], skippedLines: Int) {
        self.replacements = replacements
        self.skippedLines = skippedLines
    }
}

/// Reads an import file (the export's format): blank lines and lines starting with "#" are ignored, any other line
/// without a valid `heard => written` counts as skipped. Pure function.
public func keyboardReplacementsImport(text: String) -> KeyboardReplacementsImport {
    var replacements: [KeyboardWordReplacement] = []
    var skipped: Int = 0
    for rawLine in text.components(separatedBy: .newlines) {
        let line: String = rawLine.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, !line.hasPrefix("#") else {
            continue
        }
        if let replacement = keyboardWordReplacement(line: line) {
            replacements = keyboardReplacementsMerged(existing: replacements, adding: [replacement])
        } else {
            skipped += 1
        }
    }
    return KeyboardReplacementsImport(replacements: replacements, skippedLines: skipped)
}

/// The dictation with every heard phrase written as the user chose. A phrase matches whole words only, ignoring case and
/// diacritics ("Jet Hub," → "GitHub,"), words set apart by single spaces (punctuation between them ends the stretch);
/// punctuation stuck to the outer words stays where it is. At each place the longest phrase wins. Runs before
/// `keyboardVocabularyApplied`, so a written spelling is then matched with the terms like any other word. Unlike the term
/// rules it needs no dictionary: the user chose the pair. Pure function.
public func keyboardWordReplacementsApplied(text: String, replacements: [KeyboardWordReplacement]) -> String {
    let phrases: [(words: [String], written: String)] = replacements
        .map { (replacement: KeyboardWordReplacement) -> (words: [String], written: String) in
            (replacement.heard.split(separator: " ").map { replacementKey(String($0)) }, replacement.written)
        }
        .filter { !$0.words.isEmpty }
        .sorted { $0.words.count > $1.words.count }
    guard !phrases.isEmpty else {
        return text
    }
    let tokens: [VocabularyToken] = vocabularyTokens(text: text)
    var result: String = ""
    var index: Int = 0
    while index < tokens.count {
        let token: VocabularyToken = tokens[index]
        guard !token.core.isEmpty, let (written, count) = replacementMatch(tokens: tokens, start: index, phrases: phrases) else {
            result += token.text + token.separator
            index += 1
            continue
        }
        let last: VocabularyToken = tokens[index + count - 1]
        result += token.lead + written + last.trail + last.separator
        index += count
    }
    return result
}

/// The written spelling of the longest phrase that starts at `start`, with its word count.
private func replacementMatch(
    tokens: [VocabularyToken], start: Int, phrases: [(words: [String], written: String)]
) -> (String, Int)? {
    for phrase in phrases where start + phrase.words.count <= tokens.count {
        let run: ArraySlice<VocabularyToken> = tokens[start ..< start + phrase.words.count]
        let count: Int = phrase.words.count
        let isPlainRun: Bool = run.enumerated().allSatisfy { offset, token in
            !token.core.isEmpty && (offset == 0 || token.lead.isEmpty) && (offset == count - 1 || (token.trail.isEmpty && token.separator == " "))
        }
        if isPlainRun, zip(phrase.words, run).allSatisfy({ replacementKey($1.core) == $0 }) {
            return (phrase.written, count)
        }
    }
    return nil
}

private func replacementKey(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
}
