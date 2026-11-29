import KeyboardCore
import os
import SwiftUI
import UIKit

/// Yalnız hata türü ve dosya adı yazılır; yazılan ya da söylenen metin hiçbir zaman loglanmaz.
private let keyboardLogger: Logger = Logger(subsystem: "com.senoldogan.AINotepad.keyboard", category: "Keyboard")

/// Klavyenin kendi kabındaki ayarlar (Tam Erişim gerekmez): öğrenilen kelimeler, son emojiler, seçili dil.
private enum KeyboardLocalKey {
    /// The learned words before they were kept per language (migrated once into `learnedStore`, then removed).
    static let learnedWords: String = "keyboard.learnedWords"
    /// The learned words, per language (`KeyboardLearnedStore`, JSON).
    static let learnedStore: String = "keyboard.learnedStore"
    /// A stored learned-words value that could not be decoded, kept untouched.
    static let learnedStoreUnreadable: String = "keyboard.learnedStore.unreadable"
    static let recentEmoji: String = "keyboard.recentEmoji"
    static let languageIndex: String = "keyboard.languageIndex"
    static let skinTone: String = "keyboard.skinTone"
    /// The last "clear" stamps from the app this keyboard applied (seconds since 1970), so each applies once.
    static let learnedResetAppliedAt: String = "keyboard.learnedResetAppliedAt"
    static let emojiResetAppliedAt: String = "keyboard.emojiResetAppliedAt"
    static let touchResetAppliedAt: String = "keyboard.touchResetAppliedAt"
}

private let learnedWordLimit: Int = 500
/// How long a note after a dictation stays in the suggestion bar.
private let keyboardDictationNoteSeconds: TimeInterval = 4
private let recentEmojiLimit: Int = 32

/// Giriş tıklaması sesi için (`playInputClick`; yalnız Tam Erişim'le duyulur, kullanıcının Klavye Tıklamaları ayarına
/// uyar).
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool {
        true
    }
}

/// Gistsmith Klavye: Latin alfabeli diller için tam yazma klavyesi (Tam Erişim olmadan da çalışır), öneriler ve
/// kendiliğinden düzeltme, emoji; Tam Erişim'le sesle yazma (Gistsmith uygulaması dinler, bkz.
/// `KeyboardDictationCommand`) ve toplantı notlarından ekleme. Ağ kodu yoktur; yazılanlar hiçbir yere gönderilmez.
final class KeyboardViewController: UIInputViewController, KeyboardGridDelegate {
    let model: KeyboardModel = KeyboardModel()
    private let grid: KeyboardGridView = KeyboardGridView()
    private var topBar: UIHostingController<KeyboardTopBar>?
    private var panelHost: UIHostingController<KeyboardPanelView>?
    /// "Ask Gistsmith" over the keys while a question is answered and once it is (`KeyboardAskPanel`).
    private var askHost: UIHostingController<KeyboardAskPanel>?
    /// The dictation over the whole keyboard (`KeyboardDictationView`), from the start until its text is in the field.
    private var dictationHost: UIHostingController<KeyboardDictationView>?
    private var heightConstraint: NSLayoutConstraint?
    /// The suggestions waiting for typing to pause (`scheduleSuggestions`).
    private var pendingSuggestions: DispatchWorkItem?
    /// The suggestion bar's height (`keyboardTopBarHeight`): it gives up room when iOS makes the keyboard shorter.
    private var topBarHeightConstraint: NSLayoutConstraint?
    /// Ticks `model.frameDate` while a panel moves (`refreshFrameLink`).
    private var frameLink: CADisplayLink?
    private var bridge: KeyboardBridge?
    private var statusObserver: KeyboardSignalObserver?
    /// Gistsmith's voice level while it listens for this keyboard (the dictation panel moves with it).
    private var voiceLevelObserver: KeyboardSignalObserver?
    private var ticker: Timer?
    /// Hides `model.dictationNote`.
    private var noteTimer: Timer?
    private var config: KeyboardSharedConfig?
    private var languages: [KeyboardLanguage] = [.english]
    private var languageIndex: Int = 0
    private var page: KeyboardPage = .letters
    private var shift: KeyboardShiftState = .off
    private var lastShiftTap: Date = .distantPast
    private var lastSpaceTap: Date = .distantPast
    /// Son kendiliğinden düzeltme: hemen ardından silme düzeltmeyi geri alır.
    private var lastCorrection: (original: String, corrected: String, separator: String)?
    /// Bu alanda geri alınan düzeltmeler, dilin kapsamına göre (`keyboardLearningScope`).
    private var rejectedWords: [String: Set<String>] = [:]
    private var learnedStore: KeyboardLearnedStore = .empty
    private var personalWords: [String] = []
    private var shortcuts: [String: String] = [:]
    private var contactNames: [String] = []
    private let checker: UITextChecker = UITextChecker()
    /// The spelling dictionaries on this iPhone (`UITextChecker.availableLanguages`), read again whenever the keyboard
    /// appears: they change only in Settings, and the keys asked for them several times per keystroke.
    private lazy var checkerDictionaries: [String] = UITextChecker.availableLanguages
    /// The last word's spelling (`spelling(for:)`).
    private var spellingCache: KeyboardSpelling?
    /// Son kaydırmayla yazılan kelime: hemen ardından silme onu bütün siler; başka bir düzenleme unutturur.
    var lastSwipedWord: String?
    /// Kaydırmanın seçenekleri: öneri çubuğunda kalır, birine dokununca kelime onunla değişir.
    var swipeAlternatives: KeyboardSuggestions?
    /// The word the last swipe wrote, before the shift casing (`swipeChoice`).
    var lastSwipeChoice: String?
    /// A swiped word deleted whole, in that field: the next swipe writes another word when it would give this one again
    /// (`swipeChoice`). Any other edit, another field or one swipe forgets it.
    var rejectedSwipe: (word: String, documentID: UUID?)?
    /// Gistsmith'e son soru ve cevabı (`ask.json`, `ask-answer.json`).
    var askCommand: KeyboardAskCommand?
    var askAnswer: KeyboardAskAnswer?
    var askObserver: KeyboardSignalObserver?
    /// A question asked directly (`KeyboardAskRoute.direct`): its state (the strip shows it instead of the shared files'),
    /// the running request and the question (for "Open in Gistsmith" after a failure).
    var directAskState: KeyboardAskState?
    var directAsk: Task<Void, Never>?
    var directQuestion: String?
    /// Klavyenin son komutu (`command.json`): klavye yeniden açılınca da okunur.
    private var lastCommand: KeyboardDictationCommand?
    var status: KeyboardDictationStatus?
    /// Dictation inside the keyboard when Gistsmith's session is not live (iOS 26+): nothing opens.
    private let inPlace: KeyboardInPlaceDictation = KeyboardInPlaceDictation()
    /// In-place dictation failed to start while the keyboard was shown: until it hides, taps go to Gistsmith.
    private var inPlaceUnavailable: Bool = false
    /// A start waits for the first read of the installed dictation models (`startDictation`).
    private var awaitsInPlaceModels: Bool = false
    /// A key tapped in the dictation panel: done once the dictation's text is in (or it ended without text).
    private var pendingDictationKey: (key: KeyboardDictationKey, requestID: UUID)?
    /// Live typing: the dictation shown in its own field (`documentID`) as marked text while Gistsmith listens; `prefix`
    /// is the space decided before the first words were marked, `shown` the marked text now in the field and `heard` the
    /// dictation's whole transcript it was made from (with any words already sent).
    private var liveTyping: (requestID: UUID, documentID: UUID, prefix: String, shown: String, heard: String)?
    /// Live typing whose message was sent (the field emptied with the words in it): the dictation goes on into the same
    /// field, and `sent` (the transcript at the send) is left out of what it shows and inserts (`keyboardMicStateAfterSent`).
    private var sentDictation: (requestID: UUID, documentID: UUID, sent: String)?
    /// The in-place dictation whose microphone was interrupted or failed: it finished with what was heard, and the bar
    /// says so when its text goes in.
    private var captureLostRequestID: UUID?
    /// Eklenen son dikte: aynı metin ikinci kez eklenmez.
    private var insertedRequestID: UUID?
    /// The finished dictation being translated ("Söylediğimi çevir"), or whose translation failed (`model.translation`
    /// says which): its text goes in once translated, or untranslated only when the user asks.
    private var translation: (requestID: UUID, task: Task<Void, Never>)?
    /// The last dictation the keyboard saw finish, or still running when it hid: offered with "Paste dictation" when it did
    /// not go in (`keyboardPastableDictation`). In the App Group only while the keyboard is hidden (`storeKeptDictation`).
    private var heardDictation: KeyboardHeardDictation?
    /// The field the dictation behind "Dictation added · Undo" went into: Undo acts only there.
    private var insertedDictationDocumentID: UUID?
    private var haptics: UIImpactFeedbackGenerator?
    /// The strength `haptics` was made for.
    private var hapticStrength: KeyboardHapticStrength = .off
    /// Mekanik klavye sesleri (yalnız mod açıkken yüklenir).
    private lazy var mechanicalSounds: KeyboardSoundPack = KeyboardSoundPack(bundle: Bundle(for: KeyboardViewController.self))
    private let defaults: UserDefaults = .standard

    private var language: KeyboardLanguage {
        languages[min(languageIndex, languages.count - 1)]
    }

    /// Cihaz içi dikte (`DictationTranscriber`) iOS 26 ister.
    private var isVoiceSupportedBySystem: Bool {
        if #available(iOS 26, *) {
            true
        } else {
            false
        }
    }

    // MARK: Yaşam döngüsü

    override func loadView() {
        let input: KeyboardInputView = KeyboardInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 260), inputViewStyle: .keyboard)
        input.allowsSelfSizing = true
        inputView = input
        view = input
    }

    /// iOS holds touches near the screen edges (back swipe at the sides, the Home indicator below) while it decides whether
    /// they start a system gesture: the keyboard asks it to let its own touches through first. Keyboard extensions may not
    /// be granted this, so the keys also react from hit-testing (`KeyboardGridView.hitTest`).
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        // Açık/koyu tema klavye göründükten sonra da gelebilir (ilk yerleşimde ya da sistem teması değişince).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _: UITraitCollection) in
            controller.refreshForField()
        }
        learnedStore = loadLearnedStore()
        // Next run loop: the change may come from inside an insert that is itself handling the mic state.
        inPlace.onUnavailable = { [weak self] (_: UUID) in
            DispatchQueue.main.async {
                guard let self else {
                    return
                }
                self.inPlaceUnavailable = true
                self.startDictation(sessionIsLive: self.currentSessionIsLive())
            }
        }
        inPlace.onLevel = { [weak self] (level: Double) in
            guard let self else {
                return
            }
            self.model.voiceLevels = keyboardLevelHistory(history: self.model.voiceLevels, appending: level, limit: keyboardVoiceLevelHistoryLimit)
        }
        inPlace.onChange = { [weak self] in
            DispatchQueue.main.async {
                self?.refreshMicState()
            }
        }
        inPlace.onCaptureLost = { [weak self] (requestID: UUID) in
            self?.captureLostRequestID = requestID
        }
        model.recentEmoji = defaults.stringArray(forKey: KeyboardLocalKey.recentEmoji) ?? []
        model.skinTone = KeyboardSkinTone(rawValue: defaults.string(forKey: KeyboardLocalKey.skinTone) ?? "") ?? .none
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.delegate = self
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let height: NSLayoutConstraint = view.heightAnchor.constraint(equalToConstant: keyboardHeight())
        height.priority = .required - 1
        height.isActive = true
        heightConstraint = height
        installHosts()
        // Sözlüğün tamamlanışı XPC yanıt kuyruğunda gelir: ana kuyruğa geçilir (bkz. `keyboardMainQueueHandler`).
        requestSupplementaryLexicon(completion: keyboardMainQueueHandler { [weak self] (lexicon: UILexicon) in
            self?.apply(lexicon: lexicon)
        })
    }

    /// Puts the SwiftUI parts (suggestion bar, panels, Ask, dictation) on the keyboard; nothing happens when they are
    /// already there. Called when the view loads and each time the keyboard appears again (`removeHosts`).
    private func installHosts() {
        guard topBar == nil else {
            return
        }
        let actions: KeyboardActions = makeActions()
        let top: UIHostingController<KeyboardTopBar> = UIHostingController(rootView: KeyboardTopBar(model: model, actions: actions))
        let panel: UIHostingController<KeyboardPanelView> = UIHostingController(rootView: KeyboardPanelView(model: model, actions: actions))
        let dictation: UIHostingController<KeyboardDictationView> = UIHostingController(rootView: KeyboardDictationView(model: model, actions: actions))
        let ask: UIHostingController<KeyboardAskPanel> = UIHostingController(rootView: KeyboardAskPanel(model: model, actions: actions))
        for host in [top.view, panel.view, dictation.view, ask.view] {
            host?.backgroundColor = .clear
            host?.tintColor = model.brand.tint
            host?.translatesAutoresizingMaskIntoConstraints = false
        }
        top.sizingOptions = []
        panel.sizingOptions = []
        dictation.sizingOptions = []
        ask.sizingOptions = []
        addChild(top)
        addChild(panel)
        addChild(dictation)
        addChild(ask)
        // Below the keys: the bar, the panels and Ask; above them: the dictation, which covers the whole keyboard.
        view.insertSubview(top.view, belowSubview: grid)
        view.insertSubview(panel.view, belowSubview: grid)
        view.insertSubview(ask.view, belowSubview: grid)
        view.addSubview(dictation.view)
        ask.view.isHidden = true
        dictation.view.isHidden = true
        top.didMove(toParent: self)
        panel.didMove(toParent: self)
        dictation.didMove(toParent: self)
        ask.didMove(toParent: self)
        askHost = ask
        topBar = top
        panelHost = panel
        dictationHost = dictation
        let topBarHeight: NSLayoutConstraint = top.view.heightAnchor.constraint(equalToConstant: topBarPreferredHeight())
        topBarHeightConstraint = topBarHeight
        NSLayoutConstraint.activate([
            top.view.topAnchor.constraint(equalTo: view.topAnchor),
            top.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            top.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBarHeight,
            grid.topAnchor.constraint(equalTo: top.view.bottomAnchor),
            panel.view.topAnchor.constraint(equalTo: top.view.bottomAnchor),
            panel.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ask.view.topAnchor.constraint(equalTo: top.view.bottomAnchor),
            ask.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ask.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ask.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            dictation.view.topAnchor.constraint(equalTo: view.topAnchor),
            dictation.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dictation.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dictation.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Takes the SwiftUI parts off the hidden keyboard. iOS makes a new keyboard controller for almost every appearance,
    /// and SwiftUI's focus records kept a hosting view that was still in the old keyboard's view tree: that hosting view
    /// kept its layout engine, the engine the whole old keyboard (keys, panels, model), so every appearance added about
    /// 1 MB until iOS ended the keyboard for its memory limit. Out of the tree, the old views go with their controller.
    private func removeHosts() {
        let hosts: [UIViewController] = [topBar, panelHost, askHost, dictationHost].compactMap { $0 }
        for host in hosts {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
        topBar = nil
        panelHost = nil
        askHost = nil
        dictationHost = nil
        topBarHeightConstraint = nil
    }

    private func apply(lexicon: UILexicon) {
        var shortcuts: [String: String] = [:]
        var names: [String] = []
        for entry in lexicon.entries {
            if entry.userInput == entry.documentText {
                names.append(entry.documentText)
            } else {
                shortcuts[entry.userInput] = entry.documentText
            }
        }
        self.shortcuts = shortcuts
        contactNames = names
        rebuildPersonalWords()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        installHosts()
        connectBridge()
        restoreKeptDictation()
        rejectedWords = [:]
        lastCorrection = nil
        checkerDictionaries = UITextChecker.availableLanguages
        spellingCache = nil
        refreshAll()
        if hasFullAccess, KeyboardInPlaceDictation.isSupportedBySystem {
            Task { [weak self] in
                await self?.inPlace.refreshInstalledLocales()
                // The models are known now: the report says whether, and why not, the keyboard dictates in place.
                if let self, let bridge = self.bridge {
                    self.publishReport(bridge: bridge)
                }
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // The proxy still points at the field: the marked words are taken out before the field would keep them as text.
        // If the keyboard comes back to the same field, live typing starts over with everything heard by then.
        clearLiveTyping()
        model.isLiveTyping = false
        _ = grid.finishTouchLearning()
        if let bridge {
            publishReport(bridge: bridge)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Now in a window: a panel that is already moving (dictation started before the keyboard came back) gets frames,
        // and one that finished meanwhile (an answer written out while away) shows its current state.
        model.frameDate = Date()
        refreshFrameLink()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        frameLink?.invalidate()
        frameLink = nil
        statusObserver?.cancel()
        statusObserver = nil
        voiceLevelObserver?.cancel()
        voiceLevelObserver = nil
        askObserver?.cancel()
        askObserver = nil
        model.isAsking = false
        ticker?.invalidate()
        ticker = nil
        model.panel = .none
        // The microphone closes with the keyboard. An unfinished in-place dictation is kept for "Paste dictation" (never
        // put into a field by itself), as is a finished one that did not go in.
        keepUnfinishedDictation()
        inPlace.tearDown()
        sentDictation = nil
        captureLostRequestID = nil
        storeKeptDictation()
        inPlaceUnavailable = false
        awaitsInPlaceModels = false
        pendingDictationKey = nil
        dropTranslation()
        removeHosts()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // iOS can give the keyboard less height than it asked for: the bar shrinks with it, the keys take the rest.
        let barHeight: CGFloat = keyboardTopBarHeight(
            available: view.bounds.height, preferredKeyboard: keyboardHeight(), preferredBar: topBarPreferredHeight()
        )
        if let topBarHeightConstraint, topBarHeightConstraint.constant != barHeight {
            topBarHeightConstraint.constant = barHeight
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] (_: any UIViewControllerTransitionCoordinatorContext) in
            self?.refreshLayout(size: size)
        })
    }

    override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        // Another field while live typing: the field that was left already kept the words heard so far (UIKit commits
        // marked text when focus moves) and this proxy cannot reach it. The dictation stops there, so the rest is not
        // offered again in the new field. The same field emptied with the words in it: the message was sent, and the
        // dictation goes on into a fresh one.
        switch liveTypingChange() {
        case .sent:
            continueAfterSend()
        case .leftField:
            stopLiveTyping()
        case .inPlace, .moved, nil:
            break
        }
        if liveTyping == nil, let sent = sentDictation, currentDocumentID() != sent.documentID {
            stopLiveTyping()
        }
        // Undo belongs to the field the dictation went into.
        if model.insertedDictation != nil, currentDocumentID() != insertedDictationDocumentID {
            model.insertedDictation = nil
        }
        // Alan değişti ya da metin dışarıdan değişti: yalnız alana bağlı durum yenilenir (sözlük ve ayarlar açılışta).
        // The suggestions after a pause, as for a key: some apps report each typed character back as a text change.
        scheduleSuggestions()
        refreshForField()
    }

    override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        // The user tapped elsewhere in the field while live typing: the host kept the words heard so far where they were,
        // so the dictation stops instead of writing them again at the new place. An emptied field is a sent message: the
        // dictation goes on.
        switch liveTypingChange() {
        case .sent:
            continueAfterSend()
        case .moved, .leftField:
            stopLiveTyping()
        case .inPlace, nil:
            break
        }
        lastCorrection = nil
        scheduleSuggestions()
    }

    // MARK: Paylaşılan durum

    /// Tam Erişim varsa App Group'a bağlanır: ayarlar, sözlük, toplantılar ve sesle yazma durumu okunur, son görülme
    /// yazılır. Tam Erişim yoksa klavye yalnız kendi kabıyla çalışır.
    private func connectBridge() {
        model.hasFullAccess = hasFullAccess
        guard hasFullAccess else {
            bridge = nil
            config = nil
            model.meetings = nil
            languages = defaultKeyboardLanguages(preferredLanguages: Locale.preferredLanguages)
            return
        }
        if bridge == nil {
            do {
                bridge = try KeyboardBridge(containerURL: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: keyboardAppGroupIdentifier))
            } catch {
                keyboardLogger.error("Keyboard App Group unavailable: \(String(describing: error), privacy: .public)")
            }
        }
        guard let bridge else {
            languages = defaultKeyboardLanguages(preferredLanguages: Locale.preferredLanguages)
            return
        }
        // Okunamayan dosya (cihaz kilitli, ilk kurulum, eski biçim) loglanır; klavye yazmayı sürdürür, o dosyanın
        // özelliği (ayarlar, toplantılar, sesle yazma durumu) bir sonraki açılışta yeniden okunur.
        config = readShared(KeyboardSharedConfig.self, file: .config, bridge: bridge)
        model.brand = KeyboardBrand(theme: config?.theme ?? .ember)
        model.accountSignedIn = config?.accountSignedIn ?? true
        for host in [topBar?.view, panelHost?.view, dictationHost?.view, askHost?.view] {
            host?.tintColor = model.brand.tint
        }
        applyAppResets(bridge: bridge)
        model.meetings = config?.meetingNotesEnabled == true ? (readShared(KeyboardMeetingSnapshot.self, file: .meetings, bridge: bridge)?.meetings ?? []) : nil
        status = readShared(KeyboardDictationStatus.self, file: .status, bridge: bridge)
        lastCommand = readShared(KeyboardDictationCommand.self, file: .command, bridge: bridge)
        askCommand = readShared(KeyboardAskCommand.self, file: .askCommand, bridge: bridge)
        askAnswer = readShared(KeyboardAskAnswer.self, file: .askAnswer, bridge: bridge)
        if askObserver == nil {
            askObserver = KeyboardSignalObserver(signal: .askAnswer) { [weak self] in
                self?.askAnswerChanged()
            }
        }
        languages = config.map { $0.languages.isEmpty ? [.english] : $0.languages } ?? defaultKeyboardLanguages(preferredLanguages: Locale.preferredLanguages)
        publishReport(bridge: bridge)
        if statusObserver == nil {
            statusObserver = KeyboardSignalObserver(signal: .status) { [weak self] in
                self?.statusChanged()
            }
        }
        if voiceLevelObserver == nil {
            voiceLevelObserver = KeyboardSignalObserver(signal: .voiceLevel) { [weak self] in
                self?.voiceLevelChanged()
            }
        }
        refreshHaptics()
    }

    /// Tells the app the keyboard is there, whether it has Full Access and how many taps adaptive touch has learned from.
    private func publishReport(bridge: KeyboardBridge) {
        do {
            let blocker: KeyboardInPlaceBlocker? = keyboardInPlaceBlocker(
                systemSupportsIt: KeyboardInPlaceDictation.isSupportedBySystem, hasFullAccess: hasFullAccess,
                microphoneAllowed: config?.microphoneAllowed == true, installedLocale: inPlace.locale(languageCode: voiceLanguageCode()),
                headroomBytes: UInt64(os_proc_available_memory())
            )
            try bridge.write(
                KeyboardReport(lastSeenAt: Date(), hasFullAccess: hasFullAccess, touchSamples: grid.learnedTouchSamples, inPlaceBlocker: blocker), file: .report
            )
            bridge.post(.report)
        } catch {
            keyboardLogger.error("Keyboard report write failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The key-press generator for the chosen strength, made and prepared once per change (nil when off).
    private func refreshHaptics() {
        let strength: KeyboardHapticStrength = typingOptions().haptics
        guard strength != hapticStrength || (haptics == nil && strength != .off) else {
            return
        }
        hapticStrength = strength
        switch strength {
        case .off:
            haptics = nil
        case .light:
            haptics = UIImpactFeedbackGenerator(style: .light)
        case .medium:
            haptics = UIImpactFeedbackGenerator(style: .medium)
        case .strong:
            haptics = UIImpactFeedbackGenerator(style: .heavy)
        }
        haptics?.prepare()
    }

    private func typingOptions() -> KeyboardTypingOptions {
        config?.typingOptions ?? .standard
    }

    private func typingExtras() -> KeyboardTypingExtras {
        config?.typingExtras ?? .standard
    }

    /// Applies the app's "Clear emoji history" and "Delete learned words" stamps (each once), then tells the app what
    /// the keyboard has learned (Full Access only; the file never leaves the iPhone).
    private func applyAppResets(bridge: KeyboardBridge) {
        applyResetStamps()
        grid.adaptiveTouchEnabled = typingExtras().adaptsTouch
        publishLearnedWords(bridge: bridge)
    }

    private func applyResetStamps() {
        let extras: KeyboardTypingExtras = typingExtras()
        if keyboardResetIsPending(clearedAt: extras.learnedWordsClearedAt, appliedAt: appliedStamp(KeyboardLocalKey.learnedResetAppliedAt)),
           let stamp = extras.learnedWordsClearedAt {
            learnedStore = .empty
            saveLearnedStore()
            defaults.set(stamp.timeIntervalSince1970, forKey: KeyboardLocalKey.learnedResetAppliedAt)
            rebuildPersonalWords()
        }
        if keyboardResetIsPending(clearedAt: extras.touchLearningClearedAt, appliedAt: appliedStamp(KeyboardLocalKey.touchResetAppliedAt)),
           let stamp = extras.touchLearningClearedAt {
            grid.resetTouchLearning()
            defaults.set(stamp.timeIntervalSince1970, forKey: KeyboardLocalKey.touchResetAppliedAt)
        }
        if keyboardResetIsPending(clearedAt: extras.emojiHistoryClearedAt, appliedAt: appliedStamp(KeyboardLocalKey.emojiResetAppliedAt)),
           let stamp = extras.emojiHistoryClearedAt {
            model.recentEmoji = []
            defaults.set(model.recentEmoji, forKey: KeyboardLocalKey.recentEmoji)
            defaults.set(stamp.timeIntervalSince1970, forKey: KeyboardLocalKey.emojiResetAppliedAt)
        }
    }

    private func appliedStamp(_ key: String) -> Date? {
        defaults.object(forKey: key) == nil ? nil : Date(timeIntervalSince1970: defaults.double(forKey: key))
    }

    private func publishLearnedWords(bridge: KeyboardBridge) {
        do {
            try bridge.write(KeyboardLearnedWords(words: keyboardLearnedWordsAll(in: learnedStore), updatedAt: Date()), file: .learnedWords)
        } catch {
            keyboardLogger.error("Keyboard learned words write failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func statusChanged() {
        guard let bridge else {
            return
        }
        status = readShared(KeyboardDictationStatus.self, file: .status, bridge: bridge)
        // Gistsmith may have kept a dictation that a microphone interruption cut short.
        restoreKeptDictation()
        refreshMicState()
    }

    /// Gistsmith published how loud the voice is: added to the panel's levels while that dictation is listening here
    /// (the keyboard's own capture reports its levels itself).
    private func voiceLevelChanged() {
        guard let bridge, inPlace.dictation == nil, case .listening = model.micState,
              let sample = readShared(KeyboardVoiceLevelSample.self, file: .voiceLevel, bridge: bridge),
              sample.requestID == status?.dictation?.requestID
        else {
            return
        }
        model.voiceLevels = keyboardLevelHistory(history: model.voiceLevels, appending: sample.level, limit: keyboardVoiceLevelHistoryLimit)
    }

    func readShared<Value: Decodable>(_ type: Value.Type, file: KeyboardSharedFile, bridge: KeyboardBridge) -> Value? {
        do {
            return try bridge.read(type, file: file)
        } catch {
            keyboardLogger.error("Keyboard shared file read failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func rebuildPersonalWords() {
        let learned: [String] = keyboardLearnedWords(in: learnedStore, language: language, perLanguage: typingChoices().learnPerLanguage)
        personalWords = keyboardVocabularyWords(terms: (config?.vocabulary ?? []) + learned + contactNames)
    }

    /// The learned words from the keyboard's own storage; words saved before they were kept per language move into the
    /// store once, as shared words (their language is unknown), so none is lost.
    private func loadLearnedStore() -> KeyboardLearnedStore {
        if let data = defaults.data(forKey: KeyboardLocalKey.learnedStore) {
            do {
                return try JSONDecoder().decode(KeyboardLearnedStore.self, from: data)
            } catch {
                // Never overwrite what cannot be read: the raw data is kept under another key (once) before learning starts anew.
                keyboardLogger.error("Keyboard learned store decode failed: \(String(describing: error), privacy: .public)")
                if defaults.data(forKey: KeyboardLocalKey.learnedStoreUnreadable) == nil {
                    defaults.set(data, forKey: KeyboardLocalKey.learnedStoreUnreadable)
                }
                return .empty
            }
        }
        let migrated: KeyboardLearnedStore = keyboardLearnedStoreMigrating(legacyWords: defaults.stringArray(forKey: KeyboardLocalKey.learnedWords) ?? [])
        learnedStore = migrated
        if saveLearnedStore() {
            defaults.removeObject(forKey: KeyboardLocalKey.learnedWords)
        }
        return migrated
    }

    /// Writes the learned words; false (logged) when they could not be encoded.
    @discardableResult
    private func saveLearnedStore() -> Bool {
        do {
            defaults.set(try JSONEncoder().encode(learnedStore), forKey: KeyboardLocalKey.learnedStore)
            return true
        } catch {
            keyboardLogger.error("Keyboard learned store encode failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    private func typingChoices() -> KeyboardTypingChoices {
        typingOptions().typingChoices
    }

    /// The corrections undone in this field for the language being typed.
    private func rejectedWordsNow() -> Set<String> {
        rejectedWords[keyboardLearningScope(language: language, perLanguage: typingChoices().learnPerLanguage)] ?? []
    }

    private func reject(word: String) {
        rejectedWords[keyboardLearningScope(language: language, perLanguage: typingChoices().learnPerLanguage), default: []].insert(word)
    }

    // MARK: Yenileme

    private func refreshAll() {
        languageIndex = min(defaults.integer(forKey: KeyboardLocalKey.languageIndex), max(0, languages.count - 1))
        model.showsMicrophone = isVoiceSupportedBySystem
        // Sistemin dikte tuşu yalnız kendi sesle yazmamız kullanılabilirken kapatılır. Değer yalnız değişince yazılır:
        // her atama sistemin girişi yeniden eşlemesine ve yeni bir `textDidChange`'e yol açar.
        let wantsOwnDictation: Bool = isVoiceSupportedBySystem && hasFullAccess
        if hasDictationKey != wantsOwnDictation {
            hasDictationKey = wantsOwnDictation
        }
        rebuildPersonalWords()
        refreshAskState()
        refreshMicState()
        refreshSuggestions()
        refreshForField()
    }

    private func refreshForField() {
        let isDark: Bool = textDocumentProxy.keyboardAppearance == .dark || view.traitCollection.userInterfaceStyle == .dark
        if model.isDark != isDark {
            model.isDark = isDark
        }
        refreshShift()
        refreshLayout(size: view.bounds.size)
    }

    func refreshLayout(size: CGSize) {
        // Set only when it changes: a new constant lays the keyboard out again and can make iOS resize it in the app.
        let height: CGFloat = keyboardHeight()
        if let heightConstraint, heightConstraint.constant != height {
            heightConstraint.constant = height
        }
        let isLandscape: Bool = size.width > size.height && size.width > 500 && traitCollection.verticalSizeClass == .compact
        let showsGlobe: Bool = needsInputModeSwitchKey
        let options: KeyboardLayoutOptions = KeyboardLayoutOptions(
            showsGlobe: showsGlobe, showsMicrophone: model.showsMicrophone, showsLanguage: languages.count > 1, field: fieldKind(),
            microphoneSide: typingOptions().microphoneSide, showsCommaPeriod: typingChoices().commaPeriodKeys
        )
        let layout: KeyboardLetterLayout = typingExtras().layout(for: language)
        let showsBar: Bool = showsDictationBar()
        if model.isDictationBar != showsBar {
            model.isDictationBar = showsBar
        }
        let pad: KeyboardNumberPadKind? = showsBar ? nil : numberPadKind()
        let rows: [[KeyboardKey]]
        if showsBar {
            rows = keyboardDictationBarRows(showsGlobe: showsGlobe)
        } else if let pad {
            rows = keyboardNumberPadRows(kind: pad, showsGlobe: showsGlobe, decimalSeparator: Locale.current.decimalSeparator ?? ".")
        } else {
            rows = keyboardRows(language: language, layout: layout, page: page, options: options)
        }
        let isListening: Bool
        switch model.micState {
        case .listening, .finishing, .starting:
            isListening = true
        default:
            isListening = false
        }
        grid.update(model: KeyboardGridModel(
            rows: rows, language: language, layout: layout, page: page, shift: shift, returnTitle: returnTitle(), returnIsProminent: returnTitle() != nil,
            isDark: model.isDark, isLandscape: isLandscape, isMicrophoneActive: isListening,
            allowsSwipe: !showsBar && pad == nil && page == .letters && !model.isAsking && (config?.swipeTyping ?? true) && textCheckerLanguage(for: language) != nil,
            brand: model.brand, showsKeyPopups: typingOptions().keyPopups, quickAccents: typingChoices().quickAccents,
            isNumberPad: pad != nil
        ))
        let coversKeys: Bool = dictationCoversKeys(model.micState)
        // The question's answer covers the keys while the microphone is idle (the strip above shows the question).
        let showsAsk: Bool = !model.isAsking && model.askState != .idle && model.panel == .none && !coversKeys && micIsIdle()
        grid.isHidden = model.panel != .none || coversKeys || showsAsk
        askHost?.view.isHidden = !showsAsk
        refreshFrameLink()
        panelHost?.view.isHidden = model.panel == .none || coversKeys
        topBar?.view.isHidden = coversKeys
        dictationHost?.view.isHidden = !coversKeys
    }

    /// Runs the display link while a panel moves: the dictation panel (field and timer), and the Ask panel while it waits
    /// or writes the answer out. Stopped otherwise and while the keyboard is off screen. Called on every change that can
    /// start a motion (layout, dictation state, translation); each frame stops it once nothing moves.
    func refreshFrameLink() {
        guard panelNeedsFrames() else {
            let wasRunning: Bool = frameLink != nil
            frameLink?.invalidate()
            frameLink = nil
            // The last frame: what a shown panel draws now is final (an answer that arrived while the link was off, or a
            // reveal cut short, is shown whole).
            if wasRunning || askHost?.view.isHidden == false {
                model.frameDate = Date()
            }
            return
        }
        guard frameLink == nil else {
            return
        }
        model.frameDate = Date()
        let link: CADisplayLink = CADisplayLink(target: KeyboardFrameTarget(owner: self), selector: #selector(KeyboardFrameTarget.tick(_:)))
        // With Reduce Motion the panels stand still: only the dictation timer needs the time, once a second.
        link.preferredFrameRateRange = UIAccessibility.isReduceMotionEnabled
            ? CAFrameRateRange(minimum: 1, maximum: 2, preferred: 1)
            : CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        frameLink = link
    }

    fileprivate func frameTick() {
        model.frameDate = Date()
        if !panelNeedsFrames() {
            refreshFrameLink()
        }
    }

    private func panelNeedsFrames() -> Bool {
        guard view.window != nil else {
            return false
        }
        // The dictation panel while it moves: starting, listening, finishing (timer and field), or translating. A finished
        // or failed panel stands still.
        if dictationCoversKeys(model.micState) {
            if model.translation == .translating {
                return true
            }
            switch model.micState {
            case .starting, .listening, .finishing:
                return true
            case .finished, .failed, .needsFullAccess, .idle:
                return false
            }
        }
        guard askHost?.view.isHidden == false else {
            return false
        }
        switch model.askState {
        case .awaitingApp, .answering:
            return true
        case .answered(let answer):
            guard let arrivedAt = model.askAnswerArrivedAt else {
                return false
            }
            let words: Int = answer.split(whereSeparator: \.isWhitespace).count
            return Date().timeIntervalSince(arrivedAt) < Double(words) / keyboardAnswerRevealWordsPerSecond + 0.2
        case .idle, .failed, .notDelivered:
            return false
        }
    }

    /// The microphone is idle (as the top bar's question strip requires).
    private func micIsIdle() -> Bool {
        if case .idle = model.micState {
            return true
        }
        return model.micState == .needsFullAccess
    }

    /// The keyboard's height: shorter while the compact dictation panel covers the keys, shortest as the dictation bar
    /// (the suggestion bar with Voice type, and one row of keys).
    private func keyboardHeight() -> CGFloat {
        if dictationCoversKeys(model.micState) {
            return traitCollection.verticalSizeClass == .compact ? 150 : 166
        }
        let style: KeyboardKeyStyle = traitCollection.verticalSizeClass == .compact ? keyboardLandscapeKeyStyle : keyboardPortraitKeyStyle
        return topBarPreferredHeight() + keyboardKeysHeight(style: style, rows: showsDictationBar() ? 1 : 4)
    }

    private func topBarPreferredHeight() -> CGFloat {
        keyboardTopBarPreferredHeight
    }

    /// The dictation bar instead of the keys (Settings › Keyboard; not while a question is typed or answered, or a panel
    /// is open: they need the full height).
    private func showsDictationBar() -> Bool {
        keyboardShowsDictationBar(
            mode: typingOptions().mode ?? .full, voiceTypingAvailable: model.showsMicrophone, isAsking: model.isAsking || model.askState != .idle,
            panelIsOpen: model.panel != .none
        )
    }

    /// The number pad the field asks for (digits, decimal, phone), nil for every other field. The question field of Ask
    /// takes letters. (iOS never shows a third-party keyboard in a secure field, so a password needs no case here.)
    private func numberPadKind() -> KeyboardNumberPadKind? {
        guard !model.isAsking else {
            return nil
        }
        switch textDocumentProxy.keyboardType {
        case .numberPad, .asciiCapableNumberPad:
            return .digits
        case .decimalPad:
            return .decimal
        case .phonePad:
            return .phone
        default:
            return nil
        }
    }

    private func fieldKind() -> KeyboardFieldKind {
        switch textDocumentProxy.keyboardType {
        case .emailAddress:
            .email
        case .URL, .webSearch:
            .url
        default:
            .text
        }
    }

    private func returnTitle() -> String? {
        // Soru alanındayken dönüş tuşu soruyu gönderir.
        if model.isAsking {
            return String(localized: "Sor")
        }
        return switch textDocumentProxy.returnKeyType {
        case .go: String(localized: "Git")
        case .search, .google, .yahoo: String(localized: "Ara")
        case .send: String(localized: "Gönder")
        case .done: String(localized: "Bitti")
        case .next: String(localized: "Sonraki")
        case .continue: String(localized: "Devam")
        case .join: String(localized: "Katıl")
        default: nil
        }
    }

    private func autocapitalization() -> KeyboardAutocapitalization {
        // Alan türü bildirmiyorsa cümle başı (sistem klavyesinin varsayılanı).
        switch textDocumentProxy.autocapitalizationType ?? .sentences {
        case UITextAutocapitalizationType.none: .none
        case .words: .words
        case .allCharacters: .allCharacters
        default: .sentences
        }
    }

    private func fieldTraits() -> KeyboardFieldTraits {
        let numericTypes: [UIKeyboardType] = [.numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad, .namePhonePad, .numbersAndPunctuation]
        return KeyboardFieldTraits(
            autocorrectionDisabled: textDocumentProxy.autocorrectionType == .no,
            contentType: textDocumentProxy.textContentType?.rawValue,
            isNumeric: numericTypes.contains(textDocumentProxy.keyboardType ?? .default),
            isSecure: textDocumentProxy.isSecureTextEntry == true
        )
    }

    private func refreshShift() {
        guard shift != .locked else {
            return
        }
        let wanted: Bool = page == .letters && typingOptions().autoCapitalization && keyboardShouldCapitalize(contextBefore: textDocumentProxy.documentContextBeforeInput ?? "", rule: autocapitalization())
        shift = wanted ? .once : .off
    }

    /// The focused field's identifier, or nil when the host has none. UIKit declares
    /// `UITextDocumentProxy.documentIdentifier` non-optional, but the proxy can return nil (seen between fields and
    /// while the keyboard is torn down); reading it through the Swift getter then traps in
    /// `UUID._unconditionallyBridgeFromObjectiveC`. Reading it as an Objective-C object keeps the nil.
    func currentDocumentID() -> UUID? {
        guard let proxy = textDocumentProxy as? NSObject else {
            return nil
        }
        return proxy.value(forKey: "documentIdentifier") as? UUID
    }

    /// The dictation state as the keyboard shows it. After a sent message only the words said since count
    /// (`keyboardMicStateAfterSent`); a sent dictation that finished with nothing new ends here, so neither its text nor
    /// the words already sent come back.
    private func currentMicState() -> KeyboardMicState {
        if let sent = sentDictation, sent.requestID != dictationStatus?.dictation?.requestID {
            sentDictation = nil
        }
        let state: KeyboardMicState = keyboardMicState(
            hasFullAccess: hasFullAccess, status: dictationStatus, lastCommand: dictationCommand, documentID: currentDocumentID(), now: Date()
        )
        guard let sent = sentDictation else {
            return state
        }
        let shown: KeyboardMicState = keyboardMicStateAfterSent(state, sent: sent.sent)
        guard case .finished(let text, _) = shown, text.isEmpty else {
            return shown
        }
        sentDictation = nil
        acknowledge(requestID: sent.requestID)
        return keyboardMicState(
            hasFullAccess: hasFullAccess, status: dictationStatus, lastCommand: dictationCommand, documentID: currentDocumentID(), now: Date()
        )
    }

    private func refreshMicState() {
        let state: KeyboardMicState = currentMicState()
        if model.micState != state {
            model.micState = state
        }
        let isPolishing: Bool = dictationStatus?.dictation?.polish == .polishing
        if model.isPolishing != isPolishing {
            model.isPolishing = isPolishing
        }
        updateTranslation(state: state)
        // A finished dictation that is translated keeps the panel: its translation starts before the keys would come back.
        if case .finished(let text, true) = state, let requestID = dictationStatus?.dictation?.requestID, insertedRequestID != requestID,
           !keyboardStatusHasOrphanedText(status: status, now: Date()) {
            _ = beginTranslation(text: text, requestID: requestID)
        }
        transitionKeysIfNeeded()
        refreshFrameLink()
        applyLiveTyping(state: state)
        if dictationCoversKeys(state) {
            if model.dictationStartedAt == nil {
                model.dictationStartedAt = Date()
                model.voiceLanguageName = voiceLanguageName()
            }
        } else if model.dictationStartedAt != nil {
            model.dictationStartedAt = nil
        }
        // The voice field starts from silence on every dictation.
        if case .listening = state {} else if !model.voiceLevels.isEmpty {
            model.voiceLevels = []
        }
        // Uygulama kapandı ya da oturum bitti ama metin dosyada kaldı: klavye onu siler (nabız `keyboardHeartbeatGrace`'ten
        // eskiyse; yalnız geciken nabız yaşayan diktenin metnini silmez).
        if keyboardStatusHasOrphanedText(status: status, now: Date()), let requestID = status?.dictation?.requestID {
            clearResult(requestID: requestID)
        }
        if case .finished(let text, _) = state, let requestID = dictationStatus?.dictation?.requestID, heardDictation?.requestID != requestID {
            heardDictation = KeyboardHeardDictation(requestID: requestID, text: text, heardAt: Date())
        }
        defer {
            applyPendingDictationKey(state: model.micState)
            refreshPastableDictation()
        }
        switch state {
        case .finished(let text, true):
            if let requestID = dictationStatus?.dictation?.requestID, insertedRequestID != requestID {
                deliverDictation(text: text, requestID: requestID)
            }
        case .needsFullAccess, .idle, .starting, .listening, .finishing, .finished, .failed:
            break
        }
        // Oturum ya da bekleyen istek varken saniyede bir yeniden hesaplanır (kalan süre, nabız). A late heartbeat keeps it
        // running (`keyboardSessionMayBeAlive`): a dead app sends no notification, so only this tick ends its dictation.
        let needsTicker: Bool = state == .starting || model.askState == .answering || model.askState == .awaitingApp
            || keyboardSessionMayBeAlive(session: status?.session, now: Date())
        if needsTicker, ticker == nil {
            ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] (_: Timer) in
                MainActor.assumeIsolated {
                    self?.refreshAskState()
                    self?.refreshMicState()
                }
            }
        } else if !needsTicker {
            ticker?.invalidate()
            ticker = nil
        }
    }

    /// Works the suggestions out once typing pauses (`keyboardSuggestionsDelay`) instead of on every key: Apple's spelling
    /// checker took 7–130 ms per keystroke on the Simulator, and the next tap waited for it. While a finger is on a key the
    /// pass waits again: that key is about to be handled. A word is still committed with the autocorrection for exactly
    /// what was typed (`commitWord`, which reuses this pass's spelling lookup when the word is unchanged).
    private func scheduleSuggestions() {
        pendingSuggestions?.cancel()
        let work: DispatchWorkItem = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            self.pendingSuggestions = nil
            if self.grid.isTouched {
                self.scheduleSuggestions()
                return
            }
            self.refreshSuggestions()
        }
        pendingSuggestions = work
        DispatchQueue.main.asyncAfter(deadline: .now() + keyboardSuggestionsDelay, execute: work)
    }

    private func refreshSuggestions() {
        pendingSuggestions?.cancel()
        pendingSuggestions = nil
        // Kaydırmanın seçenekleri bir sonraki düzenlemeye dek kalır.
        if let swipeAlternatives, !typingChoices().hideWordSuggestions {
            if model.suggestions != swipeAlternatives {
                model.suggestions = swipeAlternatives
            }
            return
        }
        guard page == .letters || page == .numbers else {
            if model.suggestions != .empty {
                model.suggestions = .empty
            }
            return
        }
        let word: String = keyboardCurrentWord(contextBefore: textDocumentProxy.documentContextBeforeInput ?? "")
        let updated: KeyboardSuggestions = suggestions(for: word)
        // Gözlenen değer yalnız değişince yazılır (her atama SwiftUI'yi yeniden çizer).
        if model.suggestions != updated {
            model.suggestions = updated
        }
    }

    /// The suggestion bar for `word`: the autocorrection inputs (`spelling(for:)`), the dictionary's completions and an
    /// emoji. Runs once typing pauses (`scheduleSuggestions`), never on a key.
    private func suggestions(for word: String) -> KeyboardSuggestions {
        guard !word.isEmpty else {
            return .empty
        }
        // ":pizza": emoji for the shortcode, even with word suggestions hidden (the colon asks for them).
        if typingChoices().emojiShortcodes, keyboardAllowsLearning(traits: fieldTraits()),
           let shortcode = keyboardEmojiShortcode(contextBefore: textDocumentProxy.documentContextBeforeInput ?? "") {
            let matches: [String] = keyboardEmojiShortcodeMatches(query: shortcode.query, language: language, limit: 3)
            if !matches.isEmpty {
                return KeyboardSuggestions(
                    items: matches.map { KeyboardSuggestion(text: keyboardEmojiApplyingTone(emoji: $0, tone: model.skinTone), kind: .emoji) },
                    autocorrection: nil
                )
            }
        }
        if typingChoices().hideWordSuggestions {
            return .empty
        }
        let lookup: KeyboardSpelling = spelling(for: word)
        let range: NSRange = NSRange(location: 0, length: (word as NSString).length)
        let completions: [String] = lookup.typingDictionary.flatMap { checker.completions(forPartialWordRange: range, in: word, language: $0) } ?? []
        let base: KeyboardSuggestions = keyboardSuggestions(input: suggestionInput(spelling: lookup, completions: Array(completions.prefix(6))))
        guard typingExtras().emojiSuggestions, keyboardAllowsLearning(traits: fieldTraits()),
              let emoji = keyboardEmojiSuggestion(word: word, language: language)
        else {
            return base
        }
        return keyboardSuggestionsAddingEmoji(base, emoji: keyboardEmojiApplyingTone(emoji: emoji, tone: model.skinTone))
    }

    /// The correction a separator applies to `word`, if any. Autocorrection needs no completions
    /// (`keyboardSuggestions`), and the spelling is usually already known from the suggestion bar's pass, so the space
    /// bar does not wait for the checker.
    private func autocorrection(for word: String) -> String? {
        guard !word.isEmpty else {
            return nil
        }
        return keyboardSuggestions(input: suggestionInput(spelling: spelling(for: word), completions: [])).autocorrection
    }

    private func suggestionInput(spelling: KeyboardSpelling, completions: [String]) -> KeyboardSuggestionInput {
        KeyboardSuggestionInput(
            typed: spelling.word, language: language, isKnownWord: spelling.isKnownWord, guesses: spelling.guesses, completions: completions,
            personalWords: personalWords, shortcuts: shortcuts, rejected: rejectedWordsNow(),
            autocorrectAllowed: (config?.autocorrect ?? true) && keyboardAllowsLearning(traits: fieldTraits()),
            restorations: isAddressField() ? [] : keyboardMarkRestorationsKeepingNames(
                restorations: spelling.restorations, typed: spelling.word,
                contextBeforeWord: String((textDocumentProxy.documentContextBeforeInput ?? "").dropLast(spelling.word.count)),
                capitalization: typingOptions().autoCapitalization ? autocapitalization() : .none, language: language
            )
        )
    }

    /// Email and web address fields keep a word as typed: a restored mark ("gorusme" → "görüşme") would break the address.
    private func isAddressField() -> Bool {
        [UIKeyboardType.emailAddress, .URL].contains(textDocumentProxy.keyboardType ?? .default)
    }

    /// What the spelling dictionaries say about `word`, asked once per word and kept (`KeyboardSpelling`): the last
    /// answer is reused while the word and the languages are the same. Restoring the word's marks
    /// (`keyboardMarkRestorations`, Turkish) costs a few checks (budget `keyboardMarkCheckBudget`); guesses, the slowest
    /// call, are only asked for a word no selected language knows and whose marks could not be restored (they are used
    /// for nothing else).
    private func spelling(for word: String) -> KeyboardSpelling {
        let typingDictionary: String? = textCheckerLanguage(for: language)
        let dictionaries: [String] = languages.compactMap { textCheckerLanguage(for: $0) }
        if let spellingCache, spellingCache.answers(word: word, typingDictionary: typingDictionary, dictionaries: dictionaries) {
            return spellingCache
        }
        let range: NSRange = NSRange(location: 0, length: (word as NSString).length)
        func accepts(_ candidate: String, in code: String) -> Bool {
            let length: Int = (candidate as NSString).length
            return checker.rangeOfMisspelledWord(
                in: candidate, range: NSRange(location: 0, length: length), startingAt: 0, wrap: false, language: code
            ).location == NSNotFound
        }
        let otherDictionaries: [String] = dictionaries.filter { $0 != typingDictionary }
        // Seçili dillerden birinde doğru yazılmış kelime düzeltilmez; dilin sözlüğü yoksa hiç düzeltme yapılmaz.
        let knownInTyping: Bool = typingDictionary.map { accepts(word, in: $0) } ?? true
        let knownElsewhere: Bool? = knownInTyping ? nil : otherDictionaries.contains { accepts(word, in: $0) }
        let isKnown: Bool = knownInTyping || knownElsewhere == true
        let restorations: [String] = typingDictionary.map { (code: String) -> [String] in
            keyboardMarkRestorations(
                word: word, language: language, knownInTypingLanguage: knownInTyping,
                knownInOtherLanguage: { knownElsewhere ?? otherDictionaries.contains { accepts(word, in: $0) } },
                checkBudget: keyboardMarkCheckBudget, isValid: { accepts($0, in: code) }
            )
        } ?? []
        let guesses: [String] = isKnown || !restorations.isEmpty
            ? [] : typingDictionary.flatMap { checker.guesses(forWordRange: range, in: word, language: $0) } ?? []
        let spelling: KeyboardSpelling = KeyboardSpelling(
            word: word, typingDictionary: typingDictionary, dictionaries: dictionaries, isKnownWord: isKnown, guesses: guesses,
            restorations: restorations
        )
        spellingCache = spelling
        return spelling
    }

    /// `UITextChecker`'ın bu dil için sözlüğü (ör. "tr_TR"); yoksa nil.
    private func textCheckerLanguage(for language: KeyboardLanguage) -> String? {
        keyboardTextCheckerLanguage(for: language, available: checkerDictionaries)
    }

    // MARK: Yazma

    func insert(_ text: String) {
        textDocumentProxy.insertText(text)
    }

    /// Kelimeyi ayraçla bitirir: kendiliğinden düzeltme varsa önce uygulanır.
    private func commitWord(separator: String) {
        let context: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let word: String = keyboardCurrentWord(contextBefore: context)
        // A word after ":" is a shortcode being typed, not a misspelling.
        let isShortcode: Bool = typingChoices().emojiShortcodes && keyboardEmojiShortcode(contextBefore: context) != nil
        let corrected: String? = isShortcode ? nil : autocorrection(for: word)
        if let corrected, corrected != word {
            for _ in 0 ..< word.count {
                textDocumentProxy.deleteBackward()
            }
            insert(corrected + separator)
            lastCorrection = (word, corrected, separator)
        } else {
            insert(separator)
            lastCorrection = nil
        }
    }

    func gridInsert(character: String) {
        let output: String = page == .letters && shift != .off ? keyboardUppercased(character, language: language) : character
        if model.isAsking {
            askType(output)
            // Only the letters' case can change here: the keys are redrawn only then.
            if shift == .once {
                shift = .off
                refreshLayout(size: view.bounds.size)
            }
            return
        }
        if numberPadKind() != nil {
            // Number pad: the key is the character (no autocorrect, spacing or capitals around "." or ",").
            lastCorrection = nil
            insert(output)
        } else if ".,!?;:".contains(output), output.count == 1 {
            commitWord(separator: output)
        } else {
            lastCorrection = nil
            insert(output)
        }
        if shift == .once {
            shift = .off
        }
        // Rakam sayfasında kesme işareti ya da boşluk sonrası harflere dönülür (sistem klavyesindeki gibi).
        if page != .letters, output == "'" {
            page = .letters
        }
        lastSpaceTap = .distantPast
        afterEdit()
    }

    func gridDeleteBackward(wholeWord: Bool) {
        if model.isAsking {
            askDeleteBackward()
            return
        }
        // Kaydırmayla yazılan kelimenin hemen ardından silme bütün kelimeyi siler (sistem klavyesindeki gibi).
        // With "delete swiped words by letter" it takes one letter, and the swipe is not remembered as rejected.
        if !typingChoices().deleteSwipedWordsByLetter, let swiped = lastSwipedWord,
           (textDocumentProxy.documentContextBeforeInput ?? "").hasSuffix(swiped) {
            for _ in 0 ..< swiped.count {
                textDocumentProxy.deleteBackward()
            }
            let rejected: String? = lastSwipeChoice
            lastSwipedWord = nil
            afterEdit()
            rejectedSwipe = rejected.map { (word: $0, documentID: currentDocumentID()) }
            return
        }
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        if let correction = lastCorrection, before.hasSuffix(correction.corrected + correction.separator) {
            // Düzeltmenin hemen ardından silme: yazılan kelime geri gelir, bu alanda yeniden düzeltilmez ve öğrenilir.
            for _ in 0 ..< (correction.corrected + correction.separator).count {
                textDocumentProxy.deleteBackward()
            }
            insert(correction.original)
            reject(word: correction.original)
            learn(word: correction.original, contextBeforeWord: String(before.dropLast((correction.corrected + correction.separator).count)))
            lastCorrection = nil
        } else if wholeWord {
            let trailingSpaces: Int = before.reversed().prefix { $0 == " " }.count
            let word: Int = keyboardCurrentWord(contextBefore: String(before.dropLast(trailingSpaces))).count
            for _ in 0 ..< max(1, trailingSpaces + word) {
                textDocumentProxy.deleteBackward()
            }
        } else {
            textDocumentProxy.deleteBackward()
        }
        afterEdit()
    }

    func gridShift() {
        let now: Date = Date()
        switch shift {
        case .locked:
            shift = .off
        case .once where now.timeIntervalSince(lastShiftTap) < 0.35:
            shift = .locked
        case .once:
            shift = .off
        case .off:
            shift = .once
        }
        lastShiftTap = now
        refreshLayout(size: view.bounds.size)
    }

    func gridSpace() {
        if model.isAsking {
            askType(" ")
            return
        }
        let now: Date = Date()
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        if now.timeIntervalSince(lastSpaceTap) < 0.8, keyboardDoubleSpacePeriod(contextBefore: before) != nil {
            textDocumentProxy.deleteBackward()
            insert(". ")
            lastSpaceTap = .distantPast
            lastCorrection = nil
        } else {
            commitWord(separator: " ")
            lastSpaceTap = now
        }
        if page != .letters {
            page = .letters
        }
        afterEdit()
    }

    func gridReturn() {
        if model.isAsking {
            sendQuestion()
            return
        }
        lastCorrection = nil
        insert("\n")
        afterEdit()
    }

    func gridPage(_ page: KeyboardPage) {
        self.page = page
        refreshShift()
        refreshLayout(size: view.bounds.size)
    }

    func gridEmoji() {
        model.panel = .emoji
        refreshLayout(size: view.bounds.size)
    }

    func gridLanguage() {
        languageIndex = (languageIndex + 1) % max(1, languages.count)
        defaults.set(languageIndex, forKey: KeyboardLocalKey.languageIndex)
        rebuildPersonalWords()
        refreshSuggestions()
        refreshLayout(size: view.bounds.size)
    }

    func gridMoveCursor(characters: Int) {
        let offset: Int = keyboardCursorOffset(
            characters: characters, contextBefore: textDocumentProxy.documentContextBeforeInput ?? "",
            contextAfter: textDocumentProxy.documentContextAfterInput ?? ""
        )
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }

    func gridWordWasAutocorrected() -> Bool {
        lastCorrection != nil
    }

    /// Key sound and haptics: with Full Access the system input click (it follows the user's Keyboard Clicks setting),
    /// or the bundled mechanical sound when that mode is on, plus a tap at the chosen haptic strength. Without Full Access
    /// neither sound nor haptics (an iOS rule).
    func gridKeyDown(kind: KeyboardKeyKind) {
        // The value read when the keyboard appeared (`connectBridge`): each read of `hasFullAccess` is a TCC request over
        // IPC (one `TCCAccessRequest` per key press in the device log), on the main thread while the key goes down.
        guard model.hasFullAccess else {
            return
        }
        if config?.mechanicalSounds == true {
            mechanicalSounds.play(kind: kind)
        } else {
            UIDevice.current.playInputClick()
        }
        haptics?.impactOccurred()
        haptics?.prepare()
    }

    func gridAttachGlobe(button: UIButton) {
        button.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
    }

    /// Kaydırma bitti: aday kelimeler cihazın sözlüğünden (`UITextChecker` tamamlamaları, sıklık sırasıyla) ve kişisel
    /// sözlükten gelir, iz bunlarla eşleştirilir (`swipeDecode`). En iyi kelime yazılır (gerekirse önüne boşluk), öbür
    /// ikisi öneri çubuğunda kalır.
    func gridSwipe(points: [CGPoint], frames: [KeyboardKeyFrame]) {
        guard let checkerLanguage = textCheckerLanguage(for: language) else {
            return
        }
        let keyboard: SwipeKeyboard = swipeKeyboard(frames: frames)
        let prefixes: [String] = swipeCandidatePrefixes(points: points, keyboard: keyboard, limit: 48)
        let lists: [(prefix: String, words: [String])] = prefixes.map { (prefix: String) -> (prefix: String, words: [String]) in
            let range: NSRange = NSRange(location: 0, length: (prefix as NSString).length)
            return (prefix, checker.completions(forPartialWordRange: range, in: prefix, language: checkerLanguage) ?? [])
        }
        let matches: [SwipeMatch] = swipeDecode(
            points: points, keyboard: keyboard, candidates: swipeCandidates(prefixLists: lists, personalWords: personalWords), language: language, limit: 3
        )
        let rejectedWords: [String] = rejectedSwipe.flatMap { $0.documentID == currentDocumentID() ? [$0.word] : nil } ?? []
        guard let choice = swipeChoice(matches: matches, rejectedWords: rejectedWords) else {
            return
        }
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let casing: (String) -> String = { [shift, language] (word: String) -> String in
            switch shift {
            case .locked: keyboardUppercased(word, language: language)
            case .once: keyboardCapitalizedFirst(word, language: language)
            case .off: word
            }
        }
        let word: String = casing(choice.word)
        if let last = before.last, !last.isWhitespace, !"([{\"'“‘".contains(last) {
            insert(" ")
        }
        insert(word)
        if shift == .once {
            shift = .off
        }
        lastCorrection = nil
        afterEdit()
        lastSwipedWord = word
        lastSwipeChoice = choice.word
        let alternatives: [KeyboardSuggestion] = choice.alternatives.map { KeyboardSuggestion(text: casing($0), kind: .completion) }
        let shown: KeyboardSuggestions = KeyboardSuggestions(items: alternatives + [KeyboardSuggestion(text: word, kind: .typed)], autocorrection: nil)
        swipeAlternatives = shown
        model.suggestions = shown
    }

    func afterEdit() {
        // Typing after an added answer: it can no longer be taken back with one tap. Written only when set: every write
        // to the model makes SwiftUI evaluate the bar again.
        if model.askInsertedAnswer != nil {
            model.askInsertedAnswer = nil
        }
        if model.insertedDictation != nil {
            model.insertedDictation = nil
        }
        lastSwipedWord = nil
        lastSwipeChoice = nil
        rejectedSwipe = nil
        swipeAlternatives = nil
        refreshShift()
        scheduleSuggestions()
        refreshPastableDictation()
        refreshLayout(size: view.bounds.size)
    }

    /// Learns a word the user kept; one the keyboard capitalised only for starting a sentence is learned in lowercase
    /// (`keyboardLearnedSpelling`), so it is not capitalised in the middle of later sentences.
    private func learn(word: String, contextBeforeWord: String) {
        // A delete pressed in the app while this keyboard is up applies before the new word is added.
        if let bridge {
            config = readShared(KeyboardSharedConfig.self, file: .config, bridge: bridge) ?? config
            applyResetStamps()
        }
        guard typingExtras().learnsWords, keyboardAllowsLearning(traits: fieldTraits()) else {
            return
        }
        // Only an ordinary dictionary word: a name typed at a sentence start keeps its capital.
        let startsSentence: Bool = typingOptions().autoCapitalization && keyboardShouldCapitalize(contextBefore: contextBeforeWord, rule: autocapitalization())
            && isCommonWord(word.lowercased(with: language.casingLocale), languageCode: language.rawValue)
        let spelling: String = keyboardLearnedSpelling(word: word, startsSentence: startsSentence, language: language)
        learnedStore = keyboardLearnedStoreAdding(
            learnedStore, word: spelling, language: language, perLanguage: typingChoices().learnPerLanguage, limit: learnedWordLimit
        )
        saveLearnedStore()
        rebuildPersonalWords()
        if let bridge {
            publishLearnedWords(bridge: bridge)
        }
    }

    // MARK: Öneriler ve paneller

    private func makeActions() -> KeyboardActions {
        KeyboardActions(
            pickSuggestion: { [weak self] (suggestion: KeyboardSuggestion) in self?.pick(suggestion: suggestion) },
            openGistsmithPanel: { [weak self] in
                self?.model.panel = .gistsmith
                self?.refreshLayout(size: self?.view.bounds.size ?? .zero)
            },
            closePanel: { [weak self] in self?.closePanel() },
            insertEmoji: { [weak self] (emoji: String) in self?.insertEmoji(emoji) },
            deleteBackward: { [weak self] in self?.gridDeleteBackward(wholeWord: false) },
            insertMeetingText: { [weak self] (text: String) in
                guard let self else {
                    return
                }
                self.insert(keyboardDictationInsertion(text: text, contextBefore: self.textDocumentProxy.documentContextBeforeInput ?? ""))
                self.closePanel()
            },
            finishDictation: { [weak self] in self?.send(action: .stop) },
            cancelDictation: { [weak self] in self?.cancelDictation() },
            dictationKey: { [weak self] (key: KeyboardDictationKey) in self?.dictationKey(key) },
            insertFinishedDictation: { [weak self] in
                guard let self, case .finished(let text, _) = self.model.micState, let requestID = self.dictationStatus?.dictation?.requestID else {
                    return
                }
                self.deliverDictation(text: text, requestID: requestID)
            },
            insertUntranslatedDictation: { [weak self] in self?.insertUntranslatedDictation() },
            startVoiceTyping: { [weak self] in self?.gridMicrophone() },
            openSettings: { [weak self] in
                guard let url = URL(string: UIApplication.openSettingsURLString) else {
                    return
                }
                _ = self?.openURL(url)
            },
            openGistsmithSetup: { [weak self] in _ = self?.openURL(keyboardSetupURL) },
            openGistsmithSignIn: { [weak self] in _ = self?.openURL(keyboardSignInURL) },
            cycleSkinTone: { [weak self] in
                guard let self else {
                    return
                }
                let all: [KeyboardSkinTone] = KeyboardSkinTone.allCases
                let next: KeyboardSkinTone = all[((all.firstIndex(of: self.model.skinTone) ?? 0) + 1) % all.count]
                self.model.skinTone = next
                self.defaults.set(next.rawValue, forKey: KeyboardLocalKey.skinTone)
            },
            startAsking: { [weak self] in self?.startAsking() },
            sendQuestion: { [weak self] in self?.sendQuestion() },
            cancelAsking: { [weak self] in self?.cancelAsking() },
            insertAnswer: { [weak self] in self?.insertAnswer() },
            copyAnswer: { [weak self] in self?.copyAnswer() },
            openAskInGistsmith: { [weak self] in self?.openAskInGistsmith() },
            dismissAnswer: { [weak self] in self?.releaseAnswer() },
            askAgain: { [weak self] in self?.askAgain() },
            undoInsertedAnswer: { [weak self] in self?.undoInsertedAnswer() },
            pasteDictation: { [weak self] in self?.pasteDictation() },
            undoInsertedDictation: { [weak self] in self?.undoInsertedDictation() }
        )
    }

    private func pick(suggestion: KeyboardSuggestion) {
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let word: String = keyboardCurrentWord(contextBefore: before)
        // A "keep what I typed" left on the bar after the word was committed: there is nothing to keep.
        if suggestion.kind == .typed, word.isEmpty {
            refreshSuggestions()
            return
        }
        // An emoji for a ":shortcode" replaces the colon too.
        let shortcode: KeyboardEmojiShortcode? = suggestion.kind == .emoji && typingChoices().emojiShortcodes ? keyboardEmojiShortcode(contextBefore: before) : nil
        for _ in 0 ..< (shortcode?.length ?? word.count) {
            textDocumentProxy.deleteBackward()
        }
        // The typed word was replaced from the bar: its taps are not what the finger aimed at.
        grid.discardTouchWord()
        if suggestion.kind == .emoji {
            // Like the system keyboard: the typed word becomes the emoji, which also goes to the recent ones.
            insertEmoji(suggestion.text)
            afterEdit()
            return
        }
        // The bar can trail the typing by a moment (`scheduleSuggestions`): "keep what I typed" keeps the word as it is now.
        let text: String = suggestion.kind == .typed ? word : suggestion.text
        insert(text + " ")
        if suggestion.kind == .typed {
            reject(word: text)
            learn(word: text, contextBeforeWord: String(before.dropLast(word.count)))
        }
        lastCorrection = nil
        afterEdit()
    }

    private func closePanel() {
        model.panel = .none
        refreshLayout(size: view.bounds.size)
    }

    private func insertEmoji(_ emoji: String) {
        insert(emoji)
        model.recentEmoji = keyboardRecentEmojiAdding(emoji: emoji, to: model.recentEmoji, limit: recentEmojiLimit)
        defaults.set(model.recentEmoji, forKey: KeyboardLocalKey.recentEmoji)
        lastCorrection = nil
    }

    // MARK: Sesle yazma

    func gridMicrophone() {
        switch model.micState {
        case .needsFullAccess:
            showPanel(.voiceInfo(.needsFullAccess))
        case .listening:
            send(action: .stop)
        case .finishing, .starting:
            break
        case .finished(let text, _):
            if let requestID = dictationStatus?.dictation?.requestID {
                deliverDictation(text: text, requestID: requestID)
            }
        case .idle, .failed:
            startDictation(sessionIsLive: currentSessionIsLive())
        }
    }

    /// Space, delete or return in the dictation panel: finishes the dictation (or drops a failed one) and remembers the
    /// key for when its text is in.
    private func dictationKey(_ key: KeyboardDictationKey) {
        switch model.micState {
        case .listening:
            pendingDictationKey = dictationStatus?.dictation.map { (key, $0.requestID) }
            send(action: .stop)
        case .finishing:
            pendingDictationKey = dictationStatus?.dictation.map { (key, $0.requestID) }
        case .finished(let text, _):
            guard let requestID = dictationStatus?.dictation?.requestID else {
                perform(dictationKey: key)
                break
            }
            // A translated dictation goes in later: the key waits for it (`applyPendingDictationKey`).
            pendingDictationKey = (key, requestID)
            deliverDictation(text: text, requestID: requestID)
            if insertedRequestID == requestID {
                pendingDictationKey = nil
                perform(dictationKey: key)
            }
        case .failed:
            cancelDictation()
            perform(dictationKey: key)
        case .starting, .needsFullAccess, .idle:
            // Nothing to finish yet: the key is not kept for a dictation that has not begun.
            break
        }
        refreshMicState()
    }

    private func perform(dictationKey key: KeyboardDictationKey) {
        switch key {
        case .space:
            gridSpace()
        case .delete:
            gridDeleteBackward(wholeWord: false)
        case .newline:
            gridReturn()
        }
    }

    /// Does the remembered panel key once the keys are back (the text is in, or the dictation ended without text).
    private func applyPendingDictationKey(state: KeyboardMicState) {
        guard let pending = pendingDictationKey, !dictationCoversKeys(state) else {
            return
        }
        if case .finished(_, true) = state {
            // The text is about to be inserted by this same refresh: the key comes after it.
            return
        }
        pendingDictationKey = nil
        // Only after that dictation put its text in: a failed, cancelled or other one drops the key.
        if insertedRequestID == pending.requestID {
            perform(dictationKey: pending.key)
        }
    }

    /// Whether the app's session is live now, from a fresh read of `status.json` (the shown state may be a second old,
    /// and a Darwin notification can be missed while the keyboard was hidden).
    private func currentSessionIsLive() -> Bool {
        if let bridge {
            status = readShared(KeyboardDictationStatus.self, file: .status, bridge: bridge)
        }
        return keyboardSessionIsLive(session: status?.session, now: Date())
    }

    func showPanel(_ panel: KeyboardPanel) {
        model.panel = panel
        refreshLayout(size: view.bounds.size)
    }

    /// Dikteyi başlatır: oturum açıksa yalnız komut gider; değilse Gistsmith açılır, mikrofonu o başlatır.
    private func startDictation(sessionIsLive: Bool) {
        pendingDictationKey = nil
        // The installed dictation models are read when the keyboard appears, asynchronously: a tap that comes first waits
        // for that read instead of opening Gistsmith for want of a model the iPhone has.
        if !sessionIsLive, inPlace.mayDictateOnceLocalesAreRead(hasFullAccess: hasFullAccess, microphoneAllowed: config?.microphoneAllowed == true) {
            // A second tap while the read runs does not start a second dictation.
            guard !awaitsInPlaceModels else {
                return
            }
            awaitsInPlaceModels = true
            Task { [weak self] in
                await self?.inPlace.refreshInstalledLocales()
                guard let self, self.awaitsInPlaceModels else {
                    return
                }
                self.awaitsInPlaceModels = false
                // The keyboard hid meanwhile (its microphone closed with it): the tap is dropped, nothing records unseen.
                guard self.view.window != nil else {
                    return
                }
                self.startDictation(sessionIsLive: self.currentSessionIsLive())
            }
            return
        }
        let requestID: UUID = UUID()
        let locale: String? = inPlaceLocale()
        let mayBeAlive: Bool = keyboardSessionMayBeAlive(session: status?.session, now: Date())
        let route: KeyboardDictationRoute = keyboardDictationRoute(
            sessionIsLive: sessionIsLive, sessionMayBeAlive: mayBeAlive, inPlaceIsReady: locale != nil
        )
        logDictationRoute(route: route, sessionIsLive: sessionIsLive, sessionMayBeAlive: mayBeAlive, locale: locale)
        if route == .inPlace, let locale {
            startInPlace(requestID: requestID, locale: locale)
            return
        }
        let start: KeyboardDictationCommand = KeyboardDictationCommand(
            requestID: requestID, action: .start, documentID: currentDocumentID(), languageCode: voiceLanguageCode(), issuedAt: Date()
        )
        if !sessionIsLive, mayBeAlive {
            // The heartbeat is late but the session may still be open: try in place first, open Gistsmith only if the
            // app does not pick the start up.
            guard write(command: start) else {
                showPanel(.voiceInfo(.needsFullAccess))
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + keyboardInPlaceStartWait) { [weak self] in
                self?.openGistsmithUnlessStarted(requestID: requestID)
            }
        } else if !sessionIsLive {
            #if KEYBOARD_OPENS_APP
            guard write(command: start) else {
                showPanel(.voiceInfo(.needsFullAccess))
                return
            }
            if !openURL(keyboardDictateURL(requestID: requestID)) {
                send(action: .cancel)
                showPanel(.voiceInfo(.openGistsmithManually))
            }
            #else
            showPanel(.voiceInfo(.openGistsmithManually))
            #endif
        } else if !write(command: start) {
            showPanel(.voiceInfo(.needsFullAccess))
            return
        }
        refreshMicState()
    }

    /// The in-place start after a late heartbeat: if the app did not answer (no dictation for this request and no live
    /// session) and the start is still the keyboard's last command, Gistsmith opens to warm the microphone.
    private func openGistsmithUnlessStarted(requestID: UUID) {
        guard let bridge else {
            return
        }
        status = readShared(KeyboardDictationStatus.self, file: .status, bridge: bridge)
        let answered: Bool = status?.dictation?.requestID == requestID || keyboardSessionIsLive(session: status?.session, now: Date())
        guard !answered, lastCommand?.requestID == requestID, lastCommand?.action == .start else {
            refreshMicState()
            return
        }
        // The app did not answer (it was closed, or its microphone was turned off without the session's end reaching
        // the keyboard): the keyboard dictates by itself when it can, and Gistsmith opens only when it cannot.
        // Only on screen: the keyboard may have hidden during the wait, and the microphone closes with it.
        if view.window != nil, let locale = inPlaceLocale() {
            send(action: .cancel)
            logDictationRoute(
                route: .inPlace, sessionIsLive: false, sessionMayBeAlive: keyboardSessionMayBeAlive(session: status?.session, now: Date()), locale: locale
            )
            startInPlace(requestID: UUID(), locale: locale)
            return
        }
        #if KEYBOARD_OPENS_APP
        if !openURL(keyboardDictateURL(requestID: requestID)) {
            send(action: .cancel)
            showPanel(.voiceInfo(.openGistsmithManually))
        }
        #else
        showPanel(.voiceInfo(.openGistsmithManually))
        #endif
        refreshMicState()
    }

    /// The voice language's own name for the dictation panel ("Türkçe", "English").
    private func voiceLanguageName() -> String {
        let code: String = voiceLanguageCode()
        let name: String = Locale(identifier: code).localizedString(forLanguageCode: code) ?? code
        let source: String = name.prefix(1).uppercased() + name.dropFirst()
        guard let pair = translationPair(detectedLanguageCode: nil) else {
            return source
        }
        // The target with its variant ("English (UK)", "中文（台灣）"): the translation writes that one.
        let target: String = Locale(identifier: pair.targetLanguageCode).localizedString(forIdentifier: pair.targetLanguageCode) ?? pair.targetLanguageCode
        return source + " → " + target.prefix(1).uppercased() + target.dropFirst()
    }

    private func voiceLanguageCode() -> String {
        config?.voiceLanguageCode ?? (language == .norwegian ? "nb" : language.rawValue)
    }

    private func cancelDictation() {
        pendingDictationKey = nil
        dropTranslation()
        switch model.micState {
        case .finished, .failed:
            if let requestID = dictationStatus?.dictation?.requestID {
                acknowledge(requestID: requestID)
            }
        default:
            send(action: .cancel)
        }
        clearLiveTyping()
        refreshMicState()
    }

    /// The text is in the field (or dropped): an in-place dictation simply ends; Gistsmith's is acknowledged to the app
    /// and its result taken out of the shared folder at once, so the text does not stay on disk.
    private func acknowledge(requestID: UUID) {
        if inPlace.dictation?.requestID == requestID {
            inPlace.cancel()
            return
        }
        _ = write(command: KeyboardDictationCommand(
            requestID: requestID, action: .acknowledge, documentID: currentDocumentID(), languageCode: voiceLanguageCode(), issuedAt: Date()
        ))
        clearResult(requestID: requestID)
    }

    /// The dictation state the keyboard shows: the in-place dictation while there is one (as a live session of its
    /// own), otherwise Gistsmith's `status.json`.
    private var dictationStatus: KeyboardDictationStatus? {
        guard let local = inPlace.dictation else {
            return status
        }
        let now: Date = Date()
        return KeyboardDictationStatus(session: KeyboardSession(startedAt: now, expiresAt: now.addingTimeInterval(60), heartbeatAt: now), dictation: local)
    }

    /// The command the shown dictation answers: an in-place dictation's own start (issued long ago, so it never reads
    /// as a start still waiting for the app), otherwise the keyboard's last command to Gistsmith.
    private var dictationCommand: KeyboardDictationCommand? {
        guard let local = inPlace.dictation else {
            return lastCommand
        }
        return KeyboardDictationCommand(
            requestID: local.requestID, action: .start, documentID: local.documentID, languageCode: voiceLanguageCode(), issuedAt: .distantPast
        )
    }

    /// Starts a dictation inside the keyboard (`KeyboardInPlaceDictation`).
    private func startInPlace(requestID: UUID, locale: String) {
        let second: String? = secondDictationLocale()
        let primaryCode: String = voiceLanguageCode()
        let secondCode: String = second.map { keyboardLocaleLanguage(identifier: $0) } ?? ""
        inPlace.start(
            requestID: requestID, documentID: currentDocumentID(), localeIdentifier: locale, secondLocaleIdentifier: second,
            contextualStrings: config?.vocabulary ?? [], languageCode: primaryCode, options: dictationOptions(),
            isKnownWord: { [weak self] (word: String, side: KeyboardTranscriberSide) -> Bool? in
                self?.commonWordVerdict(word, languageCode: side == .primary ? primaryCode : secondCode)
            },
            host: view
        )
        refreshMicState()
    }

    /// The installed dictation locale of the user's other keyboard language for two-language dictation, or nil when the
    /// setting is off (Settings › Keyboard; on unless turned off), there is no other language with a model, or the
    /// memory is short.
    private func secondDictationLocale() -> String? {
        let codes: [String] = languages.map { (language: KeyboardLanguage) -> String in language == .norwegian ? "nb" : language.rawValue }
        let second: String? = keyboardSecondDictationLocale(
            primaryLanguageCode: voiceLanguageCode(), keyboardLanguageCodes: codes, installed: inPlace.installedLocales,
            regionCode: Locale.current.region?.identifier
        )
        let ready: Bool = keyboardTwoLanguageIsReady(
            enabled: config?.twoLanguageDictation ?? true, secondLocale: second, headroomBytes: UInt64(os_proc_available_memory())
        )
        return ready ? second : nil
    }

    /// The language the shown dictation is written in: the voice language, or with two-language dictation the one that
    /// carries most of the speech.
    private func dictationLanguageCode() -> String {
        inPlace.dictation != nil ? inPlace.languageCode : voiceLanguageCode()
    }

    /// Why a dictation start went where it did, so a start that opened Gistsmith can be explained from the device log
    /// (no text or language: only the conditions).
    private func logDictationRoute(route: KeyboardDictationRoute, sessionIsLive: Bool, sessionMayBeAlive: Bool, locale: String?) {
        let headroomMB: UInt64 = UInt64(os_proc_available_memory()) / 1_048_576
        // Notice, not info: info lines are not kept in a sysdiagnose, and this one explains a dictation afterwards.
        keyboardLogger.notice(
            "Dictation route: \(String(describing: route), privacy: .public), live: \(sessionIsLive, privacy: .public), mayBeAlive: \(sessionMayBeAlive, privacy: .public), inPlaceModel: \(locale != nil, privacy: .public), installedModels: \(self.inPlace.installedLocales.count, privacy: .public), microphoneAllowed: \(self.config?.microphoneAllowed == true, privacy: .public), inPlaceFailed: \(self.inPlaceUnavailable, privacy: .public), headroomMB: \(headroomMB, privacy: .public)"
        )
    }

    /// The installed dictation locale when the keyboard can dictate by itself now, else nil.
    private func inPlaceLocale() -> String? {
        guard KeyboardInPlaceDictation.isSupportedBySystem, !inPlaceUnavailable else {
            return nil
        }
        let locale: String? = inPlace.locale(languageCode: voiceLanguageCode())
        let ready: Bool = keyboardInPlaceIsReady(
            hasFullAccess: hasFullAccess, microphoneAllowed: config?.microphoneAllowed == true, installedLocale: locale,
            headroomBytes: UInt64(os_proc_available_memory())
        )
        return ready ? locale : nil
    }

    /// Sonucu paylaşılan klasörden kendisi siler: uygulama askıya alınmış ya da kapanmış olsa da metin diskte kalmaz.
    private func clearResult(requestID: UUID) {
        guard let bridge, let cleared = keyboardStatusClearingDictation(status: status, requestID: requestID) else {
            return
        }
        do {
            try bridge.write(cleared, file: .status)
            status = cleared
        } catch {
            keyboardLogger.error("Keyboard status clear failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func send(action: KeyboardDictationCommand.Action) {
        if inPlace.dictation != nil {
            switch action {
            case .stop:
                inPlace.finish()
            case .cancel, .acknowledge, .endSession:
                inPlace.cancel()
            case .start:
                break
            }
            return
        }
        let requestID: UUID = lastCommand?.requestID ?? status?.dictation?.requestID ?? UUID()
        _ = write(command: KeyboardDictationCommand(
            requestID: requestID, action: action, documentID: currentDocumentID(), languageCode: voiceLanguageCode(), issuedAt: Date()
        ))
    }

    private func write(command: KeyboardDictationCommand) -> Bool {
        guard let bridge else {
            return false
        }
        do {
            try bridge.write(command, file: .command)
        } catch {
            keyboardLogger.error("Keyboard command write failed: \(String(describing: error), privacy: .public)")
            return false
        }
        lastCommand = command
        bridge.post(.command)
        return true
    }

    /// Writes the words heard so far into the field the dictation was started in, as marked text that the next words
    /// replace (the field underlines it, as with the system's dictation). Any other state takes the marked text out
    /// again; the finished text is committed by `commitLiveTyping`.
    private func applyLiveTyping(state: KeyboardMicState) {
        let dictation: KeyboardDictation? = dictationStatus?.dictation
        let documentID: UUID? = currentDocumentID()
        let isOwnField: Bool = dictation?.documentID != nil && dictation?.documentID == documentID
        let text: String
        switch state {
        case .listening(let heard) where isOwnField, .finishing(let heard) where isOwnField:
            text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        case .starting where isOwnField:
            text = ""
        case .finished(_, true):
            // The finished text replaces the marked text in `refreshMicState`.
            return
        default:
            clearLiveTyping()
            model.isLiveTyping = false
            return
        }
        guard let requestID = dictation?.requestID else {
            return
        }
        if let live = liveTyping, live.requestID != requestID {
            clearLiveTyping()
        }
        guard let documentID else {
            return
        }
        model.isLiveTyping = true
        guard !text.isEmpty else {
            return
        }
        let prefix: String = liveTyping?.prefix ?? keyboardDictationSpace(
            leadingSpace: keyboardDictationLeadingSpace(contextBefore: textDocumentProxy.documentContextBeforeInput ?? ""), text: text
        )
        let shown: String = prefix + text
        if liveTyping?.shown != shown {
            textDocumentProxy.setMarkedText(shown, selectedRange: NSRange(location: (shown as NSString).length, length: 0))
        }
        liveTyping = (requestID: requestID, documentID: documentID, prefix: prefix, shown: shown, heard: dictation?.partialText ?? "")
    }

    /// How the host's last change relates to the live-typed words (`keyboardLiveTypingChange`); nil without live typing.
    private func liveTypingChange() -> KeyboardLiveTypingChange? {
        guard let live = liveTyping else {
            return nil
        }
        return keyboardLiveTypingChange(
            sameField: currentDocumentID() == live.documentID, contextBefore: textDocumentProxy.documentContextBeforeInput ?? "",
            contextAfter: textDocumentProxy.documentContextAfterInput ?? "", shown: live.shown
        )
    }

    /// The field left or the cursor moved while live typing: the host keeps the words heard so far where they were, and
    /// the dictation stops.
    private func stopLiveTyping() {
        liveTyping = nil
        sentDictation = nil
        model.isLiveTyping = false
        pendingDictationKey = nil
        send(action: .cancel)
        refreshMicState()
    }

    /// The message with the live-typed words was sent (the field emptied): the words went with it, and the dictation goes
    /// on into the same, now empty field with only what is said from here.
    private func continueAfterSend() {
        guard let live = liveTyping else {
            return
        }
        keyboardLogger.info("Live-typed message sent; dictation continues into a new message")
        sentDictation = (requestID: live.requestID, documentID: live.documentID, sent: live.heard)
        liveTyping = nil
        refreshMicState()
    }

    /// Takes the marked words out of the field (cancelled, failed, or the field changed).
    private func clearLiveTyping() {
        guard let live = liveTyping else {
            return
        }
        liveTyping = nil
        guard currentDocumentID() == live.documentID else {
            return
        }
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        textDocumentProxy.unmarkText()
    }

    /// Replaces the marked words with the finished (formatted, perhaps translated) text and leaves it in the field, then
    /// clears the result like `insertDictation`.
    private func commitLiveTyping(formatted text: String, requestID: UUID) {
        announceDictationNote(requestID: requestID)
        // The text before the marked words, which the finished text follows.
        let shown: String = liveTyping?.shown ?? ""
        let context: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let before: String = context.hasSuffix(shown) ? String(context.dropLast(shown.count)) : context
        let formatted: String = keyboardDictationTrimmed(casedDictation(text, contextBefore: before))
        let final: String = keyboardDictationSpace(leadingSpace: liveTyping?.prefix ?? "", text: formatted) + formatted
        textDocumentProxy.setMarkedText(final, selectedRange: NSRange(location: (final as NSString).length, length: 0))
        textDocumentProxy.unmarkText()
        liveTyping = nil
        model.isLiveTyping = false
        insertedRequestID = requestID
        acknowledge(requestID: requestID)
        lastCorrection = nil
        afterEdit()
        offerDictationUndo(keyboardInsertion(text: final, contextBefore: before))
    }

    /// The dictation as the user's dictation options write it (spoken marks, lists, fillers, final period, lowercase), or
    /// its polished text, with the user's vocabulary spelled as listed (`keyboardVocabularyApplied`).
    /// After a sent message the clean-up's text is not used: it covers the words already sent too.
    private func formattedDictation(_ text: String) -> String {
        let polish: KeyboardPolishState? = sentDictation == nil ? dictationStatus?.dictation?.polish : nil
        let written: String = keyboardDictationFinalText(
            text: text, polish: polish, languageCode: dictationLanguageCode(), options: dictationOptions()
        )
        let code: String = dictationLanguageCode()
        // The user's heard → written pairs go first, so a written spelling is then matched with the terms like any word.
        return keyboardVocabularyApplied(
            text: keyboardWordReplacementsApplied(text: written, replacements: config?.replacements ?? []), vocabulary: config?.vocabulary ?? [],
            isCommonWord: { [weak self] (word: String) -> Bool? in self?.commonWordVerdict(word, languageCode: code) }
        )
    }

    /// Why the dictation going in may not be what the user expects, for a moment in the bar: its microphone was
    /// interrupted (it ended with what was heard), or the polished style's clean-up failed (the rule-formatted text went in).
    private func announceDictationNote(requestID: UUID) {
        if captureLostRequestID == requestID {
            captureLostRequestID = nil
            showDictationNote(String(localized: "Mikrofon kesildi; duyulanlar eklendi."))
        } else if case .failed = dictationStatus?.dictation?.polish, sentDictation == nil {
            showDictationNote(String(localized: "Düzenlenemedi; söylendiği gibi eklendi."))
        }
    }

    private func dictationOptions() -> KeyboardDictationOptions {
        config?.dictationOptions ?? .standard
    }

    /// A short line in the suggestion bar after a dictation (e.g. it could not be polished); it goes after a few seconds.
    private func showDictationNote(_ note: String) {
        model.dictationNote = note
        noteTimer?.invalidate()
        noteTimer = Timer.scheduledTimer(withTimeInterval: keyboardDictationNoteSeconds, repeats: false) { [weak self] (_: Timer) in
            MainActor.assumeIsolated {
                self?.model.dictationNote = nil
            }
        }
    }

    /// Puts a finished dictation into the field: formatted, and translated first when "Söylediğimi çevir" applies (then
    /// later, from `translate`). A dictation already being translated, or whose translation failed, is left alone.
    private func deliverDictation(text: String, requestID: UUID) {
        if !beginTranslation(text: text, requestID: requestID) {
            place(formatted: formattedDictation(text), requestID: requestID)
        }
    }

    /// Starts translating the finished dictation when "Söylediğimi çevir" applies to it. True when it is (or already was)
    /// handed to the translation; false when it goes in as spoken.
    private func beginTranslation(text: String, requestID: UUID) -> Bool {
        guard translation?.requestID != requestID else {
            return true
        }
        guard #available(iOS 26.0, *), config?.dictationTranslationTarget != nil else {
            return false
        }
        let formatted: String = formattedDictation(text)
        // Gistsmith's dictations with automatic voice language may be in any keyboard language; the in-place one is in
        // the language it started in.
        let detected: String? = inPlace.dictation == nil && config?.voiceLanguageCode == nil
            ? keyboardDetectedLanguage(text: formatted, candidates: languages, hint: voiceLanguageCode())
            : nil
        guard let pair = translationPair(detectedLanguageCode: detected) else {
            return false
        }
        translate(formatted: formatted, requestID: requestID, pair: pair)
        return true
    }

    /// "Insert untranslated" after a failed translation: the spoken text, formatted, as the user asked for it.
    private func insertUntranslatedDictation() {
        guard case .finished(let text, _) = model.micState, let requestID = dictationStatus?.dictation?.requestID, translation?.requestID == requestID else {
            return
        }
        dropTranslation()
        transitionKeysIfNeeded()
        place(formatted: formattedDictation(text), requestID: requestID)
        refreshMicState()
    }

    /// The translation a finished dictation gets now: from the language it was spoken in (`detectedLanguageCode` for
    /// Gistsmith's dictations with automatic voice language) into the chosen one; nil when off or already that language.
    private func translationPair(detectedLanguageCode: String?) -> KeyboardTranslationPair? {
        // The keyboard's own dictation: the language that carries most of the speech, or with two-language dictation, when
        // that is already the target, the other language (the parts spoken in it still need translating).
        let source: String = inPlace.dictation != nil
            ? keyboardTwoLanguageTranslationSource(
                dominant: inPlace.languageCode, other: inPlace.otherLanguageCode, target: config?.dictationTranslationTarget
            )
            : keyboardDictationSourceLanguage(
                voiceLanguageCode: config?.voiceLanguageCode, startedLanguageCode: voiceLanguageCode(), detectedLanguageCode: detectedLanguageCode,
                keyboardLanguages: languages
            )
        return keyboardTranslationPair(sourceLanguageCode: source, targetLanguageCode: config?.dictationTranslationTarget)
    }

    /// Translates on the device while the panel says so; the result goes in where the dictation would have. A failure
    /// stays on the panel with its reason, and the spoken words are taken out of the field (nothing untranslated is
    /// left there by itself).
    @available(iOS 26.0, *)
    private func translate(formatted: String, requestID: UUID, pair: KeyboardTranslationPair) {
        let options: KeyboardDictationOptions = config?.dictationOptions ?? .standard
        let task: Task<Void, Never> = Task { [weak self] in
            let result: Result<String, KeyboardTranslationFailure>
            do throws(KeyboardTranslationFailure) {
                result = .success(try await KeyboardTranslator.translate(text: formatted, pair: pair))
            } catch {
                result = .failure(error)
            }
            guard let self, self.translation?.requestID == requestID else {
                return
            }
            switch result {
            case .success(let translated):
                self.dropTranslation()
                self.transitionKeysIfNeeded()
                self.place(
                    formatted: keyboardTranslatedDictation(text: translated, targetLanguageCode: pair.targetLanguageCode, options: options),
                    requestID: requestID
                )
                self.refreshMicState()
            case .failure(let failure):
                self.clearLiveTyping()
                self.model.isLiveTyping = false
                self.model.translation = .failed(failure)
                self.refreshFrameLink()
            }
        }
        translation = (requestID, task)
        model.translation = .translating
        transitionKeysIfNeeded()
        refreshFrameLink()
    }

    /// Forgets the dictation's translation (inserted, cancelled, or the dictation is gone).
    private func dropTranslation() {
        translation?.task.cancel()
        translation = nil
        model.translation = nil
        refreshFrameLink()
    }

    /// Drops a translation whose dictation is no longer the finished one shown (Gistsmith ended it, another began).
    private func updateTranslation(state: KeyboardMicState) {
        guard let translation else {
            return
        }
        if case .finished = state, dictationStatus?.dictation?.requestID == translation.requestID {
            return
        }
        dropTranslation()
    }

    /// The dictation panel covers the keys while the dictation runs, and also while its text is being translated or
    /// its translation failed.
    private func dictationCoversKeys(_ state: KeyboardMicState) -> Bool {
        keyboardMicStateCoversKeys(state) || model.translation != nil
    }

    /// The keys fade into the dictation panel and back when that changed (none with Reduce Motion).
    private func transitionKeysIfNeeded() {
        guard let dictationHost, dictationHost.view.isHidden == dictationCoversKeys(model.micState) else {
            return
        }
        let duration: TimeInterval = UIAccessibility.isReduceMotionEnabled ? 0 : 0.22
        UIView.transition(with: view, duration: duration, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.refreshLayout(size: self.view.bounds.size)
        }
    }

    /// The formatted (perhaps translated) dictation into the field: replacing its live-typed words, or inserted.
    private func place(formatted: String, requestID: UUID) {
        if liveTyping?.requestID == requestID {
            commitLiveTyping(formatted: formatted, requestID: requestID)
        } else {
            insertDictation(formatted: formatted, requestID: requestID)
        }
    }

    /// The formatted dictation cased for where it goes: its first word lowercase in the middle of a sentence
    /// (`keyboardDictationCased`). Judged with the voice language's dictionary: a translation's words are not in it, so
    /// a translated dictation keeps its case.
    private func casedDictation(_ formatted: String, contextBefore: String) -> String {
        let code: String = dictationLanguageCode()
        return keyboardDictationCased(
            text: formatted, contextBefore: contextBefore, rule: autocapitalization(), locale: Locale(identifier: code),
            isCommonWord: { [weak self] (word: String) -> Bool in self?.isCommonWord(word, languageCode: code) == true }
        )
    }

    /// Whether the lowercase `word` is in the dictation language's spelling dictionary, or nil when the language has none
    /// (the vocabulary's near-miss rule then stays off). Unlike `isCommonWord` it ignores the user's own terms: "it" is an
    /// ordinary word even when "IT" is listed.
    private func commonWordVerdict(_ word: String, languageCode: String) -> Bool? {
        guard let language = keyboardLanguage(identifier: languageCode), let checkerLanguage = textCheckerLanguage(for: language) else {
            return nil
        }
        let range: NSRange = NSRange(location: 0, length: (word as NSString).length)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: checkerLanguage).location == NSNotFound
    }

    /// Whether the lowercase `word` is an ordinary dictionary word of the dictation language and no name or vocabulary
    /// term the user spells with a capital. Without a dictionary for the language: false (the case is kept).
    private func isCommonWord(_ word: String, languageCode: String) -> Bool {
        guard let language = keyboardLanguage(identifier: languageCode), let checkerLanguage = textCheckerLanguage(for: language) else {
            return false
        }
        if personalWords.contains(where: { $0 != $0.lowercased() && $0.lowercased() == word }) {
            return false
        }
        let range: NSRange = NSRange(location: 0, length: (word as NSString).length)
        return checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: checkerLanguage).location == NSNotFound
    }

    private func insertDictation(formatted: String, requestID: UUID) {
        insertedRequestID = requestID
        announceDictationNote(requestID: requestID)
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let insertion: String = keyboardDictationInsertion(text: casedDictation(formatted, contextBefore: before), contextBefore: before)
        insert(insertion)
        // Uygulamaya bildirilir ve sonuç paylaşılan klasörden hemen silinir: metin diskte kalmaz.
        acknowledge(requestID: requestID)
        lastCorrection = nil
        afterEdit()
        offerDictationUndo(keyboardInsertion(text: insertion, contextBefore: before))
    }

    /// "Dictation added · Undo" for `keyboardDictationUndoWindow`, or until the user types or leaves the field. Not
    /// offered in a field without an identifier: Undo could not tell it from another one.
    private func offerDictationUndo(_ insertion: KeyboardInsertion) {
        guard let documentID = currentDocumentID() else {
            model.insertedDictation = nil
            return
        }
        insertedDictationDocumentID = documentID
        model.insertedDictation = insertion
        Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(keyboardDictationUndoWindow))
            } catch {
                return
            }
            if self?.model.insertedDictation == insertion {
                self?.model.insertedDictation = nil
            }
        }
    }

    /// Takes the dictation just added back out, also after the cursor moved: only the exact text, found next to what was
    /// left of it (`keyboardUndoEdit`); if it was edited or cannot be found, nothing is deleted.
    private func undoInsertedDictation() {
        guard let insertion = model.insertedDictation else {
            return
        }
        guard let documentID = currentDocumentID(), documentID == insertedDictationDocumentID else {
            keyboardLogger.info("Dictation undo skipped: the field changed")
            model.insertedDictation = nil
            return
        }
        if let edit = keyboardUndoEdit(
            insertion: insertion, contextBefore: textDocumentProxy.documentContextBeforeInput ?? "",
            contextAfter: textDocumentProxy.documentContextAfterInput ?? ""
        ) {
            if edit.moveToEnd != 0 {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: edit.moveToEnd)
            }
            for _ in 0 ..< edit.deleteCount {
                textDocumentProxy.deleteBackward()
            }
            if edit.moveBack != 0 {
                textDocumentProxy.adjustTextPosition(byCharacterOffset: edit.moveBack)
            }
        } else {
            keyboardLogger.info("Dictation undo found no exact match near the cursor; nothing deleted")
        }
        lastCorrection = nil
        afterEdit()
    }

    /// The keyboard hides mid-dictation (the phone locked, the app switched, the field lost focus): the in-place
    /// dictation's words heard so far become the dictation "Paste dictation" offers, and its finished text replaces them
    /// if the transcriber still gets there. After a sent message only the words said since count.
    private func keepUnfinishedDictation() {
        let sent: String = sentDictation.map(\.sent) ?? ""
        let bridge: KeyboardBridge? = bridge
        let kept: (requestID: UUID, heard: String)? = inPlace.keepOnHide { [weak self] (requestID: UUID, text: String) in
            let finished: KeyboardHeardDictation = KeyboardHeardDictation(
                requestID: requestID, text: keyboardTextAfterSent(heard: text, sent: sent), heardAt: Date()
            )
            if let self {
                self.keptDictationFinished(finished)
            } else if let bridge {
                writeKeptDictationFinished(finished, bridge: bridge)
            }
        }
        guard let kept else {
            return
        }
        keyboardLogger.info("Keyboard hid mid-dictation; the words heard so far are kept for Paste")
        // Recorded even with no words yet, so the finished text can still take its place.
        heardDictation = KeyboardHeardDictation(requestID: kept.requestID, text: keyboardTextAfterSent(heard: kept.heard, sent: sent), heardAt: Date())
    }

    /// The finished text of a dictation kept when the keyboard hid: it replaces the words kept for it (in memory, and in
    /// the App Group while the keyboard is hidden), unless they were pasted or a newer dictation took their place.
    private func keptDictationFinished(_ finished: KeyboardHeardDictation) {
        // Recorded when it finished: newer than the words kept for it, so it wins in memory, in the file and on restore.
        guard let replaced = keyboardHeardDictationFinishing(existing: heardDictation, finished: finished) else {
            return
        }
        heardDictation = replaced
        if view.window == nil {
            storeKeptDictation()
        } else {
            refreshPastableDictation()
        }
    }

    /// The keyboard is hidden: the dictation "Paste dictation" offers goes to the App Group (iOS makes a new keyboard
    /// controller for almost every appearance, so memory does not outlive it); nothing to offer removes the file. Needs
    /// Full Access; the file is read back and deleted when the keyboard appears.
    private func storeKeptDictation() {
        guard let bridge else {
            return
        }
        let stored: KeyboardHeardDictation? = readShared(KeyboardHeardDictation.self, file: .keptDictation, bridge: bridge)
        let kept: KeyboardHeardDictation? = keyboardRestoredHeardDictation(current: heardDictation, stored: stored, insertedRequestID: insertedRequestID, now: Date())
        do {
            // A record without words yet is written too: the finished text may still take its place.
            if let kept {
                try bridge.write(kept, file: .keptDictation)
            } else {
                try bridge.remove(file: .keptDictation)
            }
        } catch {
            keyboardLogger.error("Keyboard kept dictation write failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// The dictation kept while the keyboard was hidden (by this keyboard, or by Gistsmith after an interruption) comes
    /// back into memory for "Paste dictation", and its file is deleted: dictation text stays on disk only while needed.
    private func restoreKeptDictation() {
        guard let bridge, let stored = readShared(KeyboardHeardDictation.self, file: .keptDictation, bridge: bridge) else {
            return
        }
        do {
            try bridge.remove(file: .keptDictation)
        } catch {
            keyboardLogger.error("Keyboard kept dictation delete failed: \(String(describing: error), privacy: .public)")
        }
        heardDictation = keyboardRestoredHeardDictation(current: heardDictation, stored: stored, insertedRequestID: insertedRequestID, now: Date())
        refreshPastableDictation()
    }

    /// Shows or hides "Paste dictation" for the last finished dictation that did not go in.
    private func refreshPastableDictation() {
        let pastable: String? = keyboardPastableDictation(heard: heardDictation, insertedRequestID: insertedRequestID, now: Date())
        if model.pastableDictation != pastable {
            model.pastableDictation = pastable
        }
    }

    /// Puts the last dictation that did not go in into this field.
    private func pasteDictation() {
        guard let heard = heardDictation, let text = keyboardPastableDictation(heard: heard, insertedRequestID: insertedRequestID, now: Date()) else {
            refreshPastableDictation()
            return
        }
        heardDictation = nil
        let before: String = textDocumentProxy.documentContextBeforeInput ?? ""
        let insertion: String = keyboardDictationInsertion(text: casedDictation(formattedDictation(text), contextBefore: before), contextBefore: before)
        insert(insertion)
        lastCorrection = nil
        afterEdit()
        offerDictationUndo(keyboardInsertion(text: insertion, contextBefore: before))
    }

    /// Kapsayan uygulamayı (Gistsmith) ya da Ayarlar'ı açar. Klavye uzantısı `UIApplication.shared`'e erişemez; yanıt
    /// zincirindeki uygulama nesnesine ulaşılır (bkz. spec, "Risks"). Bulunamazsa false.
    func openURL(_ url: URL) -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url, options: [:], completionHandler: nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}

/// The finished text of a dictation kept when the keyboard hid, after its controller is gone: it replaces the words kept
/// in the App Group for that dictation only (`keyboardHeardDictationFinishing`); a file already read back by a newer
/// keyboard, or holding another dictation, is left alone.
private func writeKeptDictationFinished(_ finished: KeyboardHeardDictation, bridge: KeyboardBridge) {
    do {
        let stored: KeyboardHeardDictation? = try bridge.read(KeyboardHeardDictation.self, file: .keptDictation)
        guard let stored, keyboardHeardDictationFinishing(existing: stored, finished: finished) != nil, !finished.text.isEmpty else {
            return
        }
        try bridge.write(finished, file: .keptDictation)
    } catch {
        keyboardLogger.error("Keyboard kept dictation update failed: \(String(describing: error), privacy: .public)")
    }
}

/// The display link's target: holds the keyboard weakly (a display link retains its target).
@MainActor
private final class KeyboardFrameTarget: NSObject {
    private weak var owner: KeyboardViewController?

    init(owner: KeyboardViewController) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.frameTick()
    }
}
