import Foundation
import Testing
@testable import KeyboardCore

/// Heard → written pairs: applying them to a dictation, the vocabulary text they live in, and the export file.
@Suite struct KeyboardWordReplacementsTests {
    private let github: KeyboardWordReplacement = KeyboardWordReplacement(heard: "jet hub", written: "GitHub")

    @Test func phrasesMatchWholeWordsIgnoringCaseAndDiacritics() {
        let pairs: [KeyboardWordReplacement] = [github, KeyboardWordReplacement(heard: "senol dogan", written: "Şenol Doğan")]
        #expect(keyboardWordReplacementsApplied(text: "Push it to Jet Hub, then ping ŞENOL DOĞAN.", replacements: pairs) == "Push it to GitHub, then ping Şenol Doğan.")
        #expect(keyboardWordReplacementsApplied(text: "(jet hub) is down", replacements: pairs) == "(GitHub) is down")
        // Whole words only: a longer word or a split phrase stays.
        #expect(keyboardWordReplacementsApplied(text: "jet hubs and jet, hub", replacements: pairs) == "jet hubs and jet, hub")
        #expect(keyboardWordReplacementsApplied(text: "nothing here", replacements: pairs) == "nothing here")
    }

    @Test func longestPhraseWinsAndSpacingStays() {
        let pairs: [KeyboardWordReplacement] = [
            KeyboardWordReplacement(heard: "jet", written: "Jet"), KeyboardWordReplacement(heard: "jet hub", written: "GitHub"),
        ]
        #expect(keyboardWordReplacementsApplied(text: "a jet hub\nand a jet", replacements: pairs) == "a GitHub\nand a Jet")
        #expect(keyboardWordReplacementsApplied(text: "x", replacements: []) == "x")
    }

    @Test func aPairBuildsOnlyFromTwoNonEmptySides() {
        #expect(keyboardWordReplacement(line: "  jet   hub => GitHub ") == github)
        #expect(keyboardWordReplacement(line: "jet hub =>") == nil)
        #expect(keyboardWordReplacement(line: "=> GitHub") == nil)
        #expect(keyboardWordReplacement(line: "GitHub") == nil)
        #expect(keyboardWordReplacement(heard: "a => b", written: "c") == nil)
    }

    @Test func vocabularyTextSplitsIntoTermsAndPairsAndBack() {
        let text: String = "Gistsmith\nOpenAI, Anthropic\njet hub => GitHub\nJET HUB => Github\nbroken =>"
        let parts: KeyboardVocabularyParts = keyboardVocabularyParts(text: text)
        // The old term list is untouched; a later pair for the same words replaces the earlier one; an empty side is dropped.
        #expect(parts.termsText == "Gistsmith\nOpenAI, Anthropic")
        #expect(parts.replacements == [KeyboardWordReplacement(heard: "JET HUB", written: "Github")])
        let joined: String = keyboardVocabularyText(termsText: parts.termsText, replacements: [github])
        #expect(joined == "Gistsmith\nOpenAI, Anthropic\njet hub => GitHub")
        #expect(keyboardVocabularyParts(text: joined).replacements == [github])
        #expect(keyboardVocabularyText(termsText: "", replacements: [github]) == "jet hub => GitHub")
        #expect(keyboardVocabularyParts(text: "Gistsmith\nAcme").termsText == "Gistsmith\nAcme")
    }

    @Test func exportAndImportRoundTrip() {
        let pairs: [KeyboardWordReplacement] = [github, KeyboardWordReplacement(heard: "open ai", written: "OpenAI")]
        let file: String = keyboardReplacementsExport(replacements: pairs)
        #expect(file == "jet hub => GitHub\nopen ai => OpenAI\n")
        #expect(keyboardReplacementsImport(text: file) == KeyboardReplacementsImport(replacements: pairs, skippedLines: 0))
    }

    @Test func importSkipsBadLinesAndKeepsComments() {
        let imported: KeyboardReplacementsImport = keyboardReplacementsImport(text: "# my words\n\r\njet hub=>GitHub\nno separator here\n => x\nJet Hub => Git Hub\n")
        #expect(imported.replacements == [KeyboardWordReplacement(heard: "Jet Hub", written: "Git Hub")])
        #expect(imported.skippedLines == 2)
    }

    @Test func mergingReplacesSameHeardWordsAndCapsTheCount() {
        let merged: [KeyboardWordReplacement] = keyboardReplacementsMerged(existing: [github], adding: [KeyboardWordReplacement(heard: "JET HUB", written: "Git")])
        #expect(merged == [KeyboardWordReplacement(heard: "JET HUB", written: "Git")])
        let many: [KeyboardWordReplacement] = (0 ..< 250).map { KeyboardWordReplacement(heard: "w\($0)", written: "W") }
        #expect(keyboardReplacementsMerged(existing: [], adding: many).count == keyboardReplacementLimit)
    }
}
