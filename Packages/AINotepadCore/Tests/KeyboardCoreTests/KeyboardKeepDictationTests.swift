import Foundation
import Testing
@testable import KeyboardCore

/// Dictation never loses words: a capture that stops early, a keyboard that hides mid-dictation, a message sent while
/// live typing.
@Suite struct KeyboardKeepDictationTests {
    @Test func captureLossKeepsWhatWasHeardOnceThereIsAny() {
        #expect(keyboardCaptureLossAction(transcriberIsReady: true, capturedSeconds: 0, minimumSeconds: 0.25) == .finishHeard)
        #expect(keyboardCaptureLossAction(transcriberIsReady: false, capturedSeconds: 1.5, minimumSeconds: 0.25) == .finishHeard)
        #expect(keyboardCaptureLossAction(transcriberIsReady: false, capturedSeconds: 0.1, minimumSeconds: 0.25) == .handOver)
    }

    @Test func keptTextPrefersTheFinishedTranscript() {
        #expect(keyboardKeptDictationText(finalText: " See you at five. ", partialText: "see you at") == "See you at five.")
        #expect(keyboardKeptDictationText(finalText: nil, partialText: " see you at ") == "see you at")
        #expect(keyboardKeptDictationText(finalText: "  ", partialText: "see you") == "see you")
        #expect(keyboardKeptDictationText(finalText: nil, partialText: " \n") == nil)
    }

    @Test func restoredDictationIsTheNewerOneThatDidNotGoIn() {
        let now: Date = Date()
        let older: KeyboardHeardDictation = KeyboardHeardDictation(requestID: UUID(), text: "first", heardAt: now.addingTimeInterval(-60))
        let newer: KeyboardHeardDictation = KeyboardHeardDictation(requestID: UUID(), text: "second", heardAt: now.addingTimeInterval(-10))
        #expect(keyboardRestoredHeardDictation(current: older, stored: newer, insertedRequestID: nil, now: now) == newer)
        #expect(keyboardRestoredHeardDictation(current: newer, stored: older, insertedRequestID: nil, now: now) == newer)
        #expect(keyboardRestoredHeardDictation(current: nil, stored: older, insertedRequestID: nil, now: now) == older)
        // The newer one already went in: the older one is still offered.
        #expect(keyboardRestoredHeardDictation(current: older, stored: newer, insertedRequestID: newer.requestID, now: now) == older)
        // Past the window: nothing is restored.
        let expired: KeyboardHeardDictation = KeyboardHeardDictation(
            requestID: UUID(), text: "old", heardAt: now.addingTimeInterval(-keyboardPasteDictationWindow - 1)
        )
        #expect(keyboardRestoredHeardDictation(current: nil, stored: expired, insertedRequestID: nil, now: now) == nil)
        #expect(keyboardRestoredHeardDictation(current: nil, stored: nil, insertedRequestID: nil, now: now) == nil)
    }

    @Test func finishedTextWinsOverTheWordsKeptForItEitherWay() {
        let now: Date = Date()
        let id: UUID = UUID()
        // The words kept when the keyboard hid, then the finished transcript a moment later.
        let partial: KeyboardHeardDictation = KeyboardHeardDictation(requestID: id, text: "see you", heardAt: now.addingTimeInterval(-5))
        let finished: KeyboardHeardDictation = KeyboardHeardDictation(requestID: id, text: "See you at five.", heardAt: now.addingTimeInterval(-4))
        // In memory with the partial still in the file (the controller outlived the hide), and the other way round.
        #expect(keyboardRestoredHeardDictation(current: finished, stored: partial, insertedRequestID: nil, now: now) == finished)
        #expect(keyboardRestoredHeardDictation(current: partial, stored: finished, insertedRequestID: nil, now: now) == finished)
    }

    @Test func lateTranscriptReplacesOnlyItsOwnRecord() {
        let now: Date = Date()
        let id: UUID = UUID()
        let partial: KeyboardHeardDictation = KeyboardHeardDictation(requestID: id, text: "see you", heardAt: now)
        let finished: KeyboardHeardDictation = KeyboardHeardDictation(requestID: id, text: "See you at five.", heardAt: now)
        let other: KeyboardHeardDictation = KeyboardHeardDictation(requestID: UUID(), text: "other", heardAt: now)
        #expect(keyboardHeardDictationFinishing(existing: partial, finished: finished) == finished)
        #expect(keyboardHeardDictationFinishing(existing: other, finished: finished) == nil)
        // Pasted meanwhile: the late transcript is not offered again.
        #expect(keyboardHeardDictationFinishing(existing: nil, finished: finished) == nil)
    }

    @Test func heardDictationRoundTripsThroughTheSharedFile() throws {
        let heard: KeyboardHeardDictation = KeyboardHeardDictation(requestID: UUID(), text: "Merhaba dünya", heardAt: Date(timeIntervalSince1970: 1_800_000_000))
        let folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
        }
        let bridge: KeyboardBridge = try KeyboardBridge(containerURL: folder)
        try bridge.write(heard, file: .keptDictation)
        #expect(try bridge.read(KeyboardHeardDictation.self, file: .keptDictation) == heard)
        try bridge.remove(file: .keptDictation)
        #expect(try bridge.read(KeyboardHeardDictation.self, file: .keptDictation) == nil)
    }

    @Test func emptiedFieldMeansTheMessageWasSent() {
        #expect(keyboardLiveTypingChange(sameField: true, contextBefore: "", contextAfter: "", shown: "see you at") == .sent)
        #expect(keyboardLiveTypingChange(sameField: true, contextBefore: " ", contextAfter: "\n", shown: " see you at") == .sent)
        #expect(keyboardLiveTypingChange(sameField: true, contextBefore: "Hi, see you at", contextAfter: "", shown: " see you at") == .inPlace)
        #expect(keyboardLiveTypingChange(sameField: true, contextBefore: "Hi,", contextAfter: " see you at", shown: " see you at") == .moved)
        // The field was empty and nothing was shown yet: not a send.
        #expect(keyboardLiveTypingChange(sameField: true, contextBefore: "", contextAfter: "", shown: "") == .inPlace)
        #expect(keyboardLiveTypingChange(sameField: false, contextBefore: "", contextAfter: "", shown: "see you at") == .leftField)
    }

    @Test func textAfterSentSkipsWhatWentOut() {
        #expect(keyboardTextAfterSent(heard: "see you at five and bring the slides", sent: "see you at five") == "and bring the slides")
        // The transcriber revised the sent words: as many words as were sent are skipped.
        #expect(keyboardTextAfterSent(heard: "See you at five. And bring the slides", sent: "see you at five") == "And bring the slides")
        #expect(keyboardTextAfterSent(heard: "See you at five.", sent: "see you at five") == "")
        #expect(keyboardTextAfterSent(heard: "see you", sent: "see you at five") == "")
        #expect(keyboardTextAfterSent(heard: " hello  there\nfriend ", sent: "") == "hello  there\nfriend")
        #expect(keyboardTextAfterSent(heard: "first line\nsecond line", sent: "first line") == "second line")
        // The last sent word grew: whole words are skipped, never part of one.
        #expect(keyboardTextAfterSent(heard: "see youth group tonight", sent: "see you") == "group tonight")
    }

    @Test func micStateAfterSentCarriesOnlyTheNewMessage() {
        let sent: String = "see you at five"
        #expect(keyboardMicStateAfterSent(.listening(text: "see you at five and"), sent: sent) == .listening(text: "and"))
        #expect(keyboardMicStateAfterSent(.finishing(text: "see you at five and"), sent: sent) == .finishing(text: "and"))
        #expect(
            keyboardMicStateAfterSent(.finished(text: "See you at five. And thanks.", autoInsert: true), sent: sent)
                == .finished(text: "And thanks.", autoInsert: true)
        )
        #expect(keyboardMicStateAfterSent(.starting, sent: sent) == .starting)
        #expect(keyboardMicStateAfterSent(.failed(.noSpeech), sent: sent) == .failed(.noSpeech))
    }
}
