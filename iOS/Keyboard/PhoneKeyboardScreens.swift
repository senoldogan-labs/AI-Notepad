import AINotepadCore
import AINotepadUI
import KeyboardCore
import SwiftUI

/// Ayarlar › Klavye: hazır kartı (ya da eksik adım ve kuruluma devam), diller, kendiliğinden düzeltme, sesle yazma ve
/// hesaba bağlı bölüm (`accountSection`: klavyede toplantı notları ve sözlük). `introSection` hazır kartının hemen altındadır
/// (hesapsız ana ekranda "giriş yap" kartı; Ayarlar'da boş). Klavyenin kendi ayarları hesap istemez: aynı liste hesapsız
/// ana ekranda da durur.
struct PhoneKeyboardSettingsList<IntroSection: View, AccountSection: View>: View {
    let introSection: IntroSection
    let accountSection: AccountSection
    @State private var host: PhoneKeyboardHost = .shared
    @AppStorage(PhoneKeyboardKey.autocorrect) private var autocorrect: Bool = true
    @AppStorage(PhoneKeyboardKey.swipeTyping) private var swipeTyping: Bool = true
    @AppStorage(PhoneKeyboardKey.mechanicalSounds) private var mechanicalSounds: Bool = false
    @AppStorage(PhoneKeyboardKey.sessionMinutes) private var sessionMinutes: Int = keyboardDefaultSessionMinutes
    @AppStorage(PhoneKeyboardKey.voiceLanguage) private var voiceLanguage: String = ""
    @AppStorage(PhoneKeyboardKey.haptics) private var haptics: KeyboardHapticStrength = KeyboardTypingOptions.standard.haptics
    @AppStorage(PhoneKeyboardKey.microphoneSide) private var microphoneSide: KeyboardMicrophoneSide = KeyboardTypingOptions.standard.microphoneSide
    @AppStorage(PhoneKeyboardKey.autoCapitalization) private var autoCapitalization: Bool = KeyboardTypingOptions.standard.autoCapitalization
    @AppStorage(PhoneKeyboardKey.keyPopups) private var keyPopups: Bool = KeyboardTypingOptions.standard.keyPopups
    @AppStorage(PhoneKeyboardKey.commaPeriodKeys) private var commaPeriodKeys: Bool = KeyboardTypingChoices.standard.commaPeriodKeys
    @AppStorage(PhoneKeyboardKey.quickAccents) private var quickAccents: Bool = KeyboardTypingChoices.standard.quickAccents
    @AppStorage(PhoneKeyboardKey.emojiShortcodes) private var emojiShortcodes: Bool = KeyboardTypingChoices.standard.emojiShortcodes
    @AppStorage(PhoneKeyboardKey.deleteSwipedWordsByLetter) private var deleteSwipedWordsByLetter: Bool = KeyboardTypingChoices.standard.deleteSwipedWordsByLetter
    @AppStorage(PhoneKeyboardKey.hideWordSuggestions) private var hideWordSuggestions: Bool = KeyboardTypingChoices.standard.hideWordSuggestions
    @AppStorage(PhoneKeyboardKey.learnPerLanguage) private var learnPerLanguage: Bool = KeyboardTypingChoices.standard.learnPerLanguage
    @AppStorage(PhoneKeyboardKey.spokenPunctuation) private var spokenPunctuation: Bool = KeyboardDictationOptions.standard.spokenPunctuation
    @AppStorage(PhoneKeyboardKey.formatLists) private var formatLists: Bool = KeyboardDictationOptions.standard.formatLists
    @AppStorage(PhoneKeyboardKey.cleanUp) private var cleanUp: Bool = KeyboardDictationOptions.standard.cleanUp
    @AppStorage(PhoneKeyboardKey.endWithPeriod) private var endWithPeriod: Bool = KeyboardDictationOptions.standard.endWithPeriod
    @AppStorage(PhoneKeyboardKey.lowercase) private var lowercase: Bool = KeyboardDictationOptions.standard.lowercase
    @AppStorage(PhoneKeyboardKey.twoLanguageDictation) private var twoLanguageDictation: Bool = true
    @AppStorage(PhoneKeyboardKey.translateDictation) private var translateDictation: Bool = false
    @AppStorage(PhoneKeyboardKey.translationTarget) private var translationTarget: String = ""
    @AppStorage(PhoneKeyboardKey.dictationStyle) private var dictationStyle: KeyboardDictationStyle = .asSpoken
    @AppStorage(PhoneKeyboardKey.keyboardMode) private var keyboardMode: KeyboardMode = .full
    @AppStorage(PhoneKeyboardKey.emojiSuggestions) private var emojiSuggestions: Bool = KeyboardTypingExtras.standard.emojiSuggestions
    @AppStorage(PhoneKeyboardKey.learnsWords) private var learnsWords: Bool = KeyboardTypingExtras.standard.learnsWords
    @AppStorage(PhoneKeyboardKey.adaptiveTouch) private var adaptiveTouch: Bool = true
    @State private var languages: [KeyboardLanguage] = phoneKeyboardLanguages()
    @State private var layouts: [KeyboardLanguage: KeyboardLetterLayout] = phoneKeyboardLayouts()
    @State private var testText: String = ""
    @State private var isConfirmingEmojiClear: Bool = false
    @State private var isConfirmingTouchReset: Bool = false
    @Environment(\.scenePhase) private var scenePhase: ScenePhase

    init(@ViewBuilder introSection: () -> IntroSection, @ViewBuilder accountSection: () -> AccountSection) {
        self.introSection = introSection()
        self.accountSection = accountSection()
    }

    var body: some View {
        PhoneGroupedList {
            Section {
                readinessCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            introSection
            Section {
                ForEach(KeyboardLanguage.allCases, id: \.self) { (language: KeyboardLanguage) in
                    Button {
                        toggle(language: language)
                    } label: {
                        HStack {
                            Text(verbatim: language.endonym)
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            if languages.contains(language) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .accessibilityAddTraits(languages.contains(language) ? .isSelected : [])
                }
            } header: {
                PhoneSecondaryText {
                    Text("Klavye dilleri")
                }
            } footer: {
                PhoneSecondaryText {
                    Text("Birden çok dil seçersen klavyedeki dil tuşu aralarında geçer. Japonca, Korece ve Çince yazma yakında; sesle yazma bu dillerde de çalışır.")
                }
            }
            typingSection
            keysSection
            layoutSection
            touchSection
            emojiSection
            learnedSection
            voiceSection
            dictationTextSection
            if #available(iOS 26, *) {
                PhoneKeyboardTranslationSection(
                    isOn: $translateDictation, target: $translationTarget,
                    sourceLanguageCodes: voiceLanguage.isEmpty ? languages.map(\.rawValue) : [voiceLanguage]
                )
            }
            accountSection
            Section {
                Button {
                    host.isShowingSetup = true
                } label: {
                    PhoneSettingLabel(icon: "book", title: Text("Kurulum adımlarını yeniden göster"))
                }
                .tint(Theme.ink)
            }
            testSection
        }
        .onChange(of: syncedSettings) { host.syncShared() }
        .onAppear { host.refreshReport() }
        .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
            if phase == .active {
                host.refreshReport()
            }
        }
    }

    /// Every setting the keyboard reads from the shared config: one change handler instead of one per value keeps the
    /// body cheap enough for the type checker.
    private var syncedSettings: PhoneKeyboardSyncedSettings {
        PhoneKeyboardSyncedSettings(
            autocorrect: autocorrect, swipeTyping: swipeTyping, mechanicalSounds: mechanicalSounds, sessionMinutes: sessionMinutes,
            voiceLanguage: voiceLanguage, haptics: haptics, microphoneSide: microphoneSide,
            autoCapitalization: autoCapitalization, keyPopups: keyPopups, spokenPunctuation: spokenPunctuation,
            formatLists: formatLists, cleanUp: cleanUp, endWithPeriod: endWithPeriod, lowercase: lowercase,
            translateDictation: translateDictation, translationTarget: translationTarget, dictationStyle: dictationStyle, keyboardMode: keyboardMode,
            twoLanguageDictation: twoLanguageDictation,
            layouts: layouts, emojiSuggestions: emojiSuggestions, learnsWords: learnsWords, adaptiveTouch: adaptiveTouch,
            choices: KeyboardTypingChoices(
                commaPeriodKeys: commaPeriodKeys, quickAccents: quickAccents, emojiShortcodes: emojiShortcodes,
                deleteSwipedWordsByLetter: deleteSwipedWordsByLetter, hideWordSuggestions: hideWordSuggestions, learnPerLanguage: learnPerLanguage
            )
        )
    }

    /// One picker per enabled language: moves the letters only (the language's accents and autocorrect stay).
    private var layoutSection: some View {
        Section {
            ForEach(languages, id: \.self) { (language: KeyboardLanguage) in
                Picker(selection: layoutBinding(language: language)) {
                    ForEach(KeyboardLetterLayout.allCases, id: \.self) { (layout: KeyboardLetterLayout) in
                        Text(verbatim: layout.rawValue.uppercased()).tag(layout)
                    }
                } label: {
                    Text(verbatim: language.endonym)
                }
            }
        } header: {
            PhoneSecondaryText {
                Text("Harf düzeni")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Harfleri taşır. Aksanlar ve otomatik düzeltme dilin kendisinin kalır.")
            }
        }
    }

    private func layoutBinding(language: KeyboardLanguage) -> Binding<KeyboardLetterLayout> {
        Binding(
            get: { layouts[language] ?? keyboardNativeLayout(language: language) },
            set: { (layout: KeyboardLetterLayout) in
                layouts[language] = layout
                let stored: [String: String] = Dictionary(uniqueKeysWithValues: layouts.map { ($0.key.rawValue, $0.value.rawValue) })
                UserDefaults.standard.set(stored, forKey: PhoneKeyboardKey.layouts)
            }
        )
    }

    /// Adaptive touch: the keyboard learns where this iPhone's owner taps each key and shifts the hit areas. Progress is
    /// known only when the keyboard has reported (Full Access).
    private var touchSection: some View {
        Section {
            Toggle(isOn: $adaptiveTouch) {
                Text("Uyarlanabilir dokunuş")
                Text("Klavye hangi tuşa nereden bastığını öğrenir; metin saklamaz")
            }
            if let samples = host.report?.touchSamples {
                let progress: (learned: Int, isActive: Bool) = keyboardTouchProgress(totalSamples: samples)
                if progress.isActive {
                    Text("Etkin: \(samples) dokunuştan öğrenildi")
                        .foregroundStyle(Theme.ink.opacity(0.6))
                } else {
                    Text("Öğreniyor: \(progress.learned) / \(keyboardTouchActivationSamples) dokunuş")
                        .foregroundStyle(Theme.ink.opacity(0.6))
                }
            }
            Button("Dokunuş öğrenmesini sıfırla", role: .destructive) {
                isConfirmingTouchReset = true
            }
            .confirmationDialog("Klavyenin dokunuş öğrenmesi sıfırlansın mı?", isPresented: $isConfirmingTouchReset, titleVisibility: .visible) {
                Button("Dokunuş öğrenmesini sıfırla", role: .destructive) {
                    host.resetTouchLearning()
                }
            }
        } header: {
            PhoneSecondaryText {
                Text("Dokunuş")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Yalnız tuşlara bastığın yerlerin sapması bu iPhone'da tutulur; yazdıkların değil. Görünen bir tuşun ortası her zaman o tuş kalır. Ayar ve ilerleme için Tam Erişim gerekir.")
            }
        }
    }

    private var keysSection: some View {
        Section {
            Toggle(isOn: $commaPeriodKeys) {
                Text("Virgül ve nokta tuşları")
                Text("Boşluk çubuğunun yanına virgül ve nokta tuşu gelir; boşluk çubuğu daralır")
            }
            Toggle(isOn: $quickAccents) {
                Text("Hızlı aksan")
                Text("Harfe basılı tutup bırakınca ana aksanı yazılır (e → é); başkası için parmağını kaydır")
            }
        } header: {
            PhoneSecondaryText {
                Text("Tuşlar")
            }
        }
    }

    private var emojiSection: some View {
        Section {
            Toggle(isOn: $emojiSuggestions) {
                Text("Emoji önerileri")
                Text("Yazdığın kelimeye uyan emoji öneri çubuğunda çıkar")
            }
            Toggle(isOn: $emojiShortcodes) {
                Text("Emoji kısayolları")
                Text("“:pizza” yazınca emoji çıkar; birine dokununca yazdığın kısayolun yerine geçer")
            }
            Button("Emoji geçmişini temizle", role: .destructive) {
                isConfirmingEmojiClear = true
            }
            .confirmationDialog("Son kullanılan emojiler silinsin mi?", isPresented: $isConfirmingEmojiClear, titleVisibility: .visible) {
                Button("Emoji geçmişini temizle", role: .destructive) {
                    host.clearEmojiHistory()
                }
            }
        } header: {
            PhoneSecondaryText {
                Text("Emoji")
            }
        }
    }

    private var learnedSection: some View {
        Section {
            Toggle(isOn: $learnsWords) {
                Text("Yeni kelimeleri öğren")
                Text("Kapalıyken klavye yeni kelime öğrenmez")
            }
            Toggle(isOn: $learnPerLanguage) {
                Text("Her dili ayrı öğren")
                Text("Öğrenilenler ve geri alınan düzeltmeler yazıldığı dilde kalır; Türkçe kelime İngilizce düzeltmeyi durdurmaz")
            }
            NavigationLink {
                PhoneKeyboardLearnedView(host: host)
            } label: {
                PhoneSettingLabel(icon: "brain.head.profile", title: Text("Klavyenin öğrendikleri"))
            }
        } header: {
            PhoneSecondaryText {
                Text("Öğrenme")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Öğrenilenler yalnız bu iPhone'da kalır; hiçbir yere gönderilmez. Klavye parola ve diğer gizli alanlarda hiçbir şey öğrenmez.")
            }
        }
    }

    private var testSection: some View {
        Section {
            TextField("Klavyeyi dene…", text: $testText)
        } footer: {
            PhoneSecondaryText {
                Text("Gistsmith Klavye'yi görmek için küre tuşuna basılı tut.")
            }
        }
    }

    private var typingSection: some View {
        Section {
            Toggle("Kendiliğinden düzelt", isOn: $autocorrect)
            Toggle(isOn: $hideWordSuggestions) {
                Text("Kelime önerilerini gizle")
                Text("Öneri çubuğunda kelime önerisi çıkmaz; kendiliğinden düzeltme boşlukta yine çalışır")
            }
            Toggle("Kaydırarak yazma", isOn: $swipeTyping)
            Toggle(isOn: $deleteSwipedWordsByLetter) {
                Text("Kaydırılan kelimeyi harf harf sil")
                Text("Kapalıyken sil, kaydırarak yazdığın kelimeyi bütün siler")
            }
            .disabled(!swipeTyping)
            Toggle(isOn: $autoCapitalization) {
                Text("Otomatik büyük harf")
                Text("Cümle başını büyük harfle başlatır")
            }
            Toggle(isOn: $keyPopups) {
                Text("Tuş balonları")
                Text("Bastığın harf parmağının üstünde büyür")
            }
            Toggle("Mekanik klavye sesi", isOn: $mechanicalSounds)
            Picker("Titreşim", selection: $haptics) {
                Text("Titreşim yok").tag(KeyboardHapticStrength.off)
                Text("Hafif titreşim").tag(KeyboardHapticStrength.light)
                Text("Orta titreşim").tag(KeyboardHapticStrength.medium)
                Text("Güçlü titreşim").tag(KeyboardHapticStrength.strong)
            }
            Picker("Mikrofon tuşu", selection: $microphoneSide) {
                Text("Boşluğun solunda").tag(KeyboardMicrophoneSide.left)
                Text("Boşluğun sağında").tag(KeyboardMicrophoneSide.right)
            }
        } footer: {
            PhoneSecondaryText {
                Text("Sözlüğündeki adlar ve terimler hiç düzeltilmez. Bir düzeltmeyi geri almak için hemen ardından sile dokun. Kaydırarak yazmada parmağını harflerin üstünden kaldırmadan geçir; kelimeler bu iPhone'un sözlüğünden bulunur. Mekanik ses ve titreşim Tam Erişim ister.")
            }
    }
    }

    private var voiceSection: some View {
        Section {
            if phoneVoiceTypingAvailable() {
                Picker(selection: $keyboardMode) {
                    Text("Tam klavye").tag(KeyboardMode.full)
                    Text("Dikte çubuğu").tag(KeyboardMode.dictationBar)
                } label: {
                    Text("Klavye türü")
                    Text("Dikte çubuğunda yalnız Sesle yaz, boşluk, sil ve satır başı var; harfler için 🌐 ile başka klavyeye geç")
                }
            }
            Picker("Mikrofonu hazır tut", selection: $sessionMinutes) {
                ForEach(keyboardSessionMinuteChoices, id: \.self) { (minutes: Int) in
                    Text("\(minutes) dk").tag(minutes)
                }
            }
            Picker("Sesle yazma dili", selection: $voiceLanguage) {
                Text("Otomatik (konuştuğun dil)").tag("")
                ForEach(host.dictationLanguageCodes, id: \.self) { (code: String) in
                    Text(verbatim: Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                }
            }
            if let blocker = keyboardInPlaceBlockerShown(
                report: host.report, microphoneAllowed: phoneMicrophoneAllowed(), voiceTypingAvailable: phoneVoiceTypingAvailable()
            ) {
                PhoneKeyboardInPlaceBlockerRow(blocker: blocker, host: host)
            }
            if host.isSessionActive {
                Button("Mikrofon oturumunu bitir", role: .destructive) {
                    host.endSession(reason: "Ayarlar'dan bitirildi")
                }
            } else if #available(iOS 26, *) {
                // Klavye uygulamayı açamazsa (ya da bu derleme açmıyorsa) oturum buradan başlar.
                Button("Mikrofonu hazırla") {
                    host.startSessionManually()
                }
            }
        } header: {
            PhoneSecondaryText {
                Text("Sesle yazma")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Klavyedeki mikrofona dokununca Gistsmith dinler ve metni bu iPhone'da yazıya döker; ses hiçbir yere gönderilmez, aylık süreden düşmez. Son dikteden sonra mikrofon bu süre kadar hazır kalır (turuncu nokta görünür), sonra kapanır.")
            }
    }
    }

    private var dictationTextSection: some View {
        Section {
            Picker(selection: $dictationStyle) {
                Text("Söylendiği gibi").tag(KeyboardDictationStyle.asSpoken)
                Text("Düzenlenmiş").tag(KeyboardDictationStyle.polished)
                    .disabled(polishUnavailable != nil)
            } label: {
                Text("Yazım biçimi")
                Text("Düzenlenmiş: yanlış duyulan kelimeler, dilbilgisi ve noktalama düzelir; anlam ve dil korunur, bir şey eklenmez")
            }
            if let reason = polishUnavailable {
                Label {
                    Text(polishUnavailableText(reason))
                } icon: {
                    Image(systemName: "info.circle")
                }
                .appFont(size: 14, weight: .regular)
                .foregroundStyle(Theme.muted)
            }
            if languages.count >= 2 {
                Toggle(isOn: $twoLanguageDictation) {
                    Text("İki dilli sesle yazma")
                    Text("İki klavye dilini birlikte dinler; her parça söylendiği dilde yazılır")
                }
            }
            Toggle(isOn: $spokenPunctuation) {
                Text("Sesli noktalama")
                Text("“Virgül” ya da “soru işareti” deyince işaret yazılır")
            }
            Toggle(isOn: $formatLists) {
                Text("Listeleri biçimlendir")
                Text("“Birinci, ikinci” ya da “madde” deyince liste olur")
            }
            Toggle(isOn: $cleanUp) {
                Text("Söyleneni temizle")
                Text("“Iı”, “eee” gibi dolgular ve takılan kelimeler atılır")
            }
            Toggle(isOn: $endWithPeriod) {
                Text("Sonda nokta")
                Text("Kapalıyken son nokta atılır; ? ve ! kalır")
            }
            Toggle(isOn: $lowercase) {
                Text("Hepsi küçük harf")
                Text("Sesle yazılanı küçük harfle yazar")
            }
        } header: {
            PhoneSecondaryText {
                Text("Sesle yazılan metin")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Düzenleme bu iPhone'da Apple Intelligence ile yapılır; metin hiçbir yere gönderilmez. Düzenlenemezse metin söylendiği gibi eklenir ve klavye bunu söyler.")
            }
    }
    }

    /// Why the polished style cannot be chosen now: read on every render, as the model can finish downloading and the
    /// voice and keyboard languages can change on this page.
    private var polishUnavailable: KeyboardPolishFailure? {
        phoneKeyboardPolishUnavailableReason()
    }

    private func polishUnavailableText(_ reason: KeyboardPolishFailure) -> LocalizedStringKey {
        switch reason {
        case .requiresNewerSystem:
            "Düzenlenmiş yazım iOS 26 ister."
        case .deviceNotEligible:
            "Düzenlenmiş yazım için iPhone'un Apple Intelligence'ı desteklemesi gerekir."
        case .appleIntelligenceNotEnabled:
            "Düzenlenmiş yazım için Apple Intelligence'ı aç: Ayarlar › Apple Intelligence ve Siri."
        case .modelNotReady:
            "Apple Intelligence modeli henüz hazır değil; indirilince Düzenlenmiş seçilebilir."
        case .languageUnsupported:
            "Apple Intelligence sesle yazma dilini henüz desteklemiyor."
        case .timedOut, .rejected, .failed:
            "Apple Intelligence şu an kullanılamıyor."
        }
    }

    private var readiness: KeyboardReadiness {
        phoneKeyboardReadiness(host: host, now: Date())
    }

    /// The top of the hub: "ready" once the keyboard reported with Full Access and (where voice typing works) a dictation
    /// went through; otherwise what is missing and the button that continues the setup.
    @ViewBuilder
    private var readinessCard: some View {
        switch readiness {
        case .ready:
            VStack(alignment: .leading, spacing: 10) {
                KeyboardReadyCard(title: Text("Gistsmith Klavye hazır"), subtitle: phoneKeyboardReadySubtitle())
                // iOS gives no documented way to see that the keyboard was removed: the card stays "ready" until its last
                // report is `keyboardReportFreshness` old, so the user can start over from here.
                Button {
                    host.isShowingSetup = true
                } label: {
                    Text("Klavye listede yok mu? Kurulumu yeniden başlat")
                        .appFont(size: 14, weight: .medium)
                        .foregroundStyle(Theme.muted)
                        .underline()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        case .notSetUp:
            setupCard(
                title: Text("Klavyeyi kur"),
                detail: Text("Gistsmith Klavye'yi ekle, Tam Erişim'i aç ve bir kez kullan. Klavye Gistsmith'e haber verince burada hazır görünür."),
                action: Text("Kurulumu başlat")
            )
        case .voiceUntested:
            setupCard(
                title: Text("Sesle yazmayı dene"), detail: Text("Klavye ekli ve Tam Erişim açık. Bir dikteyle sesle yazmanın çalıştığını gör."),
                action: Text("Şimdi dene")
            )
        }
    }

    private func setupCard(title: Text, detail: Text, action: Text) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                AccentSymbolTile(symbol: "keyboard", size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    title
                        .appFont(size: 18, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    detail
                        .appFont(size: 14, weight: .regular)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                host.isShowingSetup = true
            } label: {
                action
                    .appFont(size: 16, weight: .semibold)
                    .foregroundStyle(Theme.onPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.primary, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(cornerRadius: 22)
    }

    private func toggle(language: KeyboardLanguage) {
        var updated: [KeyboardLanguage] = languages
        if let index = updated.firstIndex(of: language) {
            guard updated.count > 1 else {
                return
            }
            updated.remove(at: index)
        } else {
            updated.append(language)
        }
        languages = updated
        UserDefaults.standard.set(updated.map(\.rawValue), forKey: PhoneKeyboardKey.languages)
        host.syncShared()
    }
}

/// Klavyeden açılınca görünen sayfa: mikrofon hazır; kullanıcı ◀ ile ya da alt kenarda sağa kaydırarak uygulamasına
/// döner ve klavyede yeniden dokununca dikte orada başlar. Mikrofon açılamadıysa (izin, süren kayıt) nedeni gösterir.
struct PhoneKeyboardSessionSheet: View {
    let host: PhoneKeyboardHost
    @Environment(\.panelAppearance) private var appearance: PanelAppearance

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 12)
            Image(systemName: isListening ? "waveform" : "mic.fill")
                .appFont(size: 34, weight: .semibold)
                .foregroundStyle(appearance.accent.color)
                .frame(width: 84, height: 84)
                .background(appearance.accent.softFill(tintOpacity: 0.14), in: Circle())
                .symbolEffect(.variableColor.iterative, isActive: isListening)
                .accessibilityHidden(true)
            Text(title)
                .appTitleFont(size: 26, weight: .semibold)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let text = host.dictation?.partialText, !text.isEmpty {
                Text(verbatim: text)
                    .appFont(size: 17, weight: .regular)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(5)
                    .truncationMode(.head)
                    .padding(.horizontal, 8)
            }
            // The keyboard's first tap only warms the microphone: iOS has no API to return to the other app, so the
            // user goes back and taps again; the dictation then runs in the keyboard. The steps are shown until the first
            // dictation worked; after that the title is enough (the Dynamic Island and the orange dot say the rest).
            if host.dictation?.phase != .failed, host.isSessionActive, host.lastDictationSucceededAt == nil {
                KeyboardStepList(
                    steps: [
                        AttributedString(localized: "Uygulamana dön: sol üstteki **◀**'e dokun ya da alt kenarda sağa kaydır"),
                        AttributedString(localized: "Klavyede **mikrofona** yeniden dokun ve konuş; metin orada yazılır"),
                    ],
                    footnote: nil
                )
            }
            Spacer()
            if isListening {
                Button {
                    host.finishDictation()
                } label: {
                    PhonePrimaryButtonLabel(title: "Dikteyi bitir")
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private var isListening: Bool {
        guard let phase = host.dictation?.phase else {
            return false
        }
        return phase == .listening || phase == .preparing
    }

    private var title: LocalizedStringKey {
        switch host.dictation?.phase {
        case .preparing:
            "Hazırlanıyor…"
        case .listening:
            "Dinliyorum"
        case .finishing:
            "Yazıya dökülüyor…"
        case .finished:
            "Metin hazır"
        case .failed:
            failureTitle
        case nil:
            host.isSessionActive ? "Mikrofon hazır" : "Mikrofon kapalı"
        }
    }

    private var failureTitle: LocalizedStringKey {
        switch host.dictation?.failure {
        case .recordingMeeting:
            "Toplantı kaydı sürüyor; mikrofon toplantıda."
        case .microphoneDenied:
            "Mikrofon izni kapalı."
        case .unsupportedLanguage:
            "Bu dil için cihaz içi dikte yok."
        case .noSpeech:
            "Konuşma duyulmadı."
        case .failed, nil:
            "Yazıya dökülemedi."
        }
    }
}

/// The pop-up after the keyboard's first tap opened the app: the microphone is ready, the user goes back to the app they
/// were typing in. It closes itself after `handoffDisplaySeconds` (or when the app leaves the foreground) and the app is
/// left on its home screen via `onFinish`. iOS gives no API to return to the previous app: the user takes the system's
/// "◀ app" back link (top left) or swipes right along the bottom edge. A failed microphone start swaps it for the
/// session sheet, which says why (`PhoneKeyboardHost.microphoneFailed`).
struct PhoneKeyboardHandoffPopup: View {
    let host: PhoneKeyboardHost
    let onFinish: @MainActor () -> Void
    @Environment(\.panelAppearance) private var appearance: PanelAppearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool
    @Environment(\.scenePhase) private var scenePhase: ScenePhase

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "waveform")
                    .appFont(size: 30, weight: .semibold)
                    .foregroundStyle(appearance.accent.color)
                    .frame(width: 72, height: 72)
                    .background(appearance.accent.softFill(tintOpacity: 0.14), in: Circle())
                    .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                    .accessibilityHidden(true)
                Text("Mikrofon hazır")
                    .appTitleFont(size: 22, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                PhoneSecondaryText {
                    Text("Yazdığın uygulamaya dön; klavyedeki mikrofona dokununca sesle yazma başlar.")
                        .appFont(size: 15, weight: .regular)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(24)
            .frame(maxWidth: 320)
            .cardSurface(cornerRadius: 28)
            .padding(24)
            .accessibilityElement(children: .combine)
        }
        .transition(.opacity)
        .task {
            do {
                try await Task.sleep(for: .seconds(handoffDisplaySeconds))
            } catch {
                return
            }
            onFinish()
        }
        .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
            if phase == .background {
                onFinish()
            }
        }
    }
}

/// How long the hand-off pop-up stays before it closes by itself.
let handoffDisplaySeconds: Double = 1.5

/// Klavyeden soru gelince görünen sayfa: soru, cevaplanırken bekleme, sonra cevabın önizlemesi; kullanıcı uygulamasına
/// döner, cevap klavyede "Ekle" ile eklenir.
struct PhoneKeyboardAskSheet: View {
    let host: PhoneKeyboardAskHost
    @Environment(\.panelAppearance) private var appearance: PanelAppearance

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 12)
            Image(systemName: "sparkles")
                .appFont(size: 30, weight: .semibold)
                .foregroundStyle(appearance.accent.color)
                .frame(width: 76, height: 76)
                .background(appearance.accent.softFill(tintOpacity: 0.14), in: Circle())
                .accessibilityHidden(true)
            if let question = host.sheet.question {
                Text(verbatim: question)
                    .appFont(size: 17, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
            }
            Group {
                switch host.sheet {
                case .answering, .idle:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Gistsmith toplantılarına bakıyor…")
                    }
                case .answered(_, _, let answer, _):
                    Text(verbatim: answer)
                        .lineLimit(8)
                case .failed(_, _, let reason, _):
                    Text(verbatim: reason)
                }
            }
            .appFont(size: 15, weight: .regular)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            if !isFailed {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.uturn.backward")
                        .foregroundStyle(appearance.accent.color)
                        .accessibilityHidden(true)
                    Text("Uygulamana dön: cevap hazır olunca klavyenin üstünde görünür, \"Ekle\" ile eklersin.")
                        .appFont(size: 15, weight: .regular)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .cardSurface(cornerRadius: 18)
            }
            Spacer()
            Button {
                host.dismiss()
            } label: {
                PhonePrimaryButtonLabel(title: "Tamam")
            }
        }
        .padding(24)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private var isFailed: Bool {
        if case .failed = host.sheet {
            return true
        }
        return false
    }
}

/// The ready card's sentence: with voice typing, how to start it; without (iOS 18–25), typing only.
func phoneKeyboardReadySubtitle() -> Text {
    phoneVoiceTypingAvailable()
        ? Text("Sevdiğin uygulamalarda kullanmaya başla: 🌐 ile Gistsmith'e geç, mikrofona dokun ve konuş.")
        : Text("Sevdiğin uygulamalarda yazmaya başla. Sesle yazma iOS 26 ister.")
}

/// The keyboard's state from its last Full Access report and the last inserted dictation, or the state forced by
/// `--klavye-durum` in Debug: Settings › Keyboard, the home screen's tip and the onboarding's last page read it.
@MainActor
func phoneKeyboardReadiness(host: PhoneKeyboardHost, now: Date) -> KeyboardReadiness {
    if let forced = PhoneKeyboardHubDebug.forcedReadiness {
        return forced
    }
    return keyboardReadiness(
        lastFullAccessReportAt: keyboardFullAccessSeenAt(report: host.report), lastDictationSucceededAt: host.lastDictationSucceededAt,
        voiceTypingAvailable: phoneVoiceTypingAvailable(), now: now
    )
}

/// Debug: a hub state forced by `--klavye-durum <durum>` (screenshots); nil in normal use.
@MainActor
enum PhoneKeyboardHubDebug {
    static var forcedReadiness: KeyboardReadiness?
}

/// The `--klavye-durum` value of each hub state.
func keyboardReadiness(launchValue: String) -> KeyboardReadiness? {
    switch launchValue {
    case "kurulmadi": .notSetUp
    case "denenmedi": .voiceUntested
    case "hazir": .ready
    default: nil
    }
}

/// Oturum açıkken Ayarlar › Klavye'nin hesaba bağlı bölümü: klavyede toplantı notları (açık/kapalı) ve tanıma sözlüğü.
struct PhoneKeyboardMeetingNotesSection: View {
    @State private var host: PhoneKeyboardHost = .shared
    @AppStorage(PhoneKeyboardKey.meetingNotes) private var meetingNotes: Bool = false

    var body: some View {
        Section {
            Toggle("Klavyede toplantı notları", isOn: $meetingNotes)
            NavigationLink(value: PhoneRoute.settingsPage(.recording)) {
                PhoneSettingLabel(icon: "character.book.closed", title: Text("Tanıma sözlüğü"))
            }
        } header: {
            PhoneSecondaryText {
                Text("Gistsmith'ten")
            }
        } footer: {
            PhoneSecondaryText {
                Text("Açıkken son toplantılarının özeti ve görevleri klavyeden her uygulamaya eklenebilir; toplantılardaki adlar önerilere girer. Liste yalnız bu iPhone'da kalır. Tanıma sözlüğün toplantılarda, Sor'da ve klavyede aynıdır.")
            }
        }
        .onChange(of: meetingNotes) { host.syncShared() }
    }
}

/// Hesapsız klavyede Ayarlar › Klavye'nin hesaba bağlı bölümü yerine: sakin bir kart, "Toplantı notları için hesap gerekir"
/// ve giriş. Klavyenin kendisi hesap istemez; bu yalnız toplantı notlarını ve Sor'u anlatır.
struct PhoneKeyboardSignInCard: View {
    /// "Giriş yap": hesapsız ana ekran kapanır, giriş kapısı açılır.
    let signIn: () -> Void

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    AccentSymbolTile(symbol: "text.badge.checkmark", size: 44)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Toplantı notları için hesap gerekir")
                            .appFont(size: 18, weight: .semibold)
                            .foregroundStyle(Theme.ink)
                        Text("Yazmak ve sesle yazmak hesapsız çalışır. Gistsmith toplantılarını dinleyip not yazsın, klavyeden sorularını yanıtlasın istersen giriş yap.")
                            .appFont(size: 14, weight: .regular)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button(action: signIn) {
                    PhonePrimaryButtonLabel(title: "Giriş yap")
                }
                .buttonStyle(.plain)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface(cornerRadius: 22)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }
}

/// The keyboard settings the shared config carries, compared as one value.
private struct PhoneKeyboardSyncedSettings: Equatable {
    let autocorrect: Bool
    let swipeTyping: Bool
    let mechanicalSounds: Bool
    let sessionMinutes: Int
    let voiceLanguage: String
    let haptics: KeyboardHapticStrength
    let microphoneSide: KeyboardMicrophoneSide
    let autoCapitalization: Bool
    let keyPopups: Bool
    let spokenPunctuation: Bool
    let formatLists: Bool
    let cleanUp: Bool
    let endWithPeriod: Bool
    let lowercase: Bool
    let translateDictation: Bool
    let translationTarget: String
    let dictationStyle: KeyboardDictationStyle
    let keyboardMode: KeyboardMode
    let twoLanguageDictation: Bool
    let layouts: [KeyboardLanguage: KeyboardLetterLayout]
    let emojiSuggestions: Bool
    let learnsWords: Bool
    let adaptiveTouch: Bool
    let choices: KeyboardTypingChoices
}
