import Foundation
import Testing
@testable import KeyboardCore

@Suite struct KeyboardNumberPadTests {
    private func labels(_ rows: [[KeyboardKey]]) -> [[String]] {
        rows.map { (row: [KeyboardKey]) -> [String] in
            row.map { (key: KeyboardKey) -> String in
                switch key.kind {
                case .character(let text): text
                case .delete: "⌫"
                case .globe: "🌐"
                default: "?"
                }
            }
        }
    }

    @Test func digitsPadHasTheDigitsAndDelete() {
        #expect(labels(keyboardNumberPadRows(kind: .digits, showsGlobe: false, decimalSeparator: ".")) == [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["0", "⌫"]])
        #expect(labels(keyboardNumberPadRows(kind: .digits, showsGlobe: true, decimalSeparator: "."))[3] == ["🌐", "0", "⌫"])
    }

    @Test func decimalPadUsesTheLocalesSeparator() {
        #expect(labels(keyboardNumberPadRows(kind: .decimal, showsGlobe: false, decimalSeparator: ","))[3] == [",", "0", "⌫"])
        #expect(labels(keyboardNumberPadRows(kind: .decimal, showsGlobe: true, decimalSeparator: "."))[3] == ["🌐", ".", "0", "⌫"])
    }

    @Test func phonePadHasPlusStarAndHash() {
        let rows: [[String]] = labels(keyboardNumberPadRows(kind: .phone, showsGlobe: false, decimalSeparator: "."))
        #expect(rows == [["1", "2", "3", "⌫"], ["4", "5", "6", "+"], ["7", "8", "9", "#"], ["*", "0"]])
        #expect(labels(keyboardNumberPadRows(kind: .phone, showsGlobe: true, decimalSeparator: "."))[3] == ["🌐", "*", "0"])
    }

    @Test func everyPadHasFourRowsAndFitsItsWidth() {
        for kind in [KeyboardNumberPadKind.digits, .decimal, .phone] {
            for globe in [false, true] {
                let rows: [[KeyboardKey]] = keyboardNumberPadRows(kind: kind, showsGlobe: globe, decimalSeparator: ".")
                #expect(rows.count == 4)
                let widths: [Double] = rows.map { (row: [KeyboardKey]) -> Double in row.reduce(0) { $0 + $1.widthUnits } }
                #expect(Set(widths).count == 1, "\(kind) globe \(globe): \(widths)")
            }
        }
    }
}
