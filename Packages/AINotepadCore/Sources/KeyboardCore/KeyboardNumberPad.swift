import Foundation

/// The kinds of number pad a field asks for (`UIKeyboardType`): the keyboard shows its own pad instead of letters.
public enum KeyboardNumberPadKind: Sendable, Hashable {
    /// `.numberPad`, `.asciiCapableNumberPad`: digits only.
    case digits
    /// `.decimalPad`: digits and the locale's decimal separator.
    case decimal
    /// `.phonePad`: digits, "+", "*" and "#".
    case phone
}

/// The number pad's rows: big keys in the same row model as the letters (`KeyboardKey`), four rows like the letter keyboard
/// so the keyboard keeps its height. Digits and phone pad use the globe key only when iOS asks for it
/// (`showsGlobe`). `decimalSeparator` is the locale's ("." or ","). The system's number pads have no return key, and
/// neither has this one. Pure function.
public func keyboardNumberPadRows(kind: KeyboardNumberPadKind, showsGlobe: Bool, decimalSeparator: String) -> [[KeyboardKey]] {
    func digit(_ text: String, _ width: Double) -> KeyboardKey {
        KeyboardKey(kind: .character(text), widthUnits: width)
    }
    let globe: KeyboardKey = KeyboardKey(kind: .globe, widthUnits: 1)
    let delete: KeyboardKey = KeyboardKey(kind: .delete, widthUnits: 1)
    switch kind {
    case .digits:
        let bottom: [KeyboardKey] = showsGlobe ? [globe, digit("0", 1), delete] : [digit("0", 2), delete]
        return keyboardNumberPadDigitRows(width: 1) + [bottom]
    case .decimal:
        let separator: KeyboardKey = digit(decimalSeparator, showsGlobe ? 0.75 : 1)
        let bottom: [KeyboardKey] = showsGlobe
            ? [KeyboardKey(kind: .globe, widthUnits: 0.75), separator, digit("0", 0.75), KeyboardKey(kind: .delete, widthUnits: 0.75)]
            : [separator, digit("0", 1), delete]
        return keyboardNumberPadDigitRows(width: 1) + [bottom]
    case .phone:
        // Four columns: the digits, then delete, "+" and "#" down the right side; "*", "0" and the globe along the bottom.
        let rows: [[KeyboardKey]] = keyboardNumberPadDigitRows(width: 1).enumerated().map { (index: Int, row: [KeyboardKey]) -> [KeyboardKey] in
            row + [[delete, digit("+", 1), digit("#", 1)][index]]
        }
        let bottom: [KeyboardKey] = showsGlobe ? [globe, digit("*", 1), digit("0", 2)] : [digit("*", 2), digit("0", 2)]
        return rows + [bottom]
    }
}

private func keyboardNumberPadDigitRows(width: Double) -> [[KeyboardKey]] {
    [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]].map { (row: [String]) -> [KeyboardKey] in
        row.map { KeyboardKey(kind: .character($0), widthUnits: width) }
    }
}
