import Foundation
import Testing
@testable import KeyboardCore

/// In-place dictation: when the keyboard dictates by itself, its locale, the captured PCM and the inserted text.
@Suite struct KeyboardInPlaceTests {
    @Test func liveSessionWinsThenInPlaceThenApp() {
        #expect(keyboardDictationRoute(sessionIsLive: true, sessionMayBeAlive: true, inPlaceIsReady: true) == .appSession)
        #expect(keyboardDictationRoute(sessionIsLive: false, sessionMayBeAlive: true, inPlaceIsReady: true) == .appSessionOrOpen)
        #expect(keyboardDictationRoute(sessionIsLive: false, sessionMayBeAlive: false, inPlaceIsReady: true) == .inPlace)
        #expect(keyboardDictationRoute(sessionIsLive: false, sessionMayBeAlive: false, inPlaceIsReady: false) == .openApp)
    }

    @Test func readinessNeedsAccessPermissionModelAndMemory() {
        let enough: UInt64 = keyboardInPlaceHeadroomBytes
        #expect(keyboardInPlaceIsReady(hasFullAccess: true, microphoneAllowed: true, installedLocale: "tr_TR", headroomBytes: enough))
        #expect(keyboardInPlaceIsReady(hasFullAccess: true, microphoneAllowed: true, installedLocale: "tr_TR", headroomBytes: 0))
        #expect(!keyboardInPlaceIsReady(hasFullAccess: true, microphoneAllowed: true, installedLocale: "tr_TR", headroomBytes: enough - 1))
        #expect(!keyboardInPlaceIsReady(hasFullAccess: false, microphoneAllowed: true, installedLocale: "tr_TR", headroomBytes: enough))
        #expect(!keyboardInPlaceIsReady(hasFullAccess: true, microphoneAllowed: false, installedLocale: "tr_TR", headroomBytes: enough))
        #expect(!keyboardInPlaceIsReady(hasFullAccess: true, microphoneAllowed: true, installedLocale: nil, headroomBytes: enough))
    }

    @Test func blockerNamesTheFirstThingToFix() {
        let enough: UInt64 = keyboardInPlaceHeadroomBytes
        func blocker(system: Bool, access: Bool, microphone: Bool, locale: String?, memory: UInt64) -> KeyboardInPlaceBlocker? {
            keyboardInPlaceBlocker(systemSupportsIt: system, hasFullAccess: access, microphoneAllowed: microphone, installedLocale: locale, headroomBytes: memory)
        }
        #expect(blocker(system: true, access: true, microphone: true, locale: "tr_TR", memory: enough) == nil)
        #expect(blocker(system: false, access: false, microphone: false, locale: nil, memory: 1) == .systemTooOld)
        #expect(blocker(system: true, access: false, microphone: false, locale: nil, memory: 1) == .fullAccessOff)
        #expect(blocker(system: true, access: true, microphone: false, locale: nil, memory: 1) == .microphonePermissionMissing)
        #expect(blocker(system: true, access: true, microphone: true, locale: nil, memory: 1) == .languageModelMissing)
        #expect(blocker(system: true, access: true, microphone: true, locale: "tr_TR", memory: enough - 1) == .notEnoughMemory)
        #expect(blocker(system: true, access: true, microphone: true, locale: "tr_TR", memory: 0) == nil)
    }

    @Test func reportKeepsTheBlockerAndReadsOldReports() throws {
        let report: KeyboardReport = KeyboardReport(lastSeenAt: Date(timeIntervalSince1970: 0), hasFullAccess: true, touchSamples: 3, inPlaceBlocker: .languageModelMissing)
        let decoded: KeyboardReport = try JSONDecoder().decode(KeyboardReport.self, from: JSONEncoder().encode(report))
        #expect(decoded.inPlaceBlocker == .languageModelMissing)
        let old: Data = Data(#"{"lastSeenAt":0,"hasFullAccess":true}"#.utf8)
        #expect(try JSONDecoder().decode(KeyboardReport.self, from: old).inPlaceBlocker == nil)
    }

    @Test func settingsShowsTheReportedBlockerWithTheAppsMicrophoneFirst() {
        let seen: Date = Date(timeIntervalSince1970: 0)
        let model: KeyboardReport = KeyboardReport(lastSeenAt: seen, hasFullAccess: true, touchSamples: 0, inPlaceBlocker: .languageModelMissing)
        #expect(keyboardInPlaceBlockerShown(report: model, microphoneAllowed: true, voiceTypingAvailable: true) == .languageModelMissing)
        #expect(keyboardInPlaceBlockerShown(report: model, microphoneAllowed: false, voiceTypingAvailable: true) == .microphonePermissionMissing)
        #expect(keyboardInPlaceBlockerShown(report: KeyboardReport(lastSeenAt: seen, hasFullAccess: false), microphoneAllowed: true, voiceTypingAvailable: true) == .fullAccessOff)
        #expect(keyboardInPlaceBlockerShown(report: KeyboardReport(lastSeenAt: seen, hasFullAccess: true), microphoneAllowed: true, voiceTypingAvailable: true) == nil)
        #expect(keyboardInPlaceBlockerShown(report: nil, microphoneAllowed: true, voiceTypingAvailable: true) == nil)
        #expect(keyboardInPlaceBlockerShown(report: model, microphoneAllowed: true, voiceTypingAvailable: false) == nil)
        // The keyboard still says the microphone is missing, but the app now has it: nothing stale is shown.
        let staleMic: KeyboardReport = KeyboardReport(lastSeenAt: seen, hasFullAccess: true, touchSamples: 0, inPlaceBlocker: .microphonePermissionMissing)
        #expect(keyboardInPlaceBlockerShown(report: staleMic, microphoneAllowed: true, voiceTypingAvailable: true) == nil)
    }

    @Test func localePrefersRegionThenLanguageCountry() {
        let installed: [String] = ["en_GB", "en_US", "tr_TR", "nb-NO"]
        #expect(keyboardDictationLocale(languageCode: "en", installed: installed, regionCode: "GB") == "en_GB")
        #expect(keyboardDictationLocale(languageCode: "en", installed: installed, regionCode: "FI") == "en_US")
        #expect(keyboardDictationLocale(languageCode: "tr", installed: installed, regionCode: nil) == "tr_TR")
        #expect(keyboardDictationLocale(languageCode: "nb", installed: installed, regionCode: "NO") == "nb-NO")
        #expect(keyboardDictationLocale(languageCode: "fi", installed: installed, regionCode: "FI") == nil)
    }

    @Test func pcmDecodesLittleEndianInt16() {
        let data: Data = Data([0x00, 0x00, 0x00, 0x80, 0xFF, 0x7F, 0x00, 0x40, 0x01])
        #expect(keyboardPCMSamples(int16LittleEndian: data) == [0, -1, Float(32767) / 32768, 0.5])
    }

    @Test func textNeedsSpeechAndLength() {
        #expect(keyboardInPlaceText(raw: "  Merhaba   dünya \n yarın  ", capturedSeconds: 2, minimumSeconds: 0.25) == "Merhaba dünya\nyarın")
        #expect(keyboardInPlaceText(raw: "   ", capturedSeconds: 2, minimumSeconds: 0.25) == nil)
        #expect(keyboardInPlaceText(raw: "Hi", capturedSeconds: 0.1, minimumSeconds: 0.25) == nil)
    }
}

@Suite struct KeyboardVoiceLevelTests {
    @Test func levelMapsSilenceAndVoice() {
        #expect(keyboardVoiceLevel(samples: []) == 0)
        #expect(keyboardVoiceLevel(samples: [Float](repeating: 0, count: 100)) == 0)
        #expect(keyboardVoiceLevel(samples: [Float](repeating: 0.5, count: 100)) == 1)
        let quiet: Double = keyboardVoiceLevel(samples: [Float](repeating: 0.01, count: 100))
        #expect(quiet > 0.2 && quiet < 0.5)
    }

    @Test func historyKeepsTheNewest() {
        #expect(keyboardLevelHistory(history: [0.1, 0.2, 0.3], appending: 0.4, limit: 3) == [0.2, 0.3, 0.4])
        #expect(keyboardLevelHistory(history: [], appending: 0.4, limit: 3) == [0.4])
    }
}
