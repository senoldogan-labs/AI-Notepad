import Foundation

// MARK: Keeping what was heard when the capture stops early

/// What an in-place dictation does when its capture fails (the web view's microphone reports an error or its process
/// ends) or the transcriber rejects audio.
public enum KeyboardCaptureLossAction: Sendable, Hashable {
    /// Something was heard: the capture stops and the dictation finishes with the audio already captured, as if the
    /// user had tapped Done.
    case finishHeard
    /// Nothing was heard yet and the analyzer is not up: the request quietly goes to Gistsmith, which dictates instead.
    case handOver
}

/// The action for a capture that fails mid-dictation. Once the analyzer is up, or audio has been buffered for it, the
/// words heard are kept; only a dictation that has nothing yet goes to Gistsmith. Pure function.
public func keyboardCaptureLossAction(transcriberIsReady: Bool, capturedSeconds: Double, minimumSeconds: Double) -> KeyboardCaptureLossAction {
    transcriberIsReady || capturedSeconds >= minimumSeconds ? .finishHeard : .handOver
}

/// The text a dictation that could not be finalized keeps: the finished transcript when there is one, otherwise the
/// words shown so far (the live text); nil when both are empty. Pure function.
public func keyboardKeptDictationText(finalText: String?, partialText: String) -> String? {
    for candidate in [finalText ?? "", partialText] {
        let trimmed: String = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
    }
    return nil
}

// MARK: Keeping a dictation across the keyboard hiding

/// The dictation "Paste dictation" should hold after reading the one kept in the App Group (`stored`, written when the
/// keyboard hid or by Gistsmith after an interruption) next to the one in memory (`current`): the newer of the two
/// that did not go in and are at most `keyboardPasteDictationWindow` old; on a tie the stored one. The finished text of a
/// dictation that was still running when the keyboard hid is recorded when it finished, so it is the newer one and wins
/// over the words kept for it. Nil when neither qualifies. Pure function.
public func keyboardRestoredHeardDictation(
    current: KeyboardHeardDictation?, stored: KeyboardHeardDictation?, insertedRequestID: UUID?, now: Date
) -> KeyboardHeardDictation? {
    let isKept: (KeyboardHeardDictation) -> Bool = { (heard: KeyboardHeardDictation) -> Bool in
        let age: TimeInterval = now.timeIntervalSince(heard.heardAt)
        return heard.requestID != insertedRequestID && age >= 0 && age <= keyboardPasteDictationWindow
    }
    let candidates: [KeyboardHeardDictation] = [stored, current].compactMap { $0 }.filter(isKept)
    return candidates.reduce(nil) { (best: KeyboardHeardDictation?, next: KeyboardHeardDictation) -> KeyboardHeardDictation? in
        guard let best else {
            return next
        }
        return next.heardAt > best.heardAt ? next : best
    }
}

/// The record the finished transcript of a dictation that was still running when the keyboard hid replaces: only the
/// record of that same dictation (the words heard so far). Nil when the record is gone (pasted, or a newer dictation
/// took its place), so a transcript that arrives late is never offered twice. Pure function.
public func keyboardHeardDictationFinishing(existing: KeyboardHeardDictation?, finished: KeyboardHeardDictation) -> KeyboardHeardDictation? {
    existing?.requestID == finished.requestID ? finished : nil
}

// MARK: Keep talking across a Send

/// How a change of the field relates to the words live typing shows in it.
public enum KeyboardLiveTypingChange: Sendable, Hashable {
    /// The shown words are still right before the cursor: nothing to do.
    case inPlace
    /// The same field is empty although the shown words were in it: the message was sent (or cleared). The dictation
    /// goes on and the next words start a fresh message.
    case sent
    /// The cursor moved within the field: the host keeps the words where they were and the dictation stops.
    case moved
    /// Another field: the left one keeps the words heard so far and the dictation stops.
    case leftField
}

/// What happened to the live-typed words (`shown`, with the space before them) after the host reported a change.
/// Pure function.
public func keyboardLiveTypingChange(sameField: Bool, contextBefore: String, contextAfter: String, shown: String) -> KeyboardLiveTypingChange {
    guard sameField else {
        return .leftField
    }
    let isBlank: (String) -> Bool = { (text: String) -> Bool in
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    if !isBlank(shown), isBlank(contextBefore), isBlank(contextAfter) {
        return .sent
    }
    return keyboardLiveTypingIsInPlace(contextBefore: contextBefore, shown: shown) ? .inPlace : .moved
}

/// The part of a dictation's transcript (`heard`, the whole of it so far) after the words already sent with a message
/// (`sent`, the transcript when the message went). The transcriber may revise words it already reported (case,
/// punctuation, a misheard word), so when `heard` does not start with `sent` as written, as many words as were sent are
/// skipped. Trimmed; empty when nothing new was said. Pure function.
public func keyboardTextAfterSent(heard: String, sent: String) -> String {
    let whole: String = heard.trimmingCharacters(in: .whitespacesAndNewlines)
    let gone: String = sent.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !gone.isEmpty else {
        return whole
    }
    // Only at a word's end: "see you" sent and "see youth group" heard must not leave "th group".
    if whole.hasPrefix(gone), whole.dropFirst(gone.count).first.map(\.isWhitespace) ?? true {
        return String(whole.dropFirst(gone.count)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var wordsToSkip: Int = gone.split(whereSeparator: \.isWhitespace).count
    var index: String.Index = whole.startIndex
    while wordsToSkip > 0, index < whole.endIndex {
        // Past the spaces, then past one word.
        while index < whole.endIndex, whole[index].isWhitespace {
            index = whole.index(after: index)
        }
        while index < whole.endIndex, !whole[index].isWhitespace {
            index = whole.index(after: index)
        }
        wordsToSkip -= 1
    }
    return String(whole[index...]).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The dictation state with the words already sent taken out of its text (`keyboardTextAfterSent`): the panel, live
/// typing and the finished text then carry only the new message. Other states are unchanged. Pure function.
public func keyboardMicStateAfterSent(_ state: KeyboardMicState, sent: String) -> KeyboardMicState {
    switch state {
    case .listening(let text):
        .listening(text: keyboardTextAfterSent(heard: text, sent: sent))
    case .finishing(let text):
        .finishing(text: keyboardTextAfterSent(heard: text, sent: sent))
    case .finished(let text, let autoInsert):
        .finished(text: keyboardTextAfterSent(heard: text, sent: sent), autoInsert: autoInsert)
    case .needsFullAccess, .idle, .starting, .failed:
        state
    }
}
