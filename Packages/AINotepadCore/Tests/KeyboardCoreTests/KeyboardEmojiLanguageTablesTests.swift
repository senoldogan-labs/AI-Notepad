import Foundation
import Testing
@testable import KeyboardCore

@Suite struct KeyboardEmojiLanguageTablesTests {
    @Test func everyShippedLanguageHasItsOwnWords() {
        let samples: [(KeyboardLanguage, String)] = [
            (.german, "Hund"), (.french, "chien"), (.spanish, "perro"), (.italian, "cane"), (.portuguese, "cachorro"),
            (.dutch, "hond"), (.swedish, "hund"), (.finnish, "koira"), (.norwegian, "hund"), (.danish, "hund"),
        ]
        for (language, word) in samples {
            #expect(keyboardEmojiSuggestion(word: word, language: language) == "🐶", "\(language) \(word)")
        }
        // Another language's words do not leak in; English still applies everywhere.
        #expect(keyboardEmojiSuggestion(word: "perro", language: .german) == nil)
        #expect(keyboardEmojiSuggestion(word: "pizza", language: .finnish) == "🍕")
    }

    @Test func shortcodesSearchTheLanguageTable() {
        #expect(keyboardEmojiShortcodeMatches(query: "kaff", language: .german, limit: 3) == ["☕"])
        #expect(keyboardEmojiShortcodeMatches(query: "kaff", language: .english, limit: 3).isEmpty)
    }

    @Test func tablesAreWellFormedAndBigEnough() {
        #expect(keyboardEmojiKeywordsLocalized.count == 10)
        for (language, text) in keyboardEmojiKeywordsLocalized {
            var keywords: Int = 0
            for line in text.split(separator: "\n") {
                let parts: [Substring] = line.split(separator: " ")
                #expect(parts.count >= 2, "\(language): \(line)")
                #expect(parts.dropFirst().allSatisfy { String($0) == $0.lowercased() }, "\(language): \(line)")
                keywords += parts.count - 1
            }
            #expect(keywords >= 150, "\(language) has \(keywords) keywords")
        }
    }
}
