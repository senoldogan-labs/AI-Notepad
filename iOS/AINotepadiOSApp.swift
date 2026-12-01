import AINotepadCore
import KeyboardCore
import AINotepadUI
import AppIntents
import Combine
import CoreSpotlight
import os
import SwiftUI
import UIKit
import UserNotifications

private let phoneAppLogger: Logger = Logger(subsystem: "com.senoldogan.AINotepad", category: "App")

/// iPhone uygulaması (Gistsmith): önce giriş (Apple ya da Google, Mac'teki Gistsmith'le aynı hesap), sonra bir kez yapay
/// zekâ işleme açıklaması, sonra tek ana ekran (bugün, geçmiş toplantılar, altta "Bir şey sor" ve kayıt düğmesi; görevler,
/// arama, ayarlar ve kitaplık bir dokunuş ötede). Mac'le aynı çekirdeği ve görünümü kullanır; toplantılar giriş yapan hesabın bu iPhone'daki klasöründe durur (iCloud eşitlemesi yok).
@main
struct AINotepadiOSApp: App {
    /// Abonelik hesabı (giriş, hak durumu, toplantı oturumu); Mac'teki Gistsmith'le ortak.
    private let account: HostedAccount
    /// Yüklü hesabın bellekteki verisi (toplantılar, kaydedici, Sor, çalar); hesap değişince yenisi kurulur.
    @State private var sessions: PhoneSessionHost
    @State private var router: PhoneRouter
    @State private var calendar: PhoneCalendar
    /// Çökme raporları (MetricKit; yalnız bu iPhone'da, Ayarlar'da gösterilir).
    @State private var crashReports: CrashReportCenter = CrashReportCenter()
    /// Paylaşım sayfasından gelen ses dosyaları (ör. iPhone'un arama kaydı): giriş ve açıklama bitince içe aktarılır.
    @State private var sharedFiles: PhoneSharedFileInbox = PhoneSharedFileInbox()
    /// Apple Watch app link (WatchConnectivity): state for the Watch, its commands and its recordings.
    private let watchLink: PhoneWatchLink
    /// Home Screen quick actions arrive through its scene delegate (`PhoneQuickActionCenter`).
    @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate: PhoneAppDelegate

    init() {
        // Yarıda kalan işlemeyi sürdüren sistem görevi açılış bitmeden kaydedilmeli.
        ProcessingResumeScheduler.shared.register()
        registerPhoneDefaults()
        keepPhoneLegacyNoteLanguage(defaults: .standard)
        choosePhoneMeetingLanguageOnFirstRun(defaults: .standard)
        // Tema ilk kareden önce uygulanır.
        ThemeStore.shared.apply(choice: resolvedThemeChoice(
            storedFamily: UserDefaults.standard.string(forKey: PhoneSettingsKey.themeFamily),
            storedTheme: UserDefaults.standard.string(forKey: PhoneSettingsKey.theme), defaultTheme: .system
        ))
        #if DEBUG
        // `--karsilama` (yalnız Debug, görsel kontrol): ilk açılış karşılaması yeniden gösterilir.
        if CommandLine.arguments.contains("--karsilama") {
            UserDefaults.standard.removeObject(forKey: PhoneSettingsKey.onboardingCompleted)
            // `--karsilama-adim <adım>` (welcome, calendar, permissions, sample, ready): karşılama o adımdan açılır.
            if let index = CommandLine.arguments.firstIndex(of: "--karsilama-adim"), CommandLine.arguments.indices.contains(index + 1) {
                UserDefaults.standard.set(CommandLine.arguments[index + 1], forKey: onboardingStepKey)
            } else {
                UserDefaults.standard.removeObject(forKey: onboardingStepKey)
            }
        }
        #endif
        #if DEBUG
        if isDemoMode {
            activatePhoneDemoAccount()
        }
        // `--klavye-hesapsiz` (yalnız Debug, görsel kontrol): "Klavyeyi hesapsız kullan" seçilmiş gibi klavyenin kendi ana
        // ekranı açılır (oturum yoksa; `--tanitim` sahte hesabı giriş yapmış sayılır). `--klavye-kurulum` ve
        // `--klavye-durum` bu ekranda da çalışır.
        if CommandLine.arguments.contains("--klavye-hesapsiz") {
            UserDefaults.standard.set(true, forKey: PhoneSettingsKey.keyboardWithoutAccount)
        }
        applyKeyboardLaunchArguments()
        #endif
        // Hesap toplantılardan önce okunur: oturum varsa o hesabın verisi yüklenir (yoksa toplantı klasörü açılmaz).
        let account: HostedAccount = HostedAccount.shared
        #if DEBUG
        if isDemoMode {
            // `--abone`: sahte hesap App Store abonesi açılır (hesap ekranı, davet; görsel kontrol).
            if CommandLine.arguments.contains("--abone") {
                // `--pro` ile Pro abonesi (Kişisel'e dönüşü görmek için).
                let tier: HostedTier = CommandLine.arguments.contains("--pro") ? .pro : .personal
                account.showAccountForDemo(entitlements: phoneDemoAppStoreEntitlements(now: Date(), tier: tier), referral: phoneDemoReferral(now: Date()))
            } else {
                account.showAccountForDemo(entitlements: phoneDemoEntitlements(now: Date()), referral: nil)
            }
            // `--ekran asistan`: yapay zekâ asistanı erişimi açık, iki bağlı asistan; `--reddedilen` ile yükleme bitmiş ve
            // sunucunun kabul etmediği toplantılar var (görsel kontrol; sunucuya gidilmez).
            if launchPath(arguments: CommandLine.arguments).last == .assistantAccess {
                if CommandLine.arguments.contains("--reddedilen") {
                    HostedAssistantCenter.shared.showRefusedForDemo(now: Date())
                } else {
                    HostedAssistantCenter.shared.showForDemo(now: Date())
                }
            }
            // The demo account counts as agreed to the AI disclosure; `--aciklama` shows the disclosure (visual check).
            HostedAIConsentCenter.shared.load(userID: nil)
            // `--karsilama`: ilk açılış karşılaması gösterilir (görsel kontrol).
            UserDefaults.standard.set(!CommandLine.arguments.contains("--karsilama"), forKey: PhoneSettingsKey.onboardingCompleted)
        }
        #endif
        self.account = account
        // App Store aboneliği (RevenueCat): oturum varsa hesabın kimliğiyle; tanıtım modunda anonim (sahte hesabın kimliği
        // RevenueCat'e gönderilmez). Anahtar yoksa abonelik ekranı nedeni gösterir.
        do {
            #if DEBUG
            try AppStorePurchases.shared.configure(userID: isDemoMode ? nil : account.signedInUserIDCache)
            #else
            try AppStorePurchases.shared.configure(userID: account.signedInUserIDCache)
            #endif
        } catch {
            phoneAppLogger.error("RevenueCat yapılandırılamadı, hata: \(String(describing: error), privacy: .public)")
        }
        let calendar: PhoneCalendar = PhoneCalendar()
        let sessions: PhoneSessionHost = PhoneSessionHost(session: makePhoneAccountSession(calendar: calendar))
        let router: PhoneRouter = PhoneRouter(path: launchPath(arguments: CommandLine.arguments))
        router.isLibraryOpen = launchOpensLibrary(arguments: CommandLine.arguments)
        router.isMacAppIntroOpen = launchOpensMacAppIntro(arguments: CommandLine.arguments)
        router.isAskHistoryOpen = launchOpensAskHistory(arguments: CommandLine.arguments)
        #if DEBUG
        // `--hizli-eylem kayit|destek|depolama` (Debug only, visual check): as if that Home Screen quick action was used.
        if let action = launchQuickAction(arguments: CommandLine.arguments) {
            PhoneQuickActionCenter.shared.pending = action
        }
        #endif
        _sessions = State(initialValue: sessions)
        _router = State(initialValue: router)
        _calendar = State(initialValue: calendar)
        // Kısayollar, Denetim Merkezi ve canlı etkinlikteki niyetler yüklü hesabın kaydedicisine ve gezinmeye buradan
        // ulaşır (hesap değişince kaydedici değişir, kayıt yeri değişmez).
        AppDependencyManager.shared.add(dependency: sessions)
        AppDependencyManager.shared.add(dependency: router)
        // Apple Watch: started here so a background launch by the Watch (a command, a recording) finds it ready.
        let watchLink: PhoneWatchLink = PhoneWatchLink(sessions: sessions, calendar: calendar, account: account)
        watchLink.start()
        self.watchLink = watchLink
        // Toplantılara sor, açık görevler, toplantıyı aç ve Spotlight sonucu yüklü hesaba buradan ulaşır.
        MeetingIntentsHost.backend = PhoneMeetingIntentsBackend(sessions: sessions, router: router, account: account)
        // Toplantı hatırlatmasındaki taze "Kaydı başlat" kaydı başlatır (kısayoldaki gibi); bildirime dokunmak ya da
        // eski bildirim yalnız ana ekranı açar (bkz. `meetingNotificationTap`).
        PhoneNotificationDelegate.onMeetingNotification = { (isStartAction: Bool, deliveredAt: Date) -> Void in
            router.showHome()
            let recorder: PhoneRecorder = sessions.session.recorder
            guard meetingNotificationTap(isStartAction: isStartAction, deliveredAt: deliveredAt, now: Date(), isRecording: recorder.phase != .idle) == .startRecording else {
                return
            }
            Task { await recorder.start() }
        }
        // "Toplantı bitti mi?": "Kaydı bitir" uygulamayı açmadan bitirir, "Sürüyor" soruyu kapatır.
        // Bildirim kayda bağlıdır: bayat bildirimin "Kaydı bitir"i yeni bir kaydı bitirmez (kimliksiz eski bildirim yok
        // sayılır).
        PhoneNotificationDelegate.onMeetingOverResponse = { (finish: Bool, recordingID: RecordingID?) -> Void in
            let recorder: PhoneRecorder = sessions.session.recorder
            guard let recordingID, recordingID == recorder.recordingID else {
                phoneAppLogger.info("Başka kayda ait \"Toplantı bitti mi?\" yanıtı yok sayıldı")
                return
            }
            if finish {
                recorder.stop(target: .recording(recordingID))
            } else {
                recorder.dismissMeetingOverPrompt()
            }
        }
        // Not hazır, görev günü, haftalık özet ve kayıtsız hafta bildirimleri: dokunma yerini açar, "Tamamlandı" görevi
        // uygulamayı öne getirmeden işaretler (arka planda açıldıysa önce hesabın adı ve toplantıları okunur).
        PhoneNotificationDelegate.onEngagementResponse = { (route: EngagementRoute) async -> Void in
            switch route {
            case .openMeeting(let meetingID):
                router.show(meetingID: meetingID)
            case .openTasks:
                router.showTasks()
            case .openRecording:
                router.showHome()
            case .completeTask(let meetingID, let taskKey):
                guard account.isAccountDataLoaded else {
                    phoneAppLogger.warning("Bildirimdeki görev işaretlenemedi: hesap verisi yüklü değil, toplantı: \(meetingID, privacy: .public)")
                    return
                }
                let store: PhoneStore = sessions.session.store
                if !store.isLoaded {
                    store.loadIdentity()
                    await store.reloadAndWait()
                }
                store.completeTaskFromNotification(meetingID: meetingID, taskKey: taskKey)
            case .plans:
                // Deneme hatırlatması: abonelik ekranı açılır.
                router.showHome()
                account.recordConversion(.trialReminderTapped(channel: .notification))
                account.showPlans()
            }
        }
        // "Sonra hatırlat" bildirimi: Ayarlar'da Mac uygulamasının sayfası yeniden açılır.
        PhoneNotificationDelegate.onMacAppReminder = { () -> Void in
            router.showMacAppIntro()
        }
        UNUserNotificationCenter.current().delegate = PhoneNotificationDelegate.shared
        EngagementNotifier.shared.start { () -> EngagementDataState in
            phoneEngagementDataState(store: sessions.session.store, account: account)
        }
    }

    var body: some Scene {
        WindowGroup {
            PhoneAppRoot(account: account, sessions: sessions, router: router, calendar: calendar, crashReports: crashReports)
            .modifier(PhoneAppearanceModifier())
            // Home Screen quick actions: record, contact support, clear storage (reads the Watch link set below).
            .modifier(PhoneQuickActionHandler(sessions: sessions, router: router, account: account))
            // Paylaşım sayfasındaki "Gistsmith" (ses dosyası türleri project.yml'de): giriş kapısı açıkken gelen dosya da
            // kaybolmaz, ana ekran açılınca içe aktarılır (`PhoneImportHost`).
            .environment(sharedFiles)
            .environment(watchLink)
            // `gistsmith://…` ve evrensel bağlantılar (`https://gistsmith.com/m/<kimlik>`) yerini açar; geri kalan adres
            // paylaşım sayfasından gelen dosyadır.
            .onOpenURL { (url: URL) in
                // Klavyenin bağlantıları (sesle yazma, kurulum): yalnız iPhone'da, `appLinkRoute`'tan önce.
                if let keyboardRoute = keyboardLinkRoute(url: url) {
                    PhoneKeyboardHost.shared.open(route: keyboardRoute)
                    return
                }
                guard let route = appLinkRoute(url: url) else {
                    sharedFiles.receive(url: url)
                    return
                }
                let store: PhoneStore = sessions.session.store
                openPhoneAppLink(route: route, router: router, account: account, meetingIDs: store.meetings.map(\.id) + store.deletedMeetings.map(\.id))
            }
            // Spotlight'taki toplantı sonucu bağlantı gibi açılır: oturum yoksa ya da toplantılar henüz okunmadıysa yeri
            // yığında bekler (girişten, okumadan sonra eşleşir), hesapta yoksa "Toplantı bulunamadı".
            .onContinueUserActivity(CSSearchableItemActionType) { (activity: NSUserActivity) in
                guard let meetingID = spotlightMeetingID(activity: activity) else {
                    return
                }
                let store: PhoneStore = sessions.session.store
                openPhoneAppLink(
                    route: .meeting(meetingID), router: router, account: account, meetingIDs: store.meetings.map(\.id) + store.deletedMeetings.map(\.id)
                )
            }
            // An AI feature (Record, Ask, Siri, the keyboard's Ask) was used without consent: the disclosure with "Agree" /
            // "Not now" (App Review 5.1.2(i)).
            .sheet(isPresented: Binding<Bool>(
                get: { HostedAIConsentCenter.shared.isPromptRequested && !HostedAIConsentCenter.shared.needsPrompt && !account.requiresSignIn },
                set: { (shown: Bool) -> Void in
                    if !shown {
                        HostedAIConsentCenter.shared.isPromptRequested = false
                    }
                }
            )) {
                PhoneAIDisclosure(consent: HostedAIConsentCenter.shared)
                    .modifier(PhoneAppearanceModifier())
            }
            .sheet(isPresented: Binding<Bool>(
                get: { PhoneKeyboardHost.shared.isShowingSetup }, set: { PhoneKeyboardHost.shared.isShowingSetup = $0 }
            )) {
                PhoneKeyboardSetupFlow(host: PhoneKeyboardHost.shared)
                    .modifier(PhoneAppearanceModifier())
            }
            .sheet(isPresented: Binding<Bool>(
                get: { PhoneKeyboardAskHost.shared.isShowingSheet }, set: { PhoneKeyboardAskHost.shared.isShowingSheet = $0 }
            )) {
                PhoneKeyboardAskSheet(host: PhoneKeyboardAskHost.shared)
                    .modifier(PhoneAppearanceModifier())
            }
            .sheet(isPresented: Binding<Bool>(
                get: { PhoneKeyboardHost.shared.isShowingSessionScreen }, set: { PhoneKeyboardHost.shared.isShowingSessionScreen = $0 }
            )) {
                PhoneKeyboardSessionSheet(host: PhoneKeyboardHost.shared)
                    .modifier(PhoneAppearanceModifier())
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .overlay {
                if PhoneKeyboardHost.shared.isShowingHandoff {
                    PhoneKeyboardHandoffPopup(host: PhoneKeyboardHost.shared) { () -> Void in
                        PhoneKeyboardHost.shared.isShowingHandoff = false
                        // Home, not the page the link happened to find (e.g. the keyboard settings), unless a recording
                        // is what the user is looking at.
                        if !PhoneKeyboardHost.shared.isRecordingMeeting() {
                            router.showHome()
                        }
                    }
                    .modifier(PhoneAppearanceModifier())
                }
            }
            .animation(.easeOut(duration: 0.2), value: PhoneKeyboardHost.shared.isShowingHandoff)
            .task {
                // Çıkış ve hesap silme klavyedeki toplantı listesini ve sözlüğü de siler.
                account.onLocalSessionCleared = { () -> Void in
                    PhoneKeyboardHost.shared.clearAccountData()
                    PhoneKeyboardAskHost.shared.clearAccountData()
                }
                PhoneKeyboardHost.shared.start()
                PhoneKeyboardAskHost.shared.start()
                PhoneKeyboardHost.shared.syncShared()
                crashReports.start()
                HostedTelemetryCenter.shared.start()
                // Hesap ve hak durumu açılışta okunur (Mac'te `AINotepadApp`'teki gibi): oturum varken giriş kapısı
                // görünmez, okumayı başka hiçbir şey başlatmaz; yoksa Ayarlar'daki hesap satırı "okunuyor"da kalırdı.
                await account.readUnknownStatus()
            }
        }
    }
}

/// Kullanıcının görünüm ayarları (vurgu rengi, yazı tipi, yazı ölçeği, okuma metni boyutu, satır aralığı ve canlı metnin
/// alt boşluğu) tüm arayüze: ortam, yazı ve renk tonu; ayar değişince hemen uygulanır. Sistemin yazı boyutu (Dinamik Yazı)
/// ayarların üstüne çarpılır.
struct PhoneAppearanceModifier: ViewModifier {
    @AppStorage(PhoneSettingsKey.accent) private var accent: String = PanelAppearance.standard.accent.rawValue
    @AppStorage(PhoneSettingsKey.themeFamily) private var themeFamily: String?
    @AppStorage(PhoneSettingsKey.theme) private var theme: String?
    @AppStorage(PhoneSettingsKey.fontDesign) private var fontDesign: String = PanelAppearance.standard.fontChoice.storageValue
    @AppStorage(PhoneSettingsKey.uiScale) private var uiScale: Double = PhoneAppearanceDefault.uiScale
    @AppStorage(PhoneSettingsKey.textSize) private var textSize: Double = PhoneAppearanceDefault.textSize
    @AppStorage(PhoneSettingsKey.lineSpacing) private var lineSpacing: Double = PanelAppearance.standard.lineSpacing
    @AppStorage(PhoneSettingsKey.bottomSpacing) private var bottomSpacing: Double = PanelAppearance.standard.bottomSpacing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize: DynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight: LegibilityWeight?

    func body(content: Content) -> some View {
        let standard: PanelAppearance = .standard
        let titleFace: TitleFace = resolvedThemeChoice(storedFamily: themeFamily, storedTheme: theme, defaultTheme: .system).family.palette.titleFace
        let appearance: PanelAppearance = resolvedPanelAppearance(stored: StoredAppearance(
            fontDesign: fontDesign, uiScale: uiScale, textSize: textSize, lineSpacing: lineSpacing, bottomSpacing: bottomSpacing,
            accent: accent, surface: standard.surface.rawValue, surfaceOpacity: standard.surfaceOpacity
        ), isFontFamilyUsable: isPhoneFontFamilyUsable)
        .dynamicTypeScaled(factor: dynamicTypeFactor(size: dynamicTypeSize))
        .withBoldText(legibilityWeight == .bold)
        content
            .environment(\.panelAppearance, appearance)
            .fontDesign(appearance.systemFontDesign)
            .font(appearance.font(size: 15, weight: .regular))
            .tint(appearance.accent.color)
            // Menü biçimli seçiciler ve sistem sayfaları rengi SwiftUI ortamından değil pencereden alır.
            .onChange(of: accent, initial: true) { (_: String, _: String) in
                applyWindowTint(color: UIColor(appearance.accent.color))
            }
            // Gezinme çubuğu başlıkları UIKit'te çizilir: görünüm değişince (yazı, ölçek, Dinamik Yazı) onlara da yazılır.
            .onChange(of: NavigationTitleStyle(appearance: appearance, face: titleFace), initial: true) { (_: NavigationTitleStyle, new: NavigationTitleStyle) in
                applyNavigationTitleFont(appearance: new.appearance, face: new.face)
            }
            .onChange(of: fontDesign, initial: true) { (_: String, storage: String) in
                if case .installed(let family) = AppFontChoice.parse(storage: storage), !isPhoneFontFamilyUsable(family: family) {
                    phoneAppLogger.warning("Seçili yazı ailesi yüklü değil ya da Türkçe harflerin hepsini çizmiyor, varsayılan yazı kullanılıyor; aile: \(family, privacy: .public)")
                }
            }
    }
}

/// Dinamik Yazı boyutunun gövde metnine göre çarpanı (varsayılan boyutta 1; en çok `maximumDynamicTypeFactor`).
private func dynamicTypeFactor(size: DynamicTypeSize) -> Double {
    let traits: UITraitCollection = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    let base: CGFloat = 17
    return dynamicTypeFactor(scaledBody: Double(UIFontMetrics(forTextStyle: .body).scaledValue(for: base, compatibleWith: traits)), defaultBody: Double(base))
}

/// Gezinme çubuğu başlıklarının görünümü: yazı ayarları ve paletin başlık yazısı (biri değişince çubuklara yeniden yazılır).
private struct NavigationTitleStyle: Equatable {
    let appearance: PanelAppearance
    let face: TitleFace
}

/// Gezinme çubuğu başlıkları seçili ailede ve arayüz ölçeğinde (UIKit çizer; SwiftUI'nin yazı ortamını okumaz; ölçek
/// `navigationTitleScale` ile sınırlı): yeni çubuklar için görünüm vekiline, açık olanlara da hemen yazılır (ayar
/// değişince sayfayı kapatıp açmak gerekmesin). Boyutlar iOS'un standart başlıklarıdır (satır içi 17 pt yarı kalın, büyük
/// başlık 34 pt kalın).
private func applyNavigationTitleFont(appearance: PanelAppearance, face: TitleFace) {
    let scale: CGFloat = CGFloat(navigationTitleScale(uiScale: appearance.uiScale))
    // "Kalın Metin"de gömülü ve yüklü aileler de kalınlaşır (`legibleWeight` ile aynı ~200 birim; SF'yi UIKit kendisi
    // kalınlaştırır).
    let bolder: Bool = appearance.boldText && appearance.systemFontDesign == nil
    let inline: UIFont = platformFont(choice: appearance.fontChoice, points: 17 * scale, weight: bolder ? .heavy : .semibold)
    let large: UIFont = platformTitleFont(choice: appearance.fontChoice, face: face, points: 34 * scale, weight: bolder ? .black : .bold)
    let proxy: UINavigationBar = UINavigationBar.appearance()
    proxy.titleTextAttributes = [.font: inline]
    proxy.largeTitleTextAttributes = [.font: large]
    for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else {
            continue
        }
        for window in windowScene.windows {
            for bar in navigationBars(view: window) {
                bar.standardAppearance = titled(appearance: bar.standardAppearance, inline: inline, large: large)
                bar.compactAppearance = bar.compactAppearance.map { titled(appearance: $0, inline: inline, large: large) }
                bar.scrollEdgeAppearance = bar.scrollEdgeAppearance.map { titled(appearance: $0, inline: inline, large: large) }
            }
        }
    }
}

/// Çubuk görünümünün başlık yazıları değiştirilmiş kopyası (zemin ve renk SwiftUI'nin verdiği gibi kalır).
private func titled(appearance: UINavigationBarAppearance, inline: UIFont, large: UIFont) -> UINavigationBarAppearance {
    let copy: UINavigationBarAppearance = appearance.copy()
    copy.titleTextAttributes = copy.titleTextAttributes.merging([.font: inline]) { (_, new) in new }
    copy.largeTitleTextAttributes = copy.largeTitleTextAttributes.merging([.font: large]) { (_, new) in new }
    return copy
}

/// Görünüm ağacındaki gezinme çubukları (açık sayfalar dahil).
private func navigationBars(view: UIView) -> [UINavigationBar] {
    if let bar = view as? UINavigationBar {
        return [bar]
    }
    return view.subviews.flatMap(navigationBars(view:))
}

/// Uygulamanın pencerelerinin vurgu rengi (UIKit denetimleri, menü biçimli seçiciler, paylaşım sayfası).
@MainActor
private func applyWindowTint(color: UIColor) {
    for scene in UIApplication.shared.connectedScenes {
        guard let windowScene = scene as? UIWindowScene else {
            continue
        }
        for window in windowScene.windows {
            window.tintColor = color
        }
    }
}

/// Giriş kapısı, yapay zekâ açıklaması ya da sekmeler. Kayıt sürerken oturum kapanırsa (`hostedSessionEnded`) sekmeler
/// kalır ("Bitir" kaybolmasın), kapı kayıt bitip toplantı saklanınca açılır. Hesabın verisi yüklenince (açılışta, ilk
/// girişte ya da hesap değişince) toplantılar, Sor geçmişi ve yarım kalan işlemeler okunur; hesap bekleyen kayıtların işlenmesini
/// tetikleyince (ağ geldi, hak durumu okundu, uygulama öne geldi) kuyruk çalışır. Başka bir hesapla giriş yapılınca
/// (iPhone kendini yeniden başlatamaz) eski hesabın yazan işleri bitince hesap yerinde değişir (bkz.
/// `switchAccountIfIdle`).
private struct PhoneAppRoot: View {
    let account: HostedAccount
    let sessions: PhoneSessionHost
    let router: PhoneRouter
    let calendar: PhoneCalendar
    let crashReports: CrashReportCenter
    @AppStorage(PhoneSettingsKey.theme) private var theme: String = AppTheme.system.rawValue
    @AppStorage(PhoneSettingsKey.keyboardWithoutAccount) private var choseKeyboardWithoutAccount: Bool = false

    var body: some View {
        let session: PhoneAccountSession = sessions.session
        Group {
            // The answer is per account: another account signing in sees the disclosure too (`HostedAIConsentCenter`).
            switch phoneAppGate(
                requiresSignIn: account.requiresSignIn, isRecording: session.recorder.phase != .idle,
                needsAIConsentPrompt: HostedAIConsentCenter.shared.needsPrompt
            ) {
            case .signIn:
                // The keyboard needs no account: "Use the keyboard without an account" opens its own home until sign-in.
                switch phoneSignedOutScreen(choseKeyboardWithoutAccount: choseKeyboardWithoutAccount, hasSession: account.hasSession) {
                case .signIn:
                    PhoneSignInGate(account: account, switchWaitsFor: session.openWriters, isLinkWaiting: router.isLinkWaitingForSignIn)
                case .keyboardHome:
                    PhoneKeyboardHome()
                }
            case .aiConsent:
                PhoneAIDisclosure(consent: HostedAIConsentCenter.shared)
            case .main:
                RootView(
                    store: session.store, recorder: session.recorder, ask: session.ask, router: router, player: session.player, calendar: calendar,
                    crashReports: crashReports, account: account
                )
                .environment(session.integrations)
                .environment(session.askDictation)
                .modifier(PhoneIntegrationTriggers(integrations: session.integrations, isLoaded: account.isAccountDataLoaded))
                // Kayıt sürerken oturum kapandıysa giriş kapısı kayıt bitince açılır; o zamana dek nedeni üstte görünür.
                .safeAreaInset(edge: .top, spacing: 0) {
                    if account.requiresSignIn {
                        NoticeText("Oturumun kapandı. Kaydı bitir; toplantı bu iPhone'da saklanır, sonra yeniden giriş yap.", severity: .attention)
                            .appFont(size: 13, weight: .regular)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.background)
                    }
                }
            }
        }
        // Koyu tema giriş kapısında ve yapay zekâ açıklamasında da koyu sistem denetimleriyle (renkler tüm uygulamada).
        .preferredColorScheme(resolvedAppTheme(stored: theme, defaultTheme: .system).colorScheme)
        // Hesap değişince görünümlerin durumu (açık sayfalar, seçimler, kaydırma) eski hesabınkiyle kalmasın.
        .id(sessions.generation)
        // Bağlantı toplantılar okunmadan (açılışta, girişten önce) geldiyse kimliği okununca cihazdakiyle eşleşir.
        .onChange(of: session.store.meetings.count + session.store.deletedMeetings.count, initial: true) { (_: Int, _: Int) in
            router.matchLinkedMeetings(meetingIDs: session.store.meetings.map(\.id) + session.store.deletedMeetings.map(\.id))
        }
        // Girişten sonra kapıdaki "bağlantı girişten sonra açılır" notu kalkar (bağlantının yeri yığında bekler).
        .onChange(of: account.requiresSignIn) { (_: Bool, requiresSignIn: Bool) in
            if !requiresSignIn {
                router.isLinkWaitingForSignIn = false
                // Signed in: the keyboard-only home is over (the keyboard settings stay, they do not belong to the account).
                choseKeyboardWithoutAccount = false
            }
        }
        // The keyboard learns at once whether an account is signed in (sign-in, sign-out, the first read at launch).
        .onChange(of: account.signedInUserIDCache) { (_: String?, _: String?) in
            PhoneKeyboardHost.shared.syncShared()
        }
        // The first read can end with no session (nothing else changes then): the keyboard still has to hear it.
        .onChange(of: account.hasSession) { (_: Bool?, _: Bool?) in
            PhoneKeyboardHost.shared.syncShared()
        }
        .task(id: account.dataState) {
            guard account.isAccountDataLoaded else {
                return
            }
            let store: PhoneStore = sessions.session.store
            let recorder: PhoneRecorder = sessions.session.recorder
            let ask: PhoneAsk = sessions.session.ask
            // Sistemin sürdürme görevi yüklü hesabın toplantılarını işler.
            ProcessingResumeScheduler.shared.recorder = recorder
            // Ad listeden önce okunur: notlardaki "Sen" ve görevler ilk çizimde doğru kişiye ayrılsın.
            store.loadIdentity()
            // Saklama süresi ve yarım kalan kayıtlar listeye bakar: okuma bitince sürer. Okuma sürerken hesap değiştiyse
            // (görev iptal edildi) eski hesabın listesiyle hiçbir şey yazılmaz.
            await store.reloadAndWait()
            guard !Task.isCancelled else {
                return
            }
            store.loadPeople()
            store.voices.load()
            store.loadFolders()
            // Bu iPhone'da silinen hesaptan kalan toplantılar varsa taşıma önerilir (bkz. `HostedDeletedMeetings`).
            HostedDeletedMeetings.shared.refresh()
            ask.loadRecipes()
            ask.loadHistory()
            store.applyRetention(now: Date())
            // Bağlantılar okunur; kapalıyken kaçan kendiliğinden gönderimler yapılır (Mac'teki açılış gibi).
            let integrations: PhoneIntegrations = sessions.session.integrations
            Task {
                await integrations.load()
                await integrations.processPendingAutoSends()
            }
            // Son silinenlerde süresi dolan toplantılar kalıcı silinir (okuma sürerken hesap değiştiyse silinmez).
            await store.reloadDeletedAndWait()
            guard !Task.isCancelled else {
                return
            }
            store.purgeExpiredDeleted(now: Date())
            #if DEBUG
            // `--paywall`: abonelik ekranı doğrudan açılır (App Store abonelik inceleme görseli).
            if CommandLine.arguments.contains("--paywall") {
                account.showPlans()
            }
            // `--teklif <an>`: kendiliğinden gelen teklifin kartı ya da belirli nedenle açılan abonelik ekranı (görsel kontrol).
            switch launchValue(arguments: CommandLine.arguments, flag: "--teklif") {
            case "not-hazir": account.showUpsellForDemo(moment: .trialNoteReady)
            case "deneme-bitiyor": account.showUpsellForDemo(moment: .trialEnding)
            case "geri-cagirma": account.showUpsellForDemo(moment: .winBack, trigger: .winBack)
            case "kayit-abone": account.showUpsellForDemo(moment: .subscriptionRequired, trigger: .meetingStart)
            case "pro-sinir": account.showUpsellForDemo(moment: .planChoice, trigger: .monthlyFull)
            case "ucretsiz": account.showUpsellForDemo(moment: .freePlanStarted)
            case "ucretsiz-notlar": account.showUpsellForDemo(moment: .freeNotesUsed)
            case "ucretsiz-uzun": account.showUpsellForDemo(moment: .freeMeetingTooLong)
            case "ucretsiz-sorular": account.showUpsellForDemo(moment: .freeAsksUsed)
            case "ucretsiz-esitleme": account.showUpsellForDemo(moment: .freeNeedsSync)
            default: break
            }
            // `--ask-gecmis`: geçmiş sayfası açık başlar (`launchOpensAskHistory`); saklanan sohbet yoksa örnekleriyle.
            if launchOpensAskHistory(arguments: CommandLine.arguments) {
                ask.showSampleHistory(now: Date())
            }
            // `--sohbet <kimlik>`: saklanan Sor sohbeti tam ekran açılır (ekran görüntüleri).
            if let conversationID = launchConversationID(arguments: CommandLine.arguments) {
                ask.open(conversationID: conversationID, context: .allMeetings)
                router.path = [.ask, .askConversation(.allMeetings)]
            }
            // `--sablon-galerisi [<kimlik>]`: Ayarlar'da şablon galerisi (ve o şablonun önizlemesi) açılır.
            let templateGalleryPath: [PhoneRoute] = launchTemplateGalleryPath(arguments: CommandLine.arguments)
            if !templateGalleryPath.isEmpty {
                router.path = templateGalleryPath
            }
            if CommandLine.arguments.contains("--ornek-takvim") {
                calendar.showSampleMeetings(now: Date())
            }
            applyKeyboardLaunchArguments()
            // `--klavye-sor-ornek`: the keyboard answers every question with a sample answer (no network); without it,
            // the keyboard asks for real again.
            PhoneKeyboardAskDebug.setSampleAnswers(on: CommandLine.arguments.contains("--klavye-sor-ornek"))
            if CommandLine.arguments.contains("--ornek-kayit") {
                recorder.showSampleRecording()
                // `--ornek-duraklat`: örnek kayıt duraklatılmış, bir cümlenin çevirisi alınamamış.
                if CommandLine.arguments.contains("--ornek-duraklat") {
                    recorder.showSamplePaused()
                }
                // `--ornek-sinir`: örnek kayıt çevrimdışı ve aylık sınırla kısaltılmış (kalan dakika şeridi).
                if CommandLine.arguments.contains("--ornek-sinir") {
                    recorder.showSampleLimits()
                }
                // `--ornek-cihazda`: the sample recording just started with the on-device live preview (no text yet).
                if CommandLine.arguments.contains("--ornek-cihazda") {
                    recorder.showSampleOnDevicePreview()
                }
                // `--ornek-mikrofon`: seçilen AirPods kayıtta çıkarıldı, kayıt iPhone mikrofonuyla sürüyor (bildirim).
                if CommandLine.arguments.contains("--ornek-mikrofon") {
                    recorder.showSampleInputLost()
                }
                // `--ornek-bitir`: örnek kayıt "Bitir"e basılmış gibi bitiriliyor (hazırlık katmanı, durmuş süre).
                if CommandLine.arguments.contains("--ornek-bitir") {
                    recorder.showSampleFinishing()
                }
                // `--ornek-gorusme`: bu iPhone'daki görüşme mikrofonu tutuyor (kayıt duraklatılmış, nedeni yazılı).
                if CommandLine.arguments.contains("--ornek-gorusme") {
                    recorder.showSampleCallHold()
                }
                return
            }
            // `--ornek-gorusme` örnek kayıt olmadan: kayıt görüşme yüzünden başlamadı (ana ekrandaki hata ve rehber düğmesi).
            if CommandLine.arguments.contains("--ornek-gorusme") {
                recorder.showSampleCallHold()
            }
            if let index = CommandLine.arguments.firstIndex(of: "--soru"), CommandLine.arguments.indices.contains(index + 1) {
                ask.ask(context: .allMeetings, question: CommandLine.arguments[index + 1], scope: .allMeetings, mentionIDs: [], recipeTitle: nil)
                router.path = [.ask, .askConversation(.allMeetings)]
            }
            #endif
            await recorder.resumeUnfinished()
            #if DEBUG
            // `--hesap-degistir` (tanıtım, Simülatör'de denetim): 3 sn sonra ikinci sahte hesapla giriş yapılmış gibi hesap
            // yerinde değişir; ikinci hesapta yeniden tetiklenmez.
            if isDemoMode, CommandLine.arguments.contains("--hesap-degistir"), AppPaths.activeAccountKey() == accountDataKey(userId: "tanitim") {
                do {
                    try await Task.sleep(for: .seconds(3))
                } catch {
                    return
                }
                account.beginAccountSwitchForDemo(userId: "tanitim-2")
            }
            #endif
        }
        .onChange(of: account.dataState, initial: true) { (_: HostedDataState, _: HostedDataState) in
            switchAccountIfIdle()
            recordHostedSyncedSettingChanges()
        }
        // Hesapla eşitlenen ayarlar (not dili, dil modu, görünüm, şablon…): her ayar değişiminde bu iPhone'da yapılan
        // değişikliğin anı kaydedilir; başka cihazdan gelen dil modu kaydedicinin bellekteki kopyasına da yansır.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { (_: Notification) in
            recordHostedSyncedSettingChanges()
            sessions.session.recorder.refreshStoredSettings()
        }
        .onChange(of: session.openWriters) { (_: [AccountDataWriter], _: [AccountDataWriter]) in
            switchAccountIfIdle()
        }
        // Mac ↔ iPhone eşitlemesi (isteğe bağlı; bkz. `HostedSyncCenter`). Hesap değişirken önce durur (`.syncing`).
        .modifier(PhoneSyncBindings(account: account, session: session))
        // Yapay zekâ asistanı erişimi (isteğe bağlı; bkz. `HostedAssistantCenter`).
        .modifier(PhoneAssistantBindings(account: account, session: session))
        .onChange(of: account.signedInUserIDCache, initial: true) { (_: String?, userID: String?) in
            // RevenueCat kimliği hesapla eşlenir: giriş, çıkış, hesap değişimi ve silme (satın alma bu hesaba yazılsın).
            #if DEBUG
            if isDemoMode {
                return
            }
            #endif
            AppStorePurchases.shared.syncIdentity(userID: userID)
        }
        .onChange(of: account.state) { (_: HostedAccountState, _: HostedAccountState) in
            // Çıkış yapılınca bildirimler kalkar, girişte giriş yapan hesabınkiler kurulur (bkz. `phoneEngagementDataState`).
            EngagementNotifier.shared.scheduleRefresh()
        }
        .onChange(of: account.queueTrigger) { (_: Int, _: Int) in
            guard account.isAccountDataLoaded else {
                return
            }
            let recorder: PhoneRecorder = sessions.session.recorder
            Task {
                await recorder.runQueue()
                // Geçici nedenle başarısız biten işlemeler de (ağ geldi, uygulama öne geldi) yeniden denenir.
                await recorder.retryFailedProcessing()
            }
        }
    }

    /// Başka bir hesapla giriş yapıldıysa ve eski hesabın verisine yazan iş yoksa hesabı yerinde değiştirir: eski hesabın
    /// çaları durur, hesap değişir, yeni hesabın toplantıları, kaydedicisi, Sor'u ve çaları kurulur, gezinme başa döner.
    /// Yazan iş varsa beklenir (kapı nedenini söyler); iş bitince yeniden denenir.
    private func switchAccountIfIdle() {
        guard case .switchPending = account.dataState else {
            return
        }
        guard case .ready(let writers) = accountSwitchReadiness(openWriters: sessions.session.openWriters) else {
            return
        }
        sessions.session.close()
        do {
            try account.completeAccountSwitch(writers: writers)
        } catch {
            phoneAppLogger.error("Hesap değişimi tamamlanamadı, hata: \(String(describing: error), privacy: .public)")
            return
        }
        guard account.isAccountDataLoaded else {
            // Yeni hesabın verisi hazırlanamadı: eski hesap yüklü kalır, neden kapıda görünür.
            return
        }
        sessions.replace(session: makePhoneAccountSession(calendar: calendar))
        router.reset()
        // Eski hesabın bildirimleri (bekleyen ve gösterilmiş) kalkar; yeni hesabınkiler toplantıları okununca kurulur.
        Task { await EngagementNotifier.shared.removeAll() }
    }
}

/// Bir hesabın bellekteki verisi ve ona yazan işler: toplantı arşivi, kaydedici (kayıt, işleme, bekleyen kayıtlar,
/// canlı etkinlik), Sor (geçmiş, tarifler) ve çalar. Hesap değişince bütünüyle bırakılır, yenisi kurulur.
@MainActor
struct PhoneAccountSession {
    let store: PhoneStore
    let recorder: PhoneRecorder
    let ask: PhoneAsk
    let player: MeetingAudioPlayer
    /// Not hedefleri ve görev araçları (Ayarlar › Bağlantılar, toplantıdaki gönderim).
    let integrations: PhoneIntegrations
    /// Sor alanına sesle soru: kayıt başlamadan önce bırakılır (ses oturumu kayıtla paylaşılır).
    let askDictation: AskDictation

    /// Hesabın verisine yazan açık işler (bkz. `phoneOpenWriters`).
    var openWriters: [AccountDataWriter] {
        phoneOpenWriters(store: store, recorder: recorder, ask: ask, integrations: integrations)
    }

    /// Hesap değişmeden önce eski hesabın açık dosyalarını bırakır: çalan toplantı durur.
    func close() {
        player.stop()
        askDictation.cancel()
        PhoneKeyboardHost.shared.endSession(reason: "hesap değişiyor")
    }
}

/// Bildirim planı için giriş yapan hesabın verisi: çıkış yapıldıysa `signedOut` (bildirimler kalkar); tanıtım modunda,
/// hesap verisi yüklenmeden ve toplantılar okunmadan `notReady`.
@MainActor
func phoneEngagementDataState(store: PhoneStore, account: HostedAccount) -> EngagementDataState {
    if phoneIsDemoLaunch() {
        return .notReady
    }
    if case .signedOut = account.state {
        return .signedOut
    }
    guard !account.requiresSignIn, store.isLoaded else {
        return .notReady
    }
    // Örnek toplantı (karşılamadaki deneme) bildirimlere girmez.
    return .ready(EngagementSnapshot(
        records: realMeetings(records: store.meetings), userName: store.userName, calendarEnabled: UserDefaults.standard.bool(forKey: PhoneSettingsKey.calendarEnabled)
    ))
}

/// Tanıtım modunda (`--tanitim`, yalnız Debug) mı açıldı.
func phoneIsDemoLaunch() -> Bool {
    #if DEBUG
    isDemoMode
    #else
    false
    #endif
}

/// Hesabın verisine yazan açık işler (bkz. `accountSwitchReadiness`): kayıt, işleme, bekleyen kayıtların kuyruğu, dosya
/// içe aktarma, not yazma, Sor cevabı, notların kendiliğinden gönderimi ve eşitleme. Hesap değişimi bunları bekler
/// (eşitleme hesap değişirken kendiliğinden durur); çıkış ve hesap silme eşitleme dışındakiler sürerken kapalıdır
/// (içe aktarılan ya da yazılan toplantı başka hesabın klasörüne ya da oturumuna, not başka hesabın hedeflerine gitmesin;
/// eşitleme çıkışta durur).
@MainActor
func phoneOpenWriters(store: PhoneStore, recorder: PhoneRecorder, ask: PhoneAsk, integrations: PhoneIntegrations) -> [AccountDataWriter] {
    let open: [(AccountDataWriter, Bool)] = [
        (.recording, recorder.phase != .idle),
        (.processing, !recorder.processingSteps.isEmpty),
        (.offlineQueue, recorder.isRunningQueue),
        (.importing, recorder.importingCount > 0),
        (.noteEditing, !store.regeneratingIDs.isEmpty),
        (.askAnswering, ask.isAnsweringAny),
        (.noteSending, integrations.isAutoSending),
        (.syncing, HostedSyncCenter.shared.isEngineRunning),
    ]
    return open.filter { $0.1 }.map { $0.0 }
}

/// Giriş yapan hesabın veri anahtarı (oturumdaki kullanıcıdan); oturum yoksa nil. Tanıtım modunda (yalnız Debug) oturum
/// yoktur: yüklü sahte hesap giriş yapmış sayılır.
@MainActor
func phoneSignedInAccountKey() -> String? {
    #if DEBUG
    if isDemoMode {
        return AppPaths.activeAccountKey()
    }
    #endif
    return HostedAccount.shared.signedInUserIDCache.map { (userID: String) -> String in accountDataKey(userId: userID) }
}

#if DEBUG
/// `--klavye-kurulum <adim>`: the guided keyboard setup opens on that page (tanitim, ac, tam-erisim, degistir, dene,
/// hazir); `--klavye-durum <durum>`: Settings › Keyboard shows that state (kurulmadi, denenmedi, hazir). Visual
/// checks; the real flow reads its facts.
@MainActor
private func applyKeyboardLaunchArguments() {
    if let value = launchValue(arguments: CommandLine.arguments, flag: "--klavye-kurulum"), let step = keyboardSetupStep(launchValue: value) {
        PhoneKeyboardSetupDebug.forcedStep = step
        PhoneKeyboardHost.shared.isShowingSetup = true
    }
    if let value = launchValue(arguments: CommandLine.arguments, flag: "--klavye-durum") {
        PhoneKeyboardHubDebug.forcedReadiness = keyboardReadiness(launchValue: value)
    }
}
#endif

/// Oturumun olmadığı kesin mi (okunmamışken değil): Sor gibi hesap isteyen işler bu durumda sunucuya gitmez.
@MainActor
func phoneAccountIsSignedOut() -> Bool {
    #if DEBUG
    if isDemoMode {
        return false
    }
    #endif
    return HostedAccount.shared.hasSession == false
}

/// Hesap okundu mu (açılış oturumu bilinmeden başlar). Tanıtım modunda (yalnız Debug) hep bilinir.
@MainActor
func phoneAccountStatusIsKnown() -> Bool {
    #if DEBUG
    if isDemoMode {
        return true
    }
    #endif
    return HostedAccount.shared.hasSession != nil
}

/// Klavyenin sesle yazmasını ve paylaşılan verisini yüklü hesaba bağlar: ipuçları, sözlük, toplantı listesi ve kayıt
/// durumu bu hesabın deposundan okunur. Hesap değişince yenisiyle yeniden bağlanır.
@MainActor
private func attachKeyboardHost(store: PhoneStore, recorder: PhoneRecorder, askDictation: AskDictation) {
    let host: PhoneKeyboardHost = .shared
    host.recognitionTerms = { [weak store] () -> [String] in
        guard let store else {
            return []
        }
        return recognitionKeyterms(
            userName: store.userName, vocabulary: store.vocabulary, savedPeople: store.peopleBook.saved.map(\.name),
            records: Array(store.meetings.prefix(20)), limit: dictationContextualStringLimit
        )
    }
    host.vocabularySources = { [weak store] () -> (own: [String], meetingDerived: [String]) in
        guard let store else {
            return ([], [])
        }
        let own: [String] = [store.userName] + customVocabulary(text: store.vocabulary)
        let derived: [String] = recognitionKeyterms(
            userName: store.userName, vocabulary: "", savedPeople: store.peopleBook.saved.map(\.name), records: Array(store.meetings.prefix(20)),
            limit: 300
        )
        return (own, derived)
    }
    host.replacementsSource = { [weak store] () -> [KeyboardWordReplacement] in
        store.map { keyboardVocabularyParts(text: $0.vocabulary).replacements } ?? []
    }
    host.meetingSnapshot = { [weak store] () -> KeyboardMeetingSnapshot in
        guard let store else {
            return KeyboardMeetingSnapshot(meetings: [])
        }
        return phoneKeyboardMeetingSnapshot(records: store.meetings, userName: store.userName)
    }
    host.isAccountSignedIn = { () -> Bool in phoneSignedInAccountKey() != nil }
    host.isAccountStatusKnown = { () -> Bool in phoneAccountStatusIsKnown() }
    // Only while the meeting holds the microphone: a meeting that is finishing (the microphone already closed) does
    // not keep the keyboard from warming it.
    host.isRecordingMeeting = { [weak recorder] () -> Bool in
        recorder.map { $0.phase == .starting || $0.phase == .recording } ?? false
    }
    host.onWillUseMicrophone = { [weak askDictation] () -> Void in
        askDictation?.cancel()
    }
    host.syncShared()
}

/// Yüklü hesabın bellekteki verisini kurar (boş; toplantılar hesap yüklenince okunur). Kayıt başlarken takvimde süren
/// toplantıya bağlanır (takvim açıksa).
@MainActor
func makePhoneAccountSession(calendar: PhoneCalendar) -> PhoneAccountSession {
    let store: PhoneStore = PhoneStore()
    let recorder: PhoneRecorder = PhoneRecorder(store: store)
    recorder.currentCalendarMeeting = { () -> CalendarMeeting? in calendar.meetingForRecording(now: Date()) }
    let integrations: PhoneIntegrations = PhoneIntegrations(store: store)
    // Toplantılar ya da görev işaretleri değişince görev ve özet bildirimleri yeniden kurulur.
    store.onNotificationInputsChanged = { () -> Void in
        EngagementNotifier.shared.scheduleRefresh()
    }
    // Not hazır olunca bağlı hedeflere kendiliğinden gönderilir (Mac'teki işleme sonu gibi); uygulama arkadaysa "Not
    // hazır" bildirimi gösterilir, öndeyse ilk toplantıdan sonra bildirim izni sorulur.
    recorder.onMeetingProcessed = { (record: MeetingRecord) -> Void in
        Task { await integrations.processPendingAutoSends() }
        let userName: String = store.userName
        let isActive: Bool = UIApplication.shared.applicationState == .active
        Task { await EngagementNotifier.shared.meetingProcessed(record: record, userName: userName, isAppActive: isActive) }
        // Denemedeki hesapta not hazır ya da deneme bitmek üzere: ana ekranda kart (Mac'teki şeritle aynı kural; günde en
        // çok bir kendiliğinden teklif, kayıt sürerken asla). Örnek toplantı sayılmaz.
        if !record.isSampleMeeting {
            Task { await HostedAccount.shared.meetingNoteReady() }
        }
    }
    // Not hazır olunca ve değişince Markdown klasöründeki kopya yenilenir (Mac'teki gibi; kendiliğinden yazma açıksa).
    // Bağlantılar arşive bağlı: zayıf başvuru döngü kurmaz.
    // Klavyedeki toplantı listesi ve sözlük de yenilenir (bkz. `PhoneKeyboardHost.syncShared`).
    store.onMeetingsChanged = { [weak integrations] (previous: [MeetingRecord], current: [MeetingRecord]) -> Void in
        integrations?.refreshMarkdownFolderCopies(previous: previous, current: current)
        PhoneKeyboardHost.shared.syncShared()
    }
    // Sesle soru cihaz içi Apple diktesiyle (iOS 26+), ana toplantı dilinde; kayıt başlamadan önce bırakılır: dikte
    // mikrofonu kayıt ses oturumunu açtıktan sonra kapansaydı oturumu kapatıp kaydı keserdi.
    let dictationEngine: AppleDictationEngine = AppleDictationEngine()
    let askDictation: AskDictation = AskDictation(
        prepareEngine: { (language: MeetingLanguage, onProgress: @escaping @Sendable (Double) -> Void) async throws -> any LiveDictationEngine in
            // Düğme iOS 26'dan eskide görünmez (`AskComposer`); yine çağrılırsa neden açıkça söylenir.
            guard #available(iOS 26, *) else {
                throw AppleSpeechError.requiresNewerSystem
            }
            try await dictationEngine.prepare(language: language, onProgress: onProgress)
            return dictationEngine
        },
        language: { phonePrimaryMeetingLanguage() },
        // Sesle soru mikrofonu açınca klavyenin mikrofon oturumu kapanır (ses oturumu tek).
        onMicrophoneChange: { (isOn: Bool) -> Void in
            if isOn {
                PhoneKeyboardHost.shared.endSession(reason: "Sor'da sesle soru")
            }
        }
    )
    recorder.onRecordingWillStart = {
        askDictation.cancel()
        PhoneKeyboardHost.shared.recordingWillStart()
    }
    let ask: PhoneAsk = PhoneAsk(store: store)
    attachKeyboardHost(store: store, recorder: recorder, askDictation: askDictation)
    // Klavyeden gelen soru bu hesabın Sor'una sorulur (Siri ile aynı yol; hesabın jetonu klavyeye gitmez).
    PhoneKeyboardAskHost.shared.askQuestion = { [weak ask] (question: String) async throws -> String in
        guard let ask else {
            throw MeetingIntentError.notReady
        }
        return try await ask.askForIntent(question: question)
    }
    PhoneKeyboardAskHost.shared.stopQuestion = { [weak ask] () -> Void in
        ask?.chats.stop(context: .allMeetings)
    }
    return PhoneAccountSession(
        store: store, recorder: recorder, ask: ask, player: MeetingAudioPlayer(), integrations: integrations, askDictation: askDictation
    )
}

/// Yüklü hesabın bellekteki verisinin sahibi: görünümler ve niyetler (Kısayollar, canlı etkinlik) onu buradan okur.
/// Hesap değişince yenisiyle değiştirilir; `generation` görünümlerin kimliğidir.
@MainActor
@Observable
final class PhoneSessionHost {
    private(set) var session: PhoneAccountSession
    /// Her hesap değişiminde artar: görünümlerin durumu sıfırlanır.
    private(set) var generation: Int = 0

    init(session: PhoneAccountSession) {
        self.session = session
    }

    /// Eski hesabın verisini yenisiyle değiştirir (eskisi bırakılır).
    func replace(session: PhoneAccountSession) {
        self.session = session
        generation += 1
    }
}

/// Ana ekrandan açılan sayfalar (tek gezinme yığını; sıra yığındaki sıradır).
enum PhoneRoute: Hashable {
    /// Toplantı sayfası (kimliği).
    case meeting(String)
    /// Görevlerim.
    case tasks
    /// Arama: toplantılarda başlık, not, görev ve kişi adıyla.
    case search
    /// Toplantı kitaplığı: süzgeçler, klasörler, seçme, toplu taşıma ve silme (açılan kapsamla).
    case library(MeetingListScope)
    /// Kişiler.
    case people
    /// İstatistikler: toplantılardan cihazda hesaplanan sayılar ve grafikler.
    case insights
    /// Son silinenler.
    case recentlyDeleted
    /// Sor: örnek sorular, son sohbetler ve soru alanı.
    case ask
    /// Açık Sor sohbeti: Sor alanının bağlamı (Sor sayfası tüm toplantılar; klasörden ve kişiden açılan Sor o kapsam).
    case askConversation(AskScope)
    /// Ayarlar.
    case settings
    /// Ayarlar › Özellikler'den açılan sayfa (kayıt ve diller, notlar, canlı çeviri, takvim, bildirimler, beceriler).
    case settingsPage(PhoneSettingsPage)
    /// Ayarlar › Hesap (kullanım, plan, aboneliği yönet).
    case account
    /// Profil: ad, unvan, şirket ve şirket açıklaması.
    case profile
    /// Ayarlar › Notlar ve şablonlar › Şablon galerisi.
    case templateGallery
    /// Galerideki bir şablonun önizlemesi (`GalleryTemplate.id`).
    case templatePreview(String)
    /// Ayarlar › Kendi şablonun (adı ve yönergesi).
    case customTemplate
    /// Ayarlar › Yapay zekâ asistanı erişimi.
    case assistantAccess
    /// Ayarlar › Bağlantılar (kanallar ve görev araçları).
    case connections
    /// Ayarlar › Gistsmith'i paylaş: QR kodu ve paylaşım sayfası.
    case shareApp
    /// Geri bildirim formu (ana ekranın altındaki bağlantı; Ayarlar'daki satır aynı formu açar).
    case feedback
}

/// Gezinme durumu: ana ekranın üstündeki sayfa yığını ve kitaplık sayfası. Uygulama içindeki bağlantılar yığına ekler
/// (geri, gelinen sayfaya döner); bildirim, kısayol ve canlı etkinlik gibi dışarıdan gelen açılışlar yığını baştan kurar.
@MainActor
@Observable
final class PhoneRouter {
    var path: [PhoneRoute] {
        didSet {
            // Bekleyen kaynak yalnız üstteki toplantı sayfasınındır: sayfa açılmadan başka yere gidildiyse düşer (sonra
            // açılan toplantı sayfası beklenmedik bir anı göstermesin).
            if let source = openingSource, path.last != .meeting(source.meetingID) {
                openingSource = nil
            }
        }
    }
    /// Ana ekranın sol üstündeki kitaplık sayfası (tüm toplantılar, görevler, kişiler, klasörler, içe aktarma) açık.
    var isLibraryOpen: Bool = false
    /// Oturum yokken bir bağlantı (`gistsmith://…`) geldi: giriş kapısı bağlantının girişten sonra açılacağını söyler.
    var isLinkWaitingForSignIn: Bool = false
    /// Ayarlar'ın üstünde Mac uygulamasının tanıtım sayfası açık (Ayarlar'daki satır ya da "Sonra hatırlat" bildirimi).
    var isMacAppIntroOpen: Bool = false
    /// Sor'un sohbet geçmişi alttan açılan sayfada açık (Sor'daki saat düğmesi ve "Tümünü gör"; bkz. `AskHistorySheetHost`).
    var isAskHistoryOpen: Bool = false

    init(path: [PhoneRoute]) {
        self.path = path
    }

    /// Ana ekran görünüyor (üstünde açık sayfa yok).
    var isOnHome: Bool {
        path.isEmpty
    }

    /// Sayfayı yığının üstüne açar (uygulama içi bağlantı).
    func push(route: PhoneRoute) {
        path.append(route)
    }

    /// Geniş ekranda yandaki sütundan açılan sayfa: içerik sütunundaki yığının yerini alır (yan sütundaki her seçim yeni
    /// bir başlangıçtır; geri, ana ekrana değil önceki seçime dönmesin).
    func replace(route: PhoneRoute) {
        path = [route]
    }

    /// Ana ekran yan sütunda, yığın sağdaki içerik sütununda (açılmış iPhone Duo; `RootView` düzen değişince yazar).
    var showsColumns: Bool = false

    /// Ana ekrandan (ya da her sayfadaki mini çalardan) bir sayfa seçildi: iki sütunda içerik sütununun yerini alır (yan
    /// sütundaki vurgu da ona geçer), tek sütunda yığının üstüne açılır (zaten üstteyse yeniden açılmaz).
    func select(route: PhoneRoute) {
        if showsColumns {
            replace(route: route)
        } else if path.last != route {
            path.append(route)
        }
    }

    /// Sor'da basılan kaynak: toplantı sayfası açılınca o anı gösterir ve sıfırlar (`MeetingReadView.openingSource`);
    /// yığın başka yere giderse düşer (bkz. `path`).
    var openingSource: ArchivePassage?

    /// Sor'daki kaynağın toplantısını yığının üstünde açar; sayfa kaynağın anını gösterir (transkript çekmecesi o
    /// paragrafta, not kaynağında özet).
    func open(source: ArchivePassage) {
        openingSource = source
        open(meetingID: source.meetingID)
    }

    /// Toplantıyı yığının üstünde açar (Sor'daki kaynak, görev, kişi); zaten üstteyse yeniden açılmaz.
    func open(meetingID: String) {
        guard path.last != .meeting(meetingID) else {
            return
        }
        path.append(.meeting(meetingID))
    }

    /// Toplantıyı ana ekranın üstünde tek sayfa olarak açar (bildirim, mini çalar, işleme bitişi, karşılama).
    func show(meetingID: String) {
        isLibraryOpen = false
        path = [.meeting(meetingID)]
    }

    /// Sayfayı ana ekranın üstünde tek sayfa olarak açar (dışarıdan gelen bağlantı: Sor, İstatistikler).
    func showAlone(route: PhoneRoute) {
        isLibraryOpen = false
        path = [route]
    }

    /// Yığındaki toplantı sayfalarının kimliğini cihazdaki toplantınınkiyle değiştirir (bağlantıdaki UUID'nin harf
    /// büyüklüğü farklı olabilir; bkz. `linkedMeetingID`): silme sayfayı kapatsın, karşılaştırmalar tutsun. Bağlantı
    /// açılınca ve toplantılar okunup değişince çağrılır; eşleşmeyen kimlik kalır ("Toplantı bulunamadı").
    func matchLinkedMeetings(meetingIDs: [String]) {
        let matched: [PhoneRoute] = path.map { (route: PhoneRoute) -> PhoneRoute in
            guard case .meeting(let id) = route, let found = linkedMeetingID(linkID: id, meetingIDs: meetingIDs) else {
                return route
            }
            return .meeting(found)
        }
        if matched != path {
            path = matched
        }
    }

    /// Görevlerim'i ana ekranın üstünde açar (görev bildirimi).
    func showTasks() {
        isLibraryOpen = false
        path = [.tasks]
    }

    /// Ayarlar › Hesap'ı açar (kullanım, plan, aboneliği yönet; Mac'teki `openAccountSettings`).
    func openAccount() {
        isLibraryOpen = false
        path = [.settings, .account]
    }

    /// Ayarlar'ı açıp Mac uygulamasının tanıtım sayfasını üstünde açar ("Sonra hatırlat" bildirimi).
    func showMacAppIntro() {
        isLibraryOpen = false
        path = [.settings]
        isMacAppIntroOpen = true
    }

    /// Ayarlar › Takvim'i açar (satın almadan sonraki "Takvimini bağla").
    func openCalendarSettings() {
        isLibraryOpen = false
        path = [.settings, .settingsPage(.calendar)]
    }

    /// Ana ekrana döner: açık sayfalar, kitaplık ve Sor geçmişi kapanır (kayıt başlarken, "Kaydı başlat" bağlantıları,
    /// hesap değişince).
    func showHome() {
        isLibraryOpen = false
        isAskHistoryOpen = false
        path = []
    }

    /// Hesap değişince gezinme başa döner: açık toplantı ve sohbet eski hesabındır.
    func reset() {
        showHome()
    }

    /// Sor sayfasının sohbetini açar: yığında Sor varsa onun üstünde, yoksa açık sayfanın üstünde Sor ile birlikte (geri
    /// önce Sor'a, sonra gelinen sayfaya döner); açık geçmiş sayfası kapanır.
    func openAskConversation() {
        isAskHistoryOpen = false
        path = askBase(path: path) + [.askConversation(.allMeetings)]
    }

    /// Bulunulan yerin (klasör, kişi) Sor'unu açık sayfanın üstünde açar; geri o sayfaya döner. Zaten üstteyse yeniden
    /// açılmaz.
    func openAsk(context: AskScope) {
        guard path.last != .askConversation(context) else {
            return
        }
        path.append(.askConversation(context))
    }

    /// Sor'u kapatır (sol üstteki ✕): yığının Sor'la başlayan kısmı (Sor, sohbet) kalkar; gelinen sayfa kalır.
    func closeAsk() {
        guard let index = path.firstIndex(where: isAskRoute(route:)) else {
            return
        }
        path = Array(path[..<index])
    }

    /// Sor'un ilk sayfasına döner ("Yeni sohbet").
    func returnToAsk() {
        path = askBase(path: path)
    }

    /// Silinen toplantıların açık sayfaları kapanır.
    func closeMeetings(ids: Set<String>) {
        path.removeAll { (route: PhoneRoute) -> Bool in
            if case .meeting(let id) = route {
                return ids.contains(id)
            }
            return false
        }
    }
}

/// Sor'a ait sayfa mı (Sor, sohbet). Saf fonksiyondur.
func isAskRoute(route: PhoneRoute) -> Bool {
    switch route {
    case .ask, .askConversation:
        return true
    default:
        return false
    }
}

/// Geniş ekranda içerik sütununun en altındaki toplantı (yan sütunda vurgulanan satır); sütun başka bir sayfayla
/// başladıysa nil. Saf fonksiyondur.
func phoneSelectedMeetingID(path: [PhoneRoute]) -> String? {
    guard case .meeting(let id) = path.first else {
        return nil
    }
    return id
}

/// Yığının Sor'a kadar olan kısmı (Sor dahil); Sor yoksa yığın ve sonunda Sor. Saf fonksiyondur.
func askBase(path: [PhoneRoute]) -> [PhoneRoute] {
    guard let index = path.lastIndex(of: .ask) else {
        return path + [.ask]
    }
    return Array(path[...index])
}

/// Başlatma argümanlarından ilk sayfa yığını (görsel kontrol ve App Store görselleri için; yoksa ana ekran). Saf
/// fonksiyondur.
/// - `--sekme kayit|toplantilar|sor|gorevler|ayarlar`: eski sekmeler; kayıt ve toplantılar ana ekrandır.
/// - `--ekran kitaplik|arama|kisiler|istatistikler|profil|hesap|asistan|paylas`: kitaplık, arama, kişiler, istatistikler,
///   profil, hesap, yapay zekâ asistanı erişimi ya da Gistsmith'i paylaş.
/// - `--ayar <bölüm>` (Ayarlar açıkken): bölümün sayfası Ayarlar'ın üstünde açılır (bkz. `launchSettingsPage`).
/// - `--toplanti <kimlik>`: toplantı bunların üstünde açılır.
func launchPath(arguments: [String]) -> [PhoneRoute] {
    let base: [PhoneRoute] = launchValue(arguments: arguments, flag: "--sekme").map(launchTabRoutes(tab:))
        ?? launchValue(arguments: arguments, flag: "--ekran").map(launchScreenRoutes(screen:))
        ?? []
    let settingsPage: [PhoneRoute] = base == [.settings]
        ? launchValue(arguments: arguments, flag: "--ayar").flatMap(launchSettingsPage(section:)).map { [PhoneRoute.settingsPage($0)] } ?? []
        : []
    let meeting: [PhoneRoute] = launchValue(arguments: arguments, flag: "--toplanti").map { [PhoneRoute.meeting($0)] } ?? []
    return base + settingsPage + meeting
}

/// `--ayar` değerinin Ayarlar sayfası: `konusmacilar` (Kayıt ve diller, tanıma ve konuşmacılar bölümüne kaydırılır),
/// `kayit`, `notlar`, `ceviri`, `takvim`, `bildirimler`, `beceriler`, `klavye`, `saat` (Apple Watch); bilinmeyen değer nil
/// (Ayarlar'ın kendisi). Saf fonksiyondur.
func launchSettingsPage(section: String) -> PhoneSettingsPage? {
    switch section {
    case "konusmacilar", "kayit": .recording
    case "notlar": .notes
    case "ceviri": .translation
    case "takvim": .calendar
    case "bildirimler": .notifications
    case "beceriler": .skills
    case "klavye": .keyboard
    case "saat": .watch
    default: nil
    }
}

/// Bayraktan sonraki değer; bayrak ya da değer yoksa nil. Saf fonksiyondur.
private func launchValue(arguments: [String], flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
        return nil
    }
    return arguments[index + 1]
}

/// Eski `--sekme` değerinin yığını (bilinmeyen değer ana ekran). Saf fonksiyondur.
private func launchTabRoutes(tab: String) -> [PhoneRoute] {
    switch tab {
    case "sor": [.ask]
    case "gorevler": [.tasks]
    case "ayarlar": [.settings]
    default: []
    }
}

/// `--ekran` değerinin yığını (bilinmeyen değer ana ekran). Saf fonksiyondur.
private func launchScreenRoutes(screen: String) -> [PhoneRoute] {
    switch screen {
    case "kitaplik": [.library(.filter(.all))]
    case "arama": [.search]
    case "kisiler": [.people]
    case "istatistikler": [.insights]
    case "profil": [.settings, .profile]
    case "hesap": [.settings, .account]
    case "asistan": [.settings, .assistantAccess]
    case "baglantilar": [.settings, .connections]
    case "paylas": [.settings, .shareApp]
    case "mac": [.settings]
    default: []
    }
}

#if DEBUG
/// `--hizli-eylem kayit|destek|depolama`: the Home Screen quick action to handle at launch (visual check); nil without the
/// flag or with an unknown value. Pure function.
func launchQuickAction(arguments: [String]) -> PhoneQuickAction? {
    switch launchValue(arguments: arguments, flag: "--hizli-eylem") {
    case "kayit": .record
    case "destek": .contactSupport
    case "depolama": .clearStorage
    default: nil
    }
}
#endif

/// `--sohbet <kimlik>` başlatma argümanı: saklanan Sor sohbetinin kimliği (görsel kontrol için); yoksa ya da UUID değilse
/// nil. Saf fonksiyondur.
func launchConversationID(arguments: [String]) -> UUID? {
    launchValue(arguments: arguments, flag: "--sohbet").flatMap { UUID(uuidString: $0) }
}

/// `--ayar <bölüm>` başlatma argümanı: bölümün sayfası açılınca o bölüme kaydırılır (görsel kontrol için; ör.
/// `konusmacilar`; sayfayı `launchPath` açar); yoksa nil. Saf fonksiyondur.
func launchSettingsSection(arguments: [String]) -> String? {
    launchValue(arguments: arguments, flag: "--ayar")
}

/// `--ekran klasorler`: kitaplık sayfası açık başlar (görsel kontrol için). Saf fonksiyondur.
func launchOpensLibrary(arguments: [String]) -> Bool {
    launchValue(arguments: arguments, flag: "--ekran") == "klasorler"
}

/// `--ask-gecmis`: Sor'un sohbet geçmişi sayfası açık başlar (görsel kontrol için; `--sekme sor` ya da `--sohbet <kimlik>`
/// ile Sor'un üstünde). Saf fonksiyondur.
func launchOpensAskHistory(arguments: [String]) -> Bool {
    arguments.contains("--ask-gecmis")
}

/// `--ekran mac`: Ayarlar ve üstünde Mac uygulamasının tanıtım sayfası açık başlar (görsel kontrol için). Saf fonksiyondur.
func launchOpensMacAppIntro(arguments: [String]) -> Bool {
    launchValue(arguments: arguments, flag: "--ekran") == "mac"
}

/// `--ekran telefon` ya da `--arama <adım>`: telefon görüşmesi rehberi açık başlar (görsel kontrol için); yoksa nil. Saf
/// fonksiyondur.
func launchImportRequest(arguments: [String]) -> PhoneImportSource? {
    launchValue(arguments: arguments, flag: "--ekran") == "telefon" || arguments.contains("--arama") ? .phoneCall : nil
}

/// Ana ekran ve üstündeki sayfalar; tam ekran karşılama ve abonelik ekranı, kayıt ve uygulama yaşam döngüsü.
struct RootView: View {
    let store: PhoneStore
    let recorder: PhoneRecorder
    let ask: PhoneAsk
    @Environment(PhoneIntegrations.self) private var integrations: PhoneIntegrations
    @Bindable var router: PhoneRouter
    let player: MeetingAudioPlayer
    let calendar: PhoneCalendar
    let crashReports: CrashReportCenter
    let account: HostedAccount
    /// İlk açılış karşılaması bitti (`--karsilama` ile Debug'da yeniden gösterilir).
    @AppStorage(PhoneSettingsKey.onboardingCompleted) private var onboardingCompleted: Bool = false
    @AppStorage(PhoneSettingsKey.theme) private var theme: String = AppTheme.system.rawValue
    @AppStorage(PhoneSettingsKey.themeFamily) private var themeFamily: String?
    @Environment(\.panelAppearance) private var appearance: PanelAppearance
    @Environment(\.scenePhase) private var scenePhase: ScenePhase
    /// Açılmış iPhone Duo'nun iç ekranında "regular": genişlikle birlikte yan yana düzeni seçer (`usesWideLayout`).
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass: UserInterfaceSizeClass?
    /// Uygulama arka plana geçti: öne dönünce yarım kalan işleme sürdürülür.
    @State private var wasInBackground: Bool = false
    /// İçe aktarma isteği, seçici hatası ve Fotoğraflar kopyası (ana ekran ve kitaplık gösterir).
    /// `--ekran telefon` ile telefon görüşmesi rehberi açık başlar (görsel kontrol).
    @State private var imports: PhoneImportState = PhoneImportState(request: launchImportRequest(arguments: CommandLine.arguments))
    #if PHONE_DIALER
    /// Uygulamadan arama (pilot; hesap başına: hesap değişince kök görünüm yeniden kurulur). `--arama <adım>` örnek veriyle.
    @State private var dialer: PhoneDialer = makePhoneDialer(arguments: CommandLine.arguments)
    #endif

    /// Toplantı öncesi brifing (Mac'teki "Brifing"): yeni bir Sor sohbeti açar; arşive aynı kişilerle ya da konuda önceki
    /// görüşmeler, kararlar ve açık görevler sorulur.
    private func startBriefing(meeting: CalendarMeeting) {
        // Hakkı yoksa Sor'a geçilmez (boş sohbet açılırdı); abonelik ekranı açılır.
        guard !account.requiresSubscription else {
            account.requestSubscription()
            return
        }
        // Brifing yeni bir konu: önceki sohbet bağlam olmasın (önceki sohbet geçmişte kalır).
        ask.startConversation(question: briefingQuestion(meeting: meeting), scope: .allMeetings, mentionIDs: [], recipeTitle: nil)
        router.openAskConversation()
    }

    /// Toplantıya tarif uygular (Mac'teki "Tarif"): yeni bir Sor sohbetinde yalnız o toplantıya sorulur.
    private func runRecipe(recipe: Recipe, meetingID: String) {
        guard !account.requiresSubscription else {
            account.requestSubscription()
            return
        }
        ask.startConversation(question: recipe.prompt, scope: .meeting(id: meetingID), mentionIDs: [], recipeTitle: recipe.title)
        router.openAskConversation()
    }

    /// Deneme bitince (ya da abonelik sona erince) abonelik ekranı bir kez kendiliğinden açılır (bkz.
    /// `phoneAutoPaywallKey`); gösterildiği, ekran görününce işaretlenir. Çağıran kayıt ve karşılama durumunu denetler.
    private func showAutoPaywallIfDue() {
        guard let key = phoneAutoPaywallKey(state: account.state), !UserDefaults.standard.bool(forKey: key) else {
            return
        }
        #if DEBUG
        if isDemoMode {
            return
        }
        #endif
        account.showPlans()
    }

    /// Ana ekran: açtığı sayfaları `navigate` ile açar (tek sütunda yığının üstüne, geniş ekranda içerik sütununa).
    private func home(navigate: @escaping @MainActor (PhoneRoute) -> Void, selectedMeetingID: String?) -> some View {
        PhoneHome(
            recorder: recorder, store: store, router: router, calendar: calendar, player: player, account: account,
            onBriefing: startBriefing(meeting:), navigate: navigate, selectedMeetingID: selectedMeetingID
        )
    }

    var body: some View {
        // Tek gezinme yığını: kökte ana ekran (kayıtta canlı kayıt), üstünde toplantı, görevler, arama, kitaplık, Sor ve
        // ayarlar sayfaları. Geniş ekranda (açılmış iPhone Duo'nun iç ekranı) ana ekran solda kendi sütununda durur, yığın
        // sağda içerik sütunudur; kayıt sürerken kayıt ekranı tek başına tüm genişliği alır. Yığın iki düzende de aynı
        // görünümdür: telefon açılıp kapanınca açık sayfalar, taslaklar ve kayıt ekranı yerinde kalır.
        GeometryReader { (proxy: GeometryProxy) in
            let isWide: Bool = usesWideLayout(isRegularWidth: horizontalSizeClass == .regular, width: proxy.size.width)
            // Kayıt başlarken (`.starting`, yan sütun henüz duruyor) yığın boşaltılır (aşağıdaki `onChange(of:
            // recorder.phase)` → `router.showHome()`): kayıt ekranı sağdaki bir sayfanın altında kalmaz.
            let showsSidebar: Bool = isWide && (recorder.phase == .idle || recorder.phase == .starting)
            HStack(spacing: 0) {
                if showsSidebar {
                    NavigationStack {
                        home(navigate: router.replace(route:), selectedMeetingID: phoneSelectedMeetingID(path: router.path))
                    }
                    .frame(width: wideSidebarWidth(containerWidth: proxy.size.width))
                    Rectangle()
                        .fill(Theme.line)
                        .frame(width: 1)
                        .ignoresSafeArea()
                }
                NavigationStack(path: $router.path) {
                    PhoneHomeRoot(recorder: recorder, store: store, router: router, onBriefing: startBriefing(meeting:)) {
                        if showsSidebar {
                            PhoneWideDetailPlaceholder()
                        } else {
                            home(navigate: router.push(route:), selectedMeetingID: nil)
                        }
                    }
                    .navigationDestination(for: PhoneRoute.self) { (route: PhoneRoute) in
                        PhoneDestination(
                            route: route, store: store, recorder: recorder, ask: ask, router: router, player: player, calendar: calendar,
                            account: account, crashReports: crashReports,
                            isMeetingInFlight: !phoneOpenWriters(store: store, recorder: recorder, ask: ask, integrations: integrations).filter { $0 != .syncing }.isEmpty,
                            onRunRecipe: runRecipe(recipe:meetingID:)
                        )
                        // İçerik sütununun ilk sayfasında geri yok: geri yalnız boş "Toplantı seç"e dönerdi (seçim yan
                        // sütundan yapılır). Tam ekran Sor'un kendi "Kapat"ı var: geri orada da yok (bu değiştirici
                        // sayfanın kendi `navigationBarBackButtonHidden`'ını ezer).
                        .navigationBarBackButtonHidden(isFullScreenAsk(route: route) || (showsSidebar && router.path.first == route))
                        // Çubuğun görünümü sayfanın kendisine de yazılır: yalnız `preferredColorScheme` ile yığında altta
                        // kalan sayfanın çubuğu (ör. Görünüm'den dönülen Ayarlar) eski temada kalıyordu: koyudan açığa
                        // geçince krem zeminde beyaz başlık ve koyu cam geri düğmesi, sayfadan çıkıp girene dek.
                        .toolbarColorScheme(
                            resolvedAppTheme(stored: theme, defaultTheme: .system).colorScheme,
                            for: .navigationBar
                        )
                    }
                }
            }
            .onChange(of: showsSidebar, initial: true) { (_: Bool, shows: Bool) in
                router.showsColumns = shows
            }
        }
        // Sor'un sohbet geçmişi: tek sunucu burada (Sor ve sohbet sayfası yığında birlikte durur; ikisi de sunsaydı aynı anda
        // iki sayfa istenirdi).
        .modifier(AskHistorySheetHost(ask: ask, router: router))
        // Ses ya da video içe aktarma (kitaplık ve kayıt düğmesinin menüsü), telefon görüşmesi rehberi ve deneysel görüşme
        // kaydı. Ortam nesnelerinden ÖNCE gelmeli (bkz. aşağıdaki `.environment`).
        .modifier(PhoneImportHost(recorder: recorder, state: imports))
        // Notu yazılan ikinci toplantıdan sonra App Store değerlendirmesi (toplantı listesinden izlenir; not arkadayken bittiyse öne gelince).
        .modifier(PhoneReviewPrompt(store: store, recorder: recorder, account: account, onboardingCompleted: onboardingCompleted))
        // Tam ekran sunum tektir (iki ayrı `fullScreenCover` aynı anda sunulamaz): önce ilk açılış karşılaması, bitince
        // abonelik ekranı ("Abone ol" — Hesap, kayıt kartı —, deneme bitince bir kez ve sunucu aboneliği isteyince;
        // `HostedAccount.upsell`). Karşılama sürerken istenen abonelik ekranı karşılama bitince açılır.
        .fullScreenCover(item: Binding<PhoneRootCover?>(
            get: { phoneRootCover(onboardingCompleted: onboardingCompleted, upsell: account.upsell, isExpanded: account.isUpsellExpanded) },
            set: { (cover: PhoneRootCover?) -> Void in
                // Karşılama kendiliğinden kapanmaz (bitince `onboardingCompleted`); kapatılan sunum abonelik ekranıdır.
                if cover == nil, onboardingCompleted {
                    account.dismissUpsell()
                }
            }
        )) { (cover: PhoneRootCover) in
            switch cover {
            case .onboarding:
                PhoneOnboarding(store: store, calendar: calendar) { (sampleMeetingID: String?) -> Void in
                    // Abonelik ekranı karşılamanın yerine aynı güncellemede geçer (karşılama kapanırken yeni sunum
                    // başlatılmaz; sunum kimliği değişince SwiftUI birini kapatıp ötekini açar).
                    if recorder.phase == .idle {
                        showAutoPaywallIfDue()
                    }
                    UserDefaults.standard.removeObject(forKey: onboardingStepKey)
                    // Örnek toplantı denendiyse kullanıcı onun notuna iner.
                    if let sampleMeetingID {
                        router.show(meetingID: sampleMeetingID)
                    }
                    onboardingCompleted = true
                }
            case .paywall(let reason):
                PhonePaywall(account: account, reason: reason, trigger: account.upsellTrigger, meetings: store.meetings, onConnectCalendar: {
                    account.dismissUpsell()
                    router.openCalendarSettings()
                }) { account.dismissUpsell() }
                    .onAppear {
                        // Kendiliğinden açılış ekran gerçekten görününce işaretlenir: sunulamadıysa bir sonraki fırsatta
                        // yeniden açılır. Kullanıcı kendisi açtıysa da aynı durum için bir daha kendiliğinden açılmaz.
                        if let key = phoneAutoPaywallKey(state: account.state) {
                            UserDefaults.standard.set(true, forKey: key)
                        }
                    }
            }
        }
        // Görev satırları Anımsatıcılar'a eklemek için arşive, toplantı sayfasındaki "Şimdi dene" kaydediciye buradan ulaşır.
        // Bir sayfa (sheet, tam ekran sunum) yalnız sunum değiştiricisinin olduğu yerdeki ortamı alır: ortam nesneleri
        // RootView'un bütün sunumlarından SONRA eklenir, yoksa nesneyi okuyan sayfa açılırken SwiftUI uygulamayı durdurur
        // (telefon görüşmesi rehberi böyle çöktü). `SourceLintTests.phoneRootPresentationsAreInsideTheEnvironment` denetler.
        .environment(store)
        .environment(recorder)
        .environment(imports)
        #if PHONE_DIALER
        .environment(dialer)
        #endif
        // Kayıt sürerken ve karşılama bitmeden anahtar nil: son deneme toplantısı başlarken deneme biterse ekran kayıt
        // bitince, ilk açılışta karşılama bitince açılır (anahtar arada değişip bir daha değişmediği için yoksa ancak bir
        // sonraki açılışta açılırdı).
        .onChange(of: recorder.phase == .idle && onboardingCompleted ? phoneAutoPaywallKey(state: account.state) : nil, initial: true) { (_: String?, key: String?) in
            guard key != nil else {
                return
            }
            showAutoPaywallIfDue()
        }
        .preferredColorScheme(resolvedAppTheme(stored: theme, defaultTheme: .system).colorScheme)
        .onChange(of: ThemeChoiceKey(family: themeFamily, theme: theme)) { (_: ThemeChoiceKey, value: ThemeChoiceKey) in
            ThemeStore.shared.apply(choice: resolvedThemeChoice(storedFamily: value.family, storedTheme: value.theme, defaultTheme: .system))
        }
        // Widget'lar ve canlı etkinlik uygulamanın ayarlarını okuyamaz: palet ve vurgu App Group'tan paylaşılır.
        .onChange(of: widgetLook(family: ThemeStore.shared.palette.family, accent: appearance.accent), initial: true) { (_: WidgetLook, look: WidgetLook) in
            shareWidgetLook(look: look)
        }
        .onChange(of: player.meetingID, initial: true) { (_: String?, id: String?) in
            store.playingMeetingID = id
        }
        .onChange(of: recorder.phase) { (_: RecorderPhase, phase: RecorderPhase) in
            // Kayıt başlarken çalma durur (mikrofon ve hoparlör aynı oturumu paylaşamaz); açık sayfalar kapanır, canlı kayıt
            // ana ekranın yerinde görünür (kısayol, bildirim ya da canlı etkinlikle başlatıldıysa da).
            if phase == .starting || phase == .recording {
                player.stop()
                router.showHome()
            }
        }
        .onChange(of: scenePhase, initial: true) { (_: ScenePhase, phase: ScenePhase) in
            // Takvim açılışta ve uygulama öne gelince yeniden okunur (izin bu arada geri alınmış olabilir).
            if phase == .active {
                calendar.start()
                // Bildirim izni iPhone Ayarları'nda değişmiş olabilir; notu yazılmış toplantı varsa ve izin hiç
                // sorulmadıysa şimdi sorulur (tanıtım modunda sorulmaz); bildirimler yenilenir.
                if !phoneIsDemoLaunch() {
                    let records: [MeetingRecord] = store.meetings
                    Task { await EngagementNotifier.shared.appBecameActive(records: records) }
                }
            }
            // Kayıt arka planda sürer; görünmeyen kayıt ekranının işi durur, öne dönünce uzaktayken gelen metin hemen
            // görünür (bkz. `PhoneRecorder.enterBackground`).
            if phase == .background {
                recorder.enterBackground()
                // The "go back" sheet of the keyboard's warm-up is done once the user left: it does not greet them the
                // next time they open Gistsmith.
                PhoneKeyboardHost.shared.isShowingSessionScreen = false
            } else if phase == .active {
                recorder.enterForeground()
                // Kayıttan önce boş yer (Ayarlar'da yer açılmış ya da dolmuş olabilir).
                recorder.refreshRecordingDiskSpace()
            }
            // Arka planda süresi dolup iptal edilen işleme öne dönünce sürer (yoksa toplantı bir sonraki açılışa dek
            // "Hazırlanıyor"da kalırdı). Açılıştaki ilk çağrı `.task`'tadır; işlenmekte olanlar atlanır.
            if phase == .background {
                wasInBackground = true
            } else if phase == .active, wasInBackground {
                wasInBackground = false
                Task { await recorder.resumeUnfinished() }
            }
        }
    }
}

/// Toplantı arşivi: giriş yapan hesabın bu iPhone'daki `Sessions` klasörü. (iCloud eşitlemesi bu sürümde kapalı; Mac'le
/// isteğe bağlı eşitleme kendi sunucumuz üzerinden, bkz. `HostedSyncCenter`.)
@MainActor
@Observable
final class PhoneStore {
    private static let logger: Logger = Logger(subsystem: "com.senoldogan.AINotepad", category: "PhoneStore")
    /// Hesabın toplantıları (en yeni önce); değişince bağlanan iş çalışır (bildirimler yeniden kurulur).
    private(set) var meetings: [MeetingRecord] = [] {
        didSet {
            onNotificationInputsChanged?()
            // Spotlight'taki kopya farkla güncellenir (yalnız oturum açık ve hesap yüklüyken; bkz. MeetingSpotlightIndex).
            MeetingSpotlightIndex.shared.update(
                records: meetings, userName: userName, isAllowed: HostedAccount.shared.isAccountDataLoaded && !HostedAccount.shared.requiresSignIn
            )
        }
    }
    /// Toplantılar en az bir kez diskten okundu: o zamana dek bildirim planına dokunulmaz (boş listeyle bekleyen görev
    /// bildirimleri silinmesin).
    @ObservationIgnored private(set) var isLoaded: Bool = false
    /// Toplantılar ya da ad değişti (uygulama bağlar: görev ve özet bildirimleri yeniden kurulur). Markdown kopyaları için
    /// olan `onMeetingsChanged`'den ayrı: ikisi de bağlanır, biri diğerinin yerine geçmez.
    @ObservationIgnored var onNotificationInputsChanged: (@MainActor () -> Void)?
    /// Okunamayan klasörler ya da klasöre erişim hatası (her okumada yenilenir).
    private(set) var loadProblems: [String] = []
    /// Toplantı işlemlerinin hataları (not yenileme, düzenleme, görev işareti…): okumayla silinmez; toplantı sayfasında
    /// ve Görevler'de de görünür, kullanıcı kapatır (`dismissActionProblems`).
    private(set) var actionProblems: [String] = []
    /// Kullanıcıya gösterilen tüm sorunlar (Toplantılar listesi).
    var problems: [String] { loadProblems + actionProblems }
    /// Çalan toplantı: sesi saklama süresiyle silinmez (dosyaları kullanımda).
    var playingMeetingID: String?
    /// Elle eklenen ve kaldırılan kişiler (`People.json`, Mac'tekiyle aynı biçim; bkz. `PhonePeopleList`).
    private(set) var peopleBook: PeopleBook = .empty
    /// Kişiler defteri okunamadı ya da yazılamadı.
    private(set) var peopleBookError: String?
    /// Defter okundu: okunamadıysa üzerine yazılmaz (boş defterle eski kişiler silinmesin).
    @ObservationIgnored private var peopleBookLoaded: Bool = false
    /// Sesinden tanıma: kayıtlı sesler ve ses izi modeli (bkz. `PhoneVoices`).
    let voices: PhoneVoices = PhoneVoices()
    @ObservationIgnored private var peopleCache: MemoCache<PeopleDirectoryInput, [PersonSummary]> = .empty
    @ObservationIgnored private var analyticsCache: MemoCache<AnalyticsInput, MeetingAnalytics> = .empty

    /// Kişiler dizini (`peopleDirectory`); toplantılar, sesler, defter ve ad değişmedikçe yeniden hesaplanmaz.
    func peopleDirectory() -> [PersonSummary] {
        let input: PeopleDirectoryInput = PeopleDirectoryInput(records: meetings, voices: voices.registered, book: peopleBook, userName: userName)
        let result: (output: [PersonSummary], cache: MemoCache<PeopleDirectoryInput, [PersonSummary]>) = memoized(input: input, cache: peopleCache) {
            AINotepadCore.peopleDirectory(records: $0.records, voices: $0.voices, book: $0.book, userName: $0.userName)
        }
        peopleCache = result.cache
        return result.output
    }

    /// İstatistikler (`meetingAnalytics`); toplantılar, dönem, ad ya da gün değişmedikçe yeniden hesaplanmaz.
    func analytics(period: AnalyticsPeriod) -> MeetingAnalytics {
        let now: Date = Date()
        let input: AnalyticsInput = AnalyticsInput(records: meetings, period: period, userName: userName, day: Calendar.current.startOfDay(for: now))
        let result: (output: MeetingAnalytics, cache: MemoCache<AnalyticsInput, MeetingAnalytics>) = memoized(input: input, cache: analyticsCache) {
            meetingAnalytics(records: $0.records, period: $0.period, userName: $0.userName, now: now, calendar: Calendar.current)
        }
        analyticsCache = result.cache
        return result.output
    }

    /// Listeyi arka planda okur; art arda gelen istekleri birleştirir.
    @ObservationIgnored private let reloader: MeetingReloader = MeetingReloader()
    /// Liste değişti (önceki ve yeni liste): not hazır olunca ya da değişince Markdown klasöründeki kopya yenilenir (bkz.
    /// `PhoneIntegrations.refreshMarkdownFolderCopies`; oturum kurulurken bağlanır).
    @ObservationIgnored var onMeetingsChanged: (@MainActor ([MeetingRecord], [MeetingRecord]) -> Void)?

    /// Toplantıları arka planda yeniden okur; beklemeden döner.
    func reload() {
        Task { await reloadAndWait() }
    }

    /// Listeyi değiştirir ve değişikliği bildirir.
    private func replaceMeetings(records: [MeetingRecord]) {
        let previous: [MeetingRecord] = meetings
        meetings = records
        onMeetingsChanged?(previous, records)
    }

    /// Toplantıları diskten yeniden okur (en yeni önce). Okuma ana iş parçacığının dışında yapılır; liste güncellenince
    /// döner.
    func reloadAndWait() async {
        await reloader.reload(load: { () async throws -> MeetingLoadResult in
            try await loadMeetingsInBackground(location: .local)
        }, apply: { (result: MeetingLoadResult) -> Void in
            self.isLoaded = true
            self.replaceMeetings(records: result.meetings)
            self.loadProblems = result.failures.map { (failure: MeetingLoadFailure) -> String in "\(failure.folder): \(failure.reason)" }
        }, fail: { (error: any Error) -> Void in
            self.loadProblems = [userFacingMessage(error: error)]
        })
    }

    /// Eşitlemenin söylediğini (ör. kendi notların iki cihazda düzenlendi) işlem sorunlarıyla gösterir; kullanıcı kapatır.
    func reportSyncNotice(message: String) {
        actionProblems = appendUnique(messages: actionProblems, message: message)
    }

    /// İşlem hatalarını kapatır.
    func dismissActionProblems() {
        actionProblems = []
    }

    /// Kişiler defterini okur (hesabın klasöründen; Mac'teki `loadPeople`).
    func loadPeople() {
        do {
            peopleBook = try loadPeopleBook(url: try peopleFileURL())
            peopleBookLoaded = true
            peopleBookError = nil
        } catch {
            Self.logger.error("Kişiler defteri okunamadı, hata: \(String(describing: error), privacy: .private)")
            peopleBookError = userFacingMessage(error: error)
        }
    }

    /// Kişi ekler ya da bilgilerini günceller (adı konuşma tanımaya da verilir).
    func savePerson(name: String, role: String, email: String) {
        storePeople(book: addingPerson(book: peopleBook, person: SavedPerson(name: name, role: role, email: email, addedAt: Date())))
    }

    /// Elle eklenen kişinin adını ve bilgilerini değiştirir; kayıtlı sesi yeni ada taşınır.
    func renamePerson(oldName: String, name: String, role: String, email: String) {
        storePeople(book: renamingPerson(book: peopleBook, oldName: oldName, person: SavedPerson(name: name, role: role, email: email, addedAt: Date())))
        if peopleBookError == nil {
            voices.personRenamed(oldName: oldName, newName: name)
        }
    }

    /// Kişiyi Kişiler'den kaldırır ve sesini unutur (toplantılardaki adı kalır).
    func removePerson(name: String) {
        storePeople(book: removingPerson(book: peopleBook, name: name, now: Date()))
        if peopleBookError == nil {
            voices.personRemoved(name: name)
        }
    }

    private func storePeople(book: PeopleBook) {
        guard peopleBookLoaded else {
            peopleBookError = String(localized: "Kişiler defteri okunamadığı için değişiklik kaydedilmedi; People.json dosyasını denetle ve uygulamayı yeniden aç.")
            return
        }
        do {
            try savePeopleBook(book: book, url: try peopleFileURL())
            peopleBook = book
            peopleBookError = nil
        } catch {
            Self.logger.error("Kişiler defteri yazılamadı, hata: \(String(describing: error), privacy: .private)")
            peopleBookError = userFacingMessage(error: error)
        }
    }

    /// Kaydedilen toplantıyı listeye yazar (her kayıtta klasör yeniden okunmaz).
    func upsert(record: MeetingRecord) {
        replaceMeetings(records: upsertMeeting(records: meetings, record: record))
        // Süren arka plan okuması bu yazmayı görmemiş olabilir: sonucu bu kaydı geri almasın.
        reloader.invalidate()
    }

    /// Karşılamadaki örnek toplantıyı saklar (eşitlenmez, işlenmez) ve kimliğini döndürür. Saklı bir örnek toplantı varsa
    /// yenisi yazılmaz: kullanıcının bu denemede yazdığı not ona yazılır.
    func addSampleMeeting(script: SampleMeetingScript, note: MeetingNote, myNotes: String, audio: URL) throws -> String {
        if let existingID = existingSampleMeetingID(records: meetings), let existing = meetings.first(where: { $0.id == existingID }) {
            let updated: MeetingRecord = existing.with(myNotes: myNotes)
            try saveMeeting(record: updated, directory: try sessionDirectory(id: existingID))
            upsert(record: updated)
            return existingID
        }
        let record: MeetingRecord = try writeSampleMeeting(
            script: script, note: note, speakerNames: sampleMeetingSpeakerNames, myNotes: myNotes, audio: audio, now: Date()
        )
        upsert(record: record)
        Self.logger.info("Örnek toplantı saklandı, toplantı: \(record.id, privacy: .public)")
        return record.id
    }

    /// Konuşmacılara ad verir ("Konuşmacı 2 = Aino"; boş ad etiketi geri getirir). Kayıttaki, işlenen ya da notu
    /// yazılan toplantıda yapılmaz (işleme bitince kayıt bütünüyle yazılır, ad kaybolurdu). Değişiklik diskteki en güncel
    /// kayda uygulanır (Mac'te iCloud'la gelmiş düzenlemeler bellekteki eski kopyayla ezilmesin).
    /// Yüz yüze toplantıda kullanıcının konuşmacısı seçildi ("Hangisi sendin?"): ad henüz yoksa saklanır, konuşmacıya
    /// kullanıcının adı verilir (görevleri Görevlerim'e düşer). Adlandırılamazsa neden sorunlarda görünür.
    func nameUserSpeaker(meetingID: String, person: Int, name: String) {
        if userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setUserName(name: name)
        }
        do {
            try renameSpeakers(meetingID: meetingID, names: [person: name])
        } catch {
            Self.logger.error("Kullanıcının konuşmacısı adlandırılamadı, toplantı: \(meetingID, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    func renameSpeakers(meetingID: String, names: [Int: String]) throws {
        guard let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording, record.status != .processing,
              meetingJobs[meetingID] == nil else {
            throw StorageError.writeFailed(path: meetingID, reason: "kayıtta ya da işleniyor")
        }
        let directory: URL = try sessionDirectory(id: meetingID)
        let fresh: MeetingRecord = try loadMeeting(directory: directory)
        let updated: MeetingRecord = fresh.with(speakerNames: renamingSpeakers(names: fresh.speakerNames, edits: names))
        try saveMeeting(record: updated, directory: directory)
        upsert(record: updated)
        // Adı verilen kişinin sesi hatırlanır (sesinden tanıma açıksa); düzeltilen adın sesi eski addan geri alınır.
        voices.speakersRenamed(meetingID: meetingID, previousNames: fresh.speakerNames, edits: names, voiceprints: fresh.voiceprints)
    }

    /// Anımsatıcılar bağlantısı (görevi Anımsatıcılar'a ekleme; izin ilk eklemede sorulur).
    @ObservationIgnored private let eventKit: EventKitConnector = EventKitConnector()

    /// Görevi Apple Anımsatıcılar'a ekler ve toplantıda "eklendi" diye işaretler (Mac'teki "Anımsatıcılara ekle"). İzin
    /// yoksa ya da kaydedilemezse hata fırlar (`EventKitError`); eklendi ama işaret yazılamadıysa yazma hatası fırlar.
    func addToReminders(meetingID: String, task: NoteTask) async throws {
        guard let record = meetings.first(where: { $0.id == meetingID }), let note = record.note else {
            throw StorageError.writeFailed(path: meetingID, reason: "toplantı ya da not yok")
        }
        // Anımsatıcıdaki toplantı adı ve sahip konuşmacı adlarıyla (görev zaten adlandırılmış kopyadır).
        let shown: MeetingRecord = namedRecord(record: record, userName: userName)
        try await eventKit.addReminder(draft: reminderDraft(record: shown, task: task, language: note.writtenLanguage, calendar: Calendar.current))
        try updateMeeting(meetingID: meetingID) { (current: MeetingRecord) -> MeetingRecord in markingReminded(record: current, task: task) }
    }

    /// Toplantıya küçük bir düzenleme uygular (ad, klasör, işaretli anlar, kendi notların). Kayıttaki, işlenen ya da notu
    /// yazılan toplantıda yapılmaz (işleme bitince kayıt bütünüyle yazılır, düzenleme kaybolurdu). Değişiklik diskteki en
    /// güncel kayda uygulanır (Mac'te iCloud'la gelmiş düzenlemeler bellekteki eski kopyayla ezilmesin).
    func updateMeeting(meetingID: String, change: (MeetingRecord) -> MeetingRecord) throws {
        guard let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording, record.status != .processing,
              meetingJobs[meetingID] == nil else {
            throw StorageError.writeFailed(path: meetingID, reason: "kayıtta ya da işleniyor")
        }
        let directory: URL = try sessionDirectory(id: meetingID)
        let updated: MeetingRecord = change(try loadMeeting(directory: directory))
        try saveMeeting(record: updated, directory: directory)
        upsert(record: updated)
    }

    /// Kendi notlarını saklar ve notu onlarla yeniden yazar (Mac'teki "Notlarım"). Notlar hemen saklanır; not yazılamazsa
    /// notlar kalır, neden sorunlarda görünür.
    func saveMyNotes(meetingID: String, text: String) async {
        do {
            try updateMeeting(meetingID: meetingID) { (record: MeetingRecord) -> MeetingRecord in record.with(myNotes: text) }
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Notların kaydedilemedi: \(userFacingMessage(error: error))"))
            return
        }
        guard let record = rewritableRecord(meetingID: meetingID) else {
            return
        }
        // Geçmişteki ad Mac'teki gibi (⋯ › Geri al).
        await rewriteNote(record: record, reason: String(localized: "Kendi notlarınla yeniden yazıldı"))
    }

    /// Görevin tamamlandı işaretini değiştirir ve toplantıyı saklar. Değişiklik diskteki en güncel kayda uygulanır
    /// (Mac'te iCloud'la gelmiş düzenlemeler bellekteki eski kopyayla ezilmesin).
    func toggleTask(meetingID: String, task: NoteTask) {
        guard let record = meetings.first(where: { $0.id == meetingID }) else {
            return
        }
        guard record.status != .recording, record.status != .processing else {
            // Dokunuş boşa gitmesin: işleme bitince not bütünüyle yazılır, işaret kaybolurdu.
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı işlenirken görev işaretlenemez; işleme bitince yeniden dene."))
            return
        }
        do {
            let directory: URL = try sessionDirectory(id: meetingID)
            let updated: MeetingRecord = togglingTask(record: try loadMeeting(directory: directory), task: task)
            try saveMeeting(record: updated, directory: directory)
            upsert(record: updated)
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı kaydedilemedi: \(userFacingMessage(error: error))"))
        }
    }

    /// Görev bildirimindeki "Tamamlandı": görev tamamlandı diye işaretlenir (zaten tamamlandıysa değişmez); uygulama
    /// öne gelmeden de çalışır. Toplantı kayıtta ya da işlenirken veya not bu arada yeniden yazılıp görev artık yoksa
    /// işaretlenmez, neden loglanır ve Görevler'de görünür.
    func completeTaskFromNotification(meetingID: String, taskKey key: String) {
        guard let record = meetings.first(where: { $0.id == meetingID }), hasTask(record: record, key: key) else {
            Self.logger.warning("Bildirimdeki görev işaretlenemedi (toplantı ya da görev yok), toplantı: \(meetingID, privacy: .public)")
            return
        }
        do {
            try updateMeeting(meetingID: meetingID) { (current: MeetingRecord) -> MeetingRecord in markingTaskDone(record: current, key: key) }
        } catch {
            Self.logger.error("Bildirimdeki görev işaretlenemedi, toplantı: \(meetingID, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı kaydedilemedi: \(userFacingMessage(error: error))"))
        }
    }

    /// Kullanıcının elle yazdığı görevi toplantının notuna ekler (diskteki en güncel kayda); toplantı işlenirken, notsuzken
    /// ya da aynı iş varsa eklenmez, nedeni sorunlarda görünür.
    func addTask(meetingID: String, description: String, dueDay: Date?) {
        guard let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording, record.status != .processing else {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı işlenirken görev eklenemez; işleme bitince yeniden dene."))
            return
        }
        do {
            let name: String = userName
            var added: Bool = false
            try updateMeeting(meetingID: meetingID) { (current: MeetingRecord) -> MeetingRecord in
                guard let updated = addingTask(record: current, description: description, dueDay: dueDay, userName: name, calendar: Calendar.current) else {
                    return current
                }
                added = true
                return updated
            }
            if !added {
                actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Görev eklenemedi: bu toplantıda aynı görev zaten var."))
            }
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı kaydedilemedi: \(userFacingMessage(error: error))"))
        }
    }

    /// Elle eklenmiş görevi siler (nottan gelen görev silinmez).
    func removeAddedTask(meetingID: String, task: NoteTask) {
        do {
            try updateMeeting(meetingID: meetingID) { (current: MeetingRecord) -> MeetingRecord in removingAddedTask(record: current, task: task) }
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Toplantı kaydedilemedi: \(userFacingMessage(error: error))"))
        }
    }

    // MARK: Ad ve tanıma sözlüğü

    /// `namedMeetings` için son adlandırılan notlar: görünüm her çizimde bütün notlarda etiket aramasın.
    @ObservationIgnored private var namedMeetingsCache: NamedRecordsCache = .empty
    /// `namedMeetings`, `meetingSections`, `taskLists` and `meetingTranscript` results (see each).
    @ObservationIgnored private var namedListCache: MemoCache<PhoneNamedMeetingsInput, PhoneNamedMeetings> = .empty
    /// Keyed by the listed meetings' IDs: home and the library list different meetings and are drawn at the same time
    /// in the wide layout; one entry would make each redraw of one rebuild the other's sections.
    @ObservationIgnored private var sectionsCaches: [[String]: MemoCache<PhoneMeetingSectionsInput, [MeetingSection]>] = [:]
    @ObservationIgnored private var taskListsCache: MemoCache<PhoneTaskListsInput, PhoneTaskLists> = .empty
    @ObservationIgnored private var transcriptCaches: [String: MemoCache<MeetingRecord, PhoneMeetingTranscript>] = [:]
    /// `folders` and `askScopeMenu` results (see each).
    @ObservationIgnored private var foldersCache: MemoCache<PhoneFoldersInput, [FolderSummary]> = .empty
    /// Keyed by the field's context (Ask, a meeting page, a folder...), for the same reason as `sectionsCaches`.
    @ObservationIgnored private var askScopeMenuCaches: [AskScope: MemoCache<PhoneAskScopeMenuInput, AskScopeMenu>] = [:]
    /// Lists kept per key in `sectionsCaches` and `askScopeMenuCaches`.
    private static let keyedCacheLimit: Int = 4
    /// Meeting pages whose transcript stays cached (a meeting opened from another, and the way back).
    private static let transcriptCacheLimit: Int = 4
    /// Arama önbelleği (katlanmış metinler); arama ana iş parçacığının dışında çalışır.
    @ObservationIgnored let searchCache: MeetingSearchCache = MeetingSearchCache()

    /// Toplantılar konuşmacı adlarıyla (`namedRecords`), `meetings` ile aynı sırada; yalnız okumak için (saklı not genel
    /// etiketleri korur, değişiklikler kimlikle saklı kayda yapılır). Notu, adları ya da kullanıcı adı değişmeyen
    /// toplantılar önbellekten gelir; `meetings` ve `userName` okunduğu için görünümler değişince yenilenir. Adlandırma
    /// bu yoldan yapılır (`SourceLintTests`).
    /// The named list itself is memoized on the meeting list and user name: an unchanged list (the same array buffer)
    /// is compared in constant time, so a screen redrawn many times (home, search, a meeting page) does not compare
    /// every note again.
    func namedMeetings() -> [MeetingRecord] {
        let previous: NamedRecordsCache = namedMeetingsCache
        let input: PhoneNamedMeetingsInput = PhoneNamedMeetingsInput(records: meetings, userName: userName)
        let result: (output: PhoneNamedMeetings, cache: MemoCache<PhoneNamedMeetingsInput, PhoneNamedMeetings>) = memoized(input: input, cache: namedListCache) {
            (input: PhoneNamedMeetingsInput) -> PhoneNamedMeetings in
            let named: (records: [MeetingRecord], cache: NamedRecordsCache) = namedRecords(records: input.records, userName: input.userName, cache: previous)
            return PhoneNamedMeetings(records: named.records, cache: named.cache)
        }
        namedListCache = result.cache
        namedMeetingsCache = result.output.cache
        return result.output.records
    }

    /// `records` (named meetings, newest first) grouped by date for the home screen and the library
    /// (`meetingSections`); recomputed only when the listed meetings, the day or the interface language change. Month
    /// titles are formatted per meeting, which made every redraw of a long list slow.
    func meetingSections(records: [MeetingRecord], now: Date) -> [MeetingSection] {
        let locale: Locale = interfaceLocale()
        let calendar: Calendar = Calendar.current
        let input: PhoneMeetingSectionsInput = PhoneMeetingSectionsInput(
            records: records, day: calendar.startOfDay(for: now), timeZoneIdentifier: calendar.timeZone.identifier, localeIdentifier: locale.identifier
        )
        let key: [String] = records.map(\.id)
        let result: (output: [MeetingSection], cache: MemoCache<PhoneMeetingSectionsInput, [MeetingSection]>) = memoized(input: input, cache: sectionsCaches[key] ?? .empty) {
            (input: PhoneMeetingSectionsInput) -> [MeetingSection] in
            AINotepadCore.meetingSections(records: input.records, now: now, calendar: .current, locale: locale)
        }
        sectionsCaches = retainingMemoCaches(caches: sectionsCaches, key: key, cache: result.cache, limit: Self.keyedCacheLimit)
        return result.output
    }

    /// The user's tasks (`myTasks`), split into open and done, with the open ones grouped by due day
    /// (`groupedByDueDay`). Reading due dates is costly (free-text dates in the note's language), so the lists are
    /// recomputed only when the meetings, the user name or the day change, not on every redraw of home, Tasks, the
    /// library or the Apple Watch snapshot.
    func taskLists(now: Date) -> PhoneTaskLists {
        let calendar: Calendar = Calendar.current
        let input: PhoneTaskListsInput = PhoneTaskListsInput(
            records: namedMeetings(), day: calendar.startOfDay(for: now), timeZoneIdentifier: calendar.timeZone.identifier
        )
        let result: (output: PhoneTaskLists, cache: MemoCache<PhoneTaskListsInput, PhoneTaskLists>) = memoized(input: input, cache: taskListsCache) {
            (input: PhoneTaskListsInput) -> PhoneTaskLists in
            phoneTaskLists(namedRecords: input.records, now: now, calendar: .current)
        }
        taskListsCache = result.cache
        return result.output
    }

    /// The meeting page's transcript paragraphs and language-skipped segments (`phoneMeetingTranscript`), kept per
    /// meeting while the record is unchanged: the page redraws on every layout, player and Ask change, and a long
    /// transcript took tens of milliseconds to rebuild each time. Holds the last few opened meetings.
    func meetingTranscript(record: MeetingRecord) -> PhoneMeetingTranscript {
        let cache: MemoCache<MeetingRecord, PhoneMeetingTranscript> = transcriptCaches[record.id] ?? .empty
        let result: (output: PhoneMeetingTranscript, cache: MemoCache<MeetingRecord, PhoneMeetingTranscript>) = memoized(input: record, cache: cache) {
            (record: MeetingRecord) -> PhoneMeetingTranscript in
            phoneMeetingTranscript(record: record)
        }
        transcriptCaches = retainingMemoCaches(caches: transcriptCaches, key: record.id, cache: result.cache, limit: Self.transcriptCacheLimit)
        return result.output
    }

    /// Kullanıcının adı (notta "Sen" ve sana düşen görevler, Sor, konuşmacılar, takip e-postası): hesabın ayar alanında
    /// (Mac'teki Gistsmith'le aynı anahtar); aynı iPhone'daki başka bir hesap bu adı görmez. Hesap verisi yüklenince
    /// okunur (bkz. `loadIdentity`).
    private(set) var userName: String = ""
    /// Tanıma sözlüğü (satır ya da virgülle; Mac'teki "Tanıma sözlüğü"); ad gibi saklanır.
    private(set) var vocabulary: String = ""
    /// Profilin unvanı, şirketi ve şirket açıklaması (Mac'teki Ayarlar > Profil); ad gibi saklanır, notlara bağlam
    /// olarak gider (bkz. `userProfilePromptBlock`).
    private(set) var jobTitle: String = ""
    private(set) var companyName: String = ""
    private(set) var companyDescription: String = ""

    /// Kullanıcının profili (not, düzenleme, Sor ve takip e-postası istemlerine).
    var userProfile: UserProfile {
        UserProfile(name: userName, jobTitle: jobTitle, companyName: companyName, companyDescription: companyDescription)
    }

    /// Adı ve tanıma sözlüğünü okur (hesap verisi yüklenince). Okunamazsa neden sorunlarda görünür.
    func loadIdentity() {
        do {
            let defaults: UserDefaults = try hostedActiveAccountDefaults()
            userName = defaults.string(forKey: PhoneSettingsKey.userName) ?? ""
            vocabulary = defaults.string(forKey: PhoneSettingsKey.customVocabulary) ?? ""
            jobTitle = defaults.string(forKey: PhoneSettingsKey.jobTitle) ?? ""
            companyName = defaults.string(forKey: PhoneSettingsKey.companyName) ?? ""
            companyDescription = defaults.string(forKey: PhoneSettingsKey.companyDescription) ?? ""
        } catch {
            Self.logger.error("Ad ve sözlük okunamadı, hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    /// Adı hesabın ayar alanına saklar; saklanamazsa neden sorunlarda görünür.
    func setUserName(name: String) {
        do {
            try hostedActiveAccountDefaults().set(name, forKey: PhoneSettingsKey.userName)
            userName = name
            // Kullanıcıya düşen görevler adla da belirlenir.
            onNotificationInputsChanged?()
        } catch {
            Self.logger.error("Ad saklanamadı, hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    /// Profil alanını (`key`) en fazla `limit` karakterle hesabın ayar alanına saklar; saklanan metni, saklanamazsa
    /// (neden sorunlarda görünür) nil döner.
    private func storeProfileText(text: String, limit: Int, key: String) -> String? {
        let capped: String = cappedProfileText(text: text, limit: limit)
        do {
            try hostedActiveAccountDefaults().set(capped, forKey: key)
            return capped
        } catch {
            Self.logger.error("Profil saklanamadı, anahtar: \(key, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
            return nil
        }
    }

    /// Unvanı saklar.
    func setJobTitle(text: String) {
        jobTitle = storeProfileText(text: text, limit: profileFieldLimit, key: PhoneSettingsKey.jobTitle) ?? jobTitle
    }

    /// Şirket adını saklar.
    func setCompanyName(text: String) {
        companyName = storeProfileText(text: text, limit: profileFieldLimit, key: PhoneSettingsKey.companyName) ?? companyName
    }

    /// Şirket açıklamasını saklar.
    func setCompanyDescription(text: String) {
        companyDescription = storeProfileText(text: text, limit: profileDescriptionLimit, key: PhoneSettingsKey.companyDescription) ?? companyDescription
    }

    /// Tanıma sözlüğünü hesabın ayar alanına saklar; saklanamazsa neden sorunlarda görünür.
    func setVocabulary(text: String) {
        do {
            try hostedActiveAccountDefaults().set(text, forKey: PhoneSettingsKey.customVocabulary)
            vocabulary = text
            PhoneKeyboardHost.shared.syncShared()
        } catch {
            Self.logger.error("Tanıma sözlüğü saklanamadı, hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    // MARK: Silinen hesabın toplantıları

    /// Bu iPhone'da silinen hesabın toplantılarını giriş yapan hesaba (`userID`) taşır (kayıt ekranındaki kart ya da
    /// Ayarlar › Hesap; bkz. `HostedDeletedMeetings`) ve listeyi yeniden okur. Hiçbir toplantı silinmez; taşınamayanın
    /// nedeni kartta ve Ayarlar › Hesap'ta görünür. Oturum yoksa neden sorunlarda görünür.
    func moveDeletedAccountMeetings(userID: String?) {
        guard let userID else {
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: HostedClientError.notSignedIn))
            return
        }
        if HostedDeletedMeetings.shared.moveIntoActiveAccount(userID: userID) > 0 {
            reload()
        }
    }

    // MARK: Klasörler

    /// Oluşturulan klasörler (toplantısız olanlar dahil): hesabın ayar alanında (Mac'teki Gistsmith'le aynı anahtar),
    /// hesap verisi yüklenince okunur (bkz. `loadFolders`).
    private(set) var savedFolders: [String] = []

    /// Klasörler ve toplantı sayıları (boş klasörler dahil).
    /// Memoized on the meetings and the saved folders: every meeting row's menu and every Ask field reads it.
    var folders: [FolderSummary] {
        let input: PhoneFoldersInput = PhoneFoldersInput(records: meetings, saved: savedFolders)
        let result: (output: [FolderSummary], cache: MemoCache<PhoneFoldersInput, [FolderSummary]>) = memoized(input: input, cache: foldersCache) {
            (input: PhoneFoldersInput) -> [FolderSummary] in
            meetingFolders(records: input.records, saved: input.saved)
        }
        foldersCache = result.cache
        return result.output
    }

    /// The Ask field's scope chip (`askScopeMenu`) for `context` with `selected` chosen, memoized on its inputs: the
    /// conversation redraws on every streamed piece of an answer, and the menu walks the whole archive for people.
    func askScopeMenu(context: AskScope, selected: AskScope) -> AskScopeMenu {
        let input: PhoneAskScopeMenuInput = PhoneAskScopeMenuInput(context: context, selected: selected, records: meetings, folders: folders, userName: userName)
        let result: (output: AskScopeMenu, cache: MemoCache<PhoneAskScopeMenuInput, AskScopeMenu>) = memoized(input: input, cache: askScopeMenuCaches[context] ?? .empty) {
            (input: PhoneAskScopeMenuInput) -> AskScopeMenu in
            AINotepadUI.askScopeMenu(context: input.context, selected: input.selected, records: input.records, folders: input.folders, userName: input.userName)
        }
        askScopeMenuCaches = retainingMemoCaches(caches: askScopeMenuCaches, key: context, cache: result.cache, limit: Self.keyedCacheLimit)
        return result.output
    }

    /// Kayıtlı klasörleri okur (hesap verisi yüklenince). Okunamazsa neden sorunlarda görünür.
    func loadFolders() {
        do {
            savedFolders = try hostedActiveAccountDefaults().stringArray(forKey: savedFoldersKey) ?? []
        } catch {
            Self.logger.error("Klasörler okunamadı, hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    /// Boş klasör oluşturur (Mac'teki "+"); aynı ad varsa bir şey yapmaz.
    func createFolder(name: String) {
        guard let updated = addingFolder(saved: savedFolders, records: meetings, name: name) else {
            return
        }
        storeFolders(folders: updated)
    }

    /// Klasörü siler (Mac'teki "Klasörü sil"): toplantılar silinmez, klasörsüz kalır. İçinde üzerinde iş süren (`locked`)
    /// toplantı varsa silinmez (o toplantı klasörden çıkarılamaz, klasör yeniden belirirdi); arayüz bu durumda düğmeyi
    /// kapatır. Klasörden çıkarılamayan toplantının nedeni sorunlarda görünür.
    func deleteFolder(name: String, locked: Set<String>) {
        let inside: [MeetingRecord] = meetingsInFolder(records: meetings, folder: name)
        guard !inside.contains(where: { locked.contains($0.id) }) else {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "İçinde kayıttaki ya da işlenen toplantı olan klasör silinemez."))
            return
        }
        storeFolders(folders: removingFolder(saved: savedFolders, name: name))
        for error in moveMeetings(ids: Set(inside.map(\.id)), to: nil, locked: locked) {
            actionProblems = appendUnique(messages: actionProblems, message: error)
        }
    }

    /// Toplantıları klasöre taşır (nil: klasörden çıkarır; ad kırpılır, boş ad klasörden çıkarır); üzerinde iş süren
    /// (`locked`) toplantılar atlanır. Taşınamayanların hataları (tekilleştirilmiş) döner.
    func moveMeetings(ids: Set<String>, to folder: String?, locked: Set<String>) -> [String] {
        let trimmed: String? = folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        let target: String? = trimmed?.isEmpty == false ? trimmed : nil
        return ids.subtracting(locked).sorted().reduce(into: [String]()) { (errors: inout [String], id: String) -> Void in
            do {
                try updateMeeting(meetingID: id) { (current: MeetingRecord) -> MeetingRecord in current.with(folder: target) }
            } catch {
                errors = appendUnique(messages: errors, message: "\(String(localized: "Klasöre taşınamadı")): \(userFacingMessage(error: error))")
            }
        }
    }

    /// Klasör listesini hesabın ayar alanına saklar; saklanamazsa neden sorunlarda görünür.
    private func storeFolders(folders: [String]) {
        do {
            try hostedActiveAccountDefaults().set(folders, forKey: savedFoldersKey)
            savedFolders = folders
        } catch {
            Self.logger.error("Klasörler saklanamadı, hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    // MARK: Son silinenler

    /// Son silinenler (en son silinen önce): `recentlyDeletedRetentionDays` gün geri yüklenebilir, sonra kalıcı silinir.
    private(set) var deletedMeetings: [DeletedMeeting] = []
    /// Son silinenlerde okunamayan klasörler ya da klasöre erişim hatası (her okumada yenilenir).
    private(set) var deletedLoadProblems: [String] = []
    /// Her okumada ve her değişiklikte artar: süren okuma sonradan yapılan silmeyi ya da geri yüklemeyi geri almasın.
    @ObservationIgnored private var deletedGeneration: Int = 0

    /// Son silinenleri arka planda yeniden okur; liste güncellenince döner.
    func reloadDeletedAndWait() async {
        deletedGeneration += 1
        let generation: Int = deletedGeneration
        do {
            let result: DeletedMeetingsLoadResult = try await loadRecentlyDeletedInBackground()
            guard generation == deletedGeneration else {
                return
            }
            deletedMeetings = result.meetings
            deletedLoadProblems = result.failures.map { (failure: MeetingLoadFailure) -> String in "\(failure.folder): \(failure.reason)" }
        } catch {
            guard generation == deletedGeneration else {
                return
            }
            deletedLoadProblems = [userFacingMessage(error: error)]
        }
    }

    /// Toplantıları son silinenlere taşır (Mac'te Çöp Sepeti); `recentlyDeletedRetentionDays` gün geri yüklenebilir.
    /// Üzerinde iş süren (`locked`: kayıtta, işleniyor, notu yazılıyor, sunucu oturumu hazırlanıyor) toplantı
    /// silinmez. Silinemeyenlerin hataları (tekilleştirilmiş) döner; silinenler listeden, görevlerden, Sor'dan ve
    /// Kişiler'den çıkar.
    func trashMeetings(ids: Set<String>, locked: Set<String>, now: Date) -> [String] {
        ids.sorted().reduce(into: [String]()) { (errors: inout [String], id: String) -> Void in
            if let error = trashMeeting(id: id, locked: locked, now: now) {
                errors = appendUnique(messages: errors, message: error)
            }
        }
    }

    /// Tek toplantıyı son silinenlere taşır; olmazsa kullanıcıya gösterilecek neden döner.
    private func trashMeeting(id: String, locked: Set<String>, now: Date) -> String? {
        guard let record = meetings.first(where: { $0.id == id }), !locked.contains(id) else {
            return String(localized: "Kayıttaki ya da işlenen toplantı silinemez.")
        }
        do {
            try moveMeetingToRecentlyDeleted(meetingDirectory: try sessionDirectory(id: id), recentlyDeleted: try AppPaths.recentlyDeletedDirectory(), deletedAt: now)
        } catch {
            Self.logger.error("Toplantı silinemedi, toplantı: \(id, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            return String(localized: "Toplantı silinemedi: \(userFacingMessage(error: error))")
        }
        closeSpeakerReview(meetingID: id)
        // Toplantının paylaşım bağlantıları da kaldırılır (silinen not bağlantıyla okunmaya devam etmesin).
        revokeNoteShareLinks(meetingIDs: [id])
        meetings.removeAll { $0.id == id }
        reloader.invalidate()
        // Bu toplantıdan öğrenilen ses izleri de geri alınır (Mac'te Çöp Sepeti'ne taşırken olduğu gibi).
        voices.meetingDeleted(meetingID: id)
        deletedGeneration += 1
        deletedMeetings = newestDeletedFirst(meetings: deletedMeetings.filter { $0.id != id } + [DeletedMeeting(record: record, deletedAt: now)])
        return nil
    }

    /// Silinen toplantıları geri yükler: listeye, görevlere, Sor'a ve Kişiler'e (klasörüyle) dönerler. Geri
    /// yüklenemeyenlerin hataları döner; bir hata olduysa iki liste diskten yeniden okunur (yarım kalan geri yükleme
    /// doğru listede görünsün). Geri yüklenen kayıtlar da döner (bekleyen kayıt kuyruğa döner, bkz. çağıran).
    func restoreDeleted(ids: Set<String>) -> (restored: [MeetingRecord], errors: [String]) {
        deletedGeneration += 1
        var restored: [MeetingRecord] = []
        var errors: [String] = []
        for id in ids.sorted() {
            do {
                let record: MeetingRecord = try restoreMeetingFromRecentlyDeleted(
                    id: id, recentlyDeleted: try AppPaths.recentlyDeletedDirectory(), sessions: try AppPaths.sessionsDirectory()
                )
                upsert(record: record)
                deletedMeetings.removeAll { $0.id == id }
                restored.append(record)
            } catch {
                Self.logger.error("Toplantı geri yüklenemedi, toplantı: \(id, privacy: .public), hata: \(String(describing: error), privacy: .private)")
                errors = appendUnique(messages: errors, message: String(localized: "Toplantı geri yüklenemedi: \(userFacingMessage(error: error))"))
            }
        }
        if !errors.isEmpty {
            reload()
            Task { await reloadDeletedAndWait() }
        }
        return (restored: restored, errors: errors)
    }

    /// Silinen toplantıları kalıcı olarak siler (metin, not ve ses); silinemeyenlerin hataları döner.
    func purgeDeleted(ids: Set<String>) -> [String] {
        deletedGeneration += 1
        return ids.sorted().reduce(into: [String]()) { (errors: inout [String], id: String) -> Void in
            do {
                try deleteRecentlyDeletedMeeting(id: id, recentlyDeleted: try AppPaths.recentlyDeletedDirectory())
                deletedMeetings.removeAll { $0.id == id }
            } catch {
                Self.logger.error("Toplantı kalıcı silinemedi, toplantı: \(id, privacy: .public), hata: \(String(describing: error), privacy: .private)")
                errors = appendUnique(messages: errors, message: String(localized: "Toplantı kalıcı olarak silinemedi: \(userFacingMessage(error: error))"))
            }
        }
    }

    /// Süresi dolan silinen toplantıları kalıcı siler (açılışta ve Son silinenler açılınca). Silinemeyenin nedeni
    /// sorunlarda görünür; bir sonraki denemede yeniden silinir.
    func purgeExpiredDeleted(now: Date) {
        let expired: [String] = deletedMeetingsToPurge(meetings: deletedMeetings, now: now, retentionDays: recentlyDeletedRetentionDays)
        for error in purgeDeleted(ids: Set(expired)) {
            actionProblems = appendUnique(messages: actionProblems, message: error)
        }
    }

    /// Saklama süresi (Ayarlar) dolan toplantıların sesini ve ses izlerini siler; metin ve not kalır. Silinemeyenin
    /// nedeni sorunlarda görünür, bir sonraki açılışta yeniden denenir.
    func applyRetention(now: Date) {
        // "Hiç silme": ne toplantıların ne de sahipsiz kayıtların sesi silinir.
        guard let days = effectiveAudioRetentionDays(setting: UserDefaults.standard.integer(forKey: PhoneSettingsKey.audioRetentionDays)) else {
            return
        }
        // Çalan toplantının sesi kalır.
        // Meetings recorded on another device keep their audio there (see the Mac's `applyRetention`).
        for id in audioToDelete(records: meetings.filter { $0.id != playingMeetingID && !meetingsRecordedElsewhere.contains($0.id) }, now: now, retentionDays: days) {
            do {
                let directory: URL = try sessionDirectory(id: id)
                try deleteAudioFiles(directory: directory)
                // Diskteki en güncel kayda uygulanır: Mac'te yapılan düzenlemeler bellekteki eski kopyayla ezilmesin.
                let updated: MeetingRecord = try loadMeeting(directory: directory).withAudioDeleted().with(voiceprints: nil)
                try saveMeeting(record: updated, directory: directory)
                upsert(record: updated)
            } catch {
                actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
            }
        }
        // Kayıt başlarken (toplantı kaydı yazılmadan) kapanan uygulamanın sahipsiz sesi de süre dolunca silinir.
        do {
            let deleted: [String] = try deleteOrphanedAudio(sessionsDirectory: try AppPaths.sessionsDirectory(), now: now, retentionDays: days)
            if !deleted.isEmpty {
                Self.logger.info("Toplantı kaydı olmayan ses silindi, klasör sayısı: \(deleted.count, privacy: .public)")
            }
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: userFacingMessage(error: error))
        }
    }

    /// Toplantılarda süren işler (Mac'teki `meetingJobs`): işleme kaydedicide (`PhoneRecorder.process`), not yazma,
    /// düzenleme ve çeviri denemesi burada başlar. Toplantı başına tek iş (bkz. `beginningMeetingJob`); iş sürerken toplantı
    /// kilitli.
    private(set) var meetingJobs: [String: MeetingJob] = [:]

    /// Notu yazılan, düzenlenen ya da çevirisi yenilenen toplantılar (menüde "Not yazılıyor…").
    var regeneratingIDs: Set<String> {
        noteJobMeetingIDs(jobs: meetingJobs)
    }

    /// İşlenen toplantıların şu anki adımı (ilerleme kartı).
    var processingSteps: [String: ProcessingStep] {
        AINotepadCore.processingSteps(jobs: meetingJobs)
    }

    /// Toplantıya iş başlatır (kilitler); toplantıda başka iş sürüyorsa başlatmaz, loglar ve false döner (iki iş aynı
    /// toplantıyı birbirinin üstüne yazmasın; biri bitince öbürünün kilidi de kalkardı).
    func beginMeetingJob(meetingID: String, job: MeetingJob) -> Bool {
        guard let next = beginningMeetingJob(jobs: meetingJobs, meetingID: meetingID, job: job) else {
            Self.logger.warning("Toplantıda başka iş sürüyor, yeni iş başlatılmadı, toplantı: \(meetingID, privacy: .public), iş: \(String(describing: job), privacy: .public), süren: \(String(describing: self.meetingJobs[meetingID]), privacy: .public)")
            return false
        }
        meetingJobs = next
        return true
    }

    /// İşlemenin yeni adımı (yalnızca toplantıda işleme sürüyorsa yazılır).
    func advanceProcessing(meetingID: String, step: ProcessingStep) {
        meetingJobs = advancingMeetingJob(jobs: meetingJobs, meetingID: meetingID, step: step)
    }

    /// Toplantının işi bitti: kilit kalkar.
    func endMeetingJob(meetingID: String) {
        meetingJobs = endingMeetingJob(jobs: meetingJobs, meetingID: meetingID)
    }

    /// Mac ile eşitlemeyle başka cihazdan gelen toplantılar (bkz. `HostedSyncCenter`): sesleri kaydedildiği cihazda
    /// kalır, burada oynatılmaz, silinmez ve yeniden işlenmez.
    var meetingsRecordedElsewhere: Set<String> = []

    /// Notu yeniden yazar (Mac'teki "Notu yenile"): başarısız ya da yarım kalan toplantı da iPhone'dan düzelir.
    func regenerateNote(meetingID: String) async {
        guard let record = rewritableRecord(meetingID: meetingID) else {
            return
        }
        await rewriteNote(record: record, reason: String(localized: "Not yenilendi"))
    }

    /// Notu başka bir şablonla yeniden yazar (Mac'teki "Şablonla yeniden yaz"); şablon toplantıda saklanır.
    func regenerateNote(meetingID: String, template: NoteTemplate) async {
        guard let record = rewritableRecord(meetingID: meetingID) else {
            return
        }
        await rewriteNote(record: record.with(template: template), reason: String(localized: "Şablonla yeniden yazıldı"))
    }

    /// Notu yeniden yazılabilecek toplantı: kayıtta, işlenen ya da notu zaten yazılan toplantı değil.
    private func rewritableRecord(meetingID: String) -> MeetingRecord? {
        meetings.first { $0.id == meetingID && $0.status != .recording && $0.status != .processing && meetingJobs[meetingID] == nil }
    }

    /// Notu verilen kayıtla (şablon, adlar) yeniden yazar; eski not `reason` ile geçmişe girer. Yeni not diskteki güncel
    /// kayda uygulanır (Mac'te bu arada yapılan düzenlemeler korunur); olmazsa neden sorunlarda görünür.
    private func rewriteNote(record: MeetingRecord, reason: String) async {
        let meetingID: String = record.id
        guard beginMeetingJob(meetingID: meetingID, job: .rewritingNote) else {
            return
        }
        defer { endMeetingJob(meetingID: meetingID) }
        // Kabul edilen konuşmacı önerileri artık notta; bekleyen öneri yoksa inceleme kartı kapanır.
        speakerReviews[meetingID] = speakerReviewAfterNoteRewrite(state: speakerReviews[meetingID])
        do {
            // On the free plan a note is written with the meeting's note grant, not as an account call.
            let provision: NoteProvision = hostedFreeAllowanceIfFree(account: .shared) == nil
                ? .provider(try phoneRecordedMeetingLLMProvider(recordID: meetingID))
                : await hostedRewriteNoteProvision(record: record)
            let directory: URL = try sessionDirectory(id: meetingID)
            let noteStartedAt: ContinuousClock.Instant = .now
            let result: MeetingRecord = await AINotepadCore.regenerateNote(
                record: record, directory: directory, provision: provision, userName: userName, profile: userProfile, language: phoneNoteLanguage(), screens: phoneScreenNotesPlan()
            )
            recordNoteOutcome(result: result, writingStartedAt: noteStartedAt)
            // Not yazılırken Mac'te değişmiş olabilir: yeni not diskteki güncel kayda uygulanır, işaretler oradan taşınır.
            let fresh: MeetingRecord = try loadMeeting(directory: directory)
            let merged: MeetingRecord = applyingRegeneratedNote(result: result, original: record, fresh: fresh)
            // Seçilen şablon toplantıda kalır (bir sonraki "Notu yenile" de onu kullanır).
            let templated: MeetingRecord = record.template.map { merged.with(template: $0) } ?? merged
            // Eski not geçmişe girer (⋯ › Önceki sürümler).
            let versioned: MeetingRecord = withNoteVersion(updated: templated, previous: fresh, reason: reason, savedAt: Date())
            try saveMeeting(record: versioned, directory: directory)
            upsert(record: versioned)
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Not yenilenemedi: \(userFacingMessage(error: error))"))
        }
    }

    /// Transkriptte "Çeviri alınamadı · Tekrar dene" (Mac'teki gibi): toplantı sonu çevirisi yapılamayan parçalar hesaptan
    /// yeniden çevrilir. Çeviri sürerken toplantı kilitlidir; sonuç diskteki güncel kayda uygulanır (bu arada transkript
    /// değiştiyse uygulanmaz). Yine çevrilemeyen parçalar "Tekrar dene"de kalır.
    func retryTranscriptTranslations(meetingID: String) async {
        guard let record = rewritableRecord(meetingID: meetingID), !(record.failedTranslationKeys ?? []).isEmpty else {
            return
        }
        guard beginMeetingJob(meetingID: meetingID, job: .retryingTranslations) else {
            return
        }
        defer { endMeetingJob(meetingID: meetingID) }
        do {
            let llm: LLMProvider = try phoneAccountLLMProvider()
            let directory: URL = try sessionDirectory(id: meetingID)
            let translated: MeetingRecord = await retryingFailedTranscriptTranslations(
                record: record, llm: llm, language: phoneNoteLanguage(), userName: userName
            )
            let updated: MeetingRecord = withTranscriptTranslations(from: translated, onto: try loadMeeting(directory: directory))
            try saveMeeting(record: updated, directory: directory)
            upsert(record: updated)
        } catch {
            Self.logger.error("Transkript çevirisi yenilenemedi, toplantı: \(meetingID, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Çeviri: \(userFacingMessage(error: error))"))
        }
    }

    /// Notu verilen dile çevirir ve toplantıda saklar (Mac'teki notun dil menüsü; sunucuda `shared_note_translation`).
    /// Tam bir çevirisi zaten saklıysa (`sharedNoteVersion`) bir şey yapmaz; not değişince saklı çeviriler silinir.
    /// Çeviri sürerken not yeniden yazıldıysa eski notun çevirisi saklanmaz (sayfa yeni not için yeniden ister).
    /// Çevrilemezse ya da saklanamazsa hata fırlar (sayfa nedeni ve "Yeniden dene"yi gösterir).
    func translateNote(meetingID: String, language: ShareLanguage) async throws {
        guard let record = meetings.first(where: { $0.id == meetingID }), let note = record.note else {
            throw StorageError.writeFailed(path: meetingID, reason: "toplantı ya da not yok")
        }
        if sharedNoteVersion(record: record, language: language) != nil {
            return
        }
        let provider: LLMProvider = try phoneAccountLLMProvider()
        let shared: MeetingNote = try await requestStructured(
            provider: provider, request: sharedNoteRequest(note: note, language: language, userName: userName)
        ) { (text: String) throws -> MeetingNote in
            try parseSharedNote(text: text, original: note).with(language: language)
        }
        guard let current = meetings.first(where: { $0.id == meetingID }), current.note == note else {
            Self.logger.info("Çeviri saklanmadı: not bu arada değişti, toplantı: \(meetingID, privacy: .public)")
            return
        }
        try updateMeeting(meetingID: meetingID) { (fresh: MeetingRecord) -> MeetingRecord in
            fresh.note == note ? fresh.with(sharedNotes: (fresh.sharedNotes ?? [:]).merging([language.rawValue: shared]) { $1 }) : fresh
        }
    }

    // MARK: Konuşmacı incelemesi

    /// Toplantı sayfasındaki "Gözden geçir" kartları (toplantı kimliğiyle; Mac'teki `speakerReviews`).
    private(set) var speakerReviews: [String: SpeakerReviewState] = [:]
    @ObservationIgnored private var speakerReviewTasks: [String: Task<Void, Never>] = [:]

    /// Akıllı model transkriptin tamamını okuyup ad, birleştirme ve şüpheli an önerir (sunucuda `speaker_review`);
    /// öneriler kartta tek tek kabul ya da reddedilir (yanlış bir öneri sessizce notu bozmasın diye otomatik uygulanmaz).
    /// Kayıttaki, işlenen ya da notu yazılan toplantıda ya da numaralı konuşmacı yoksa yapılmaz.
    func reviewSpeakers(meetingID: String) {
        guard let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording, record.status != .processing,
              meetingJobs[meetingID] == nil else {
            return
        }
        let segments: [StoredSegment] = meetingSegments(record: record)
        guard let request = speakerReviewRequest(
            segments: segments, speakerNames: record.speakerNames, userName: userName, attendees: record.attendees ?? [], language: phoneNoteLanguage()
        ) else {
            return
        }
        let persons: Set<Int> = Set(segments.compactMap(\.person))
        let names: [Int: String] = record.speakerNames
        speakerReviewTasks[meetingID]?.cancel()
        speakerReviews[meetingID] = .loading
        speakerReviewTasks[meetingID] = Task { [weak self] in
            let state: SpeakerReviewState
            do {
                let provider: LLMProvider = try phoneAccountLLMProvider()
                let review: SpeakerReview = try await requestStructured(provider: provider, request: request) { (text: String) throws -> SpeakerReview in
                    try parseSpeakerReview(text: text, persons: persons, speakerNames: names)
                }
                state = .ready(review: review, applied: 0)
            } catch {
                // Hata gövdesi toplantı metni içerebilir: yalnızca özel (private) loglanır.
                Self.logger.error("Konuşmacı incelemesi başarısız, toplantı: \(meetingID, privacy: .public), hata: \(String(describing: error), privacy: .private)")
                state = .failed(userFacingMessage(error: error))
            }
            // Kart kapatıldıysa ya da yeni inceleme başladıysa sonuç yazılmaz.
            guard let self, !Task.isCancelled else {
                return
            }
            self.speakerReviews[meetingID] = state
            self.speakerReviewTasks[meetingID] = nil
        }
    }

    /// Kartı kapatır ve süren incelemeyi iptal eder.
    func closeSpeakerReview(meetingID: String) {
        speakerReviewTasks[meetingID]?.cancel()
        speakerReviewTasks[meetingID] = nil
        speakerReviews[meetingID] = nil
    }

    /// Ad önerisini uygular (ad her yerde hemen görünür: transkript, not, görevler). Bu arada elle birleştirilen kişiye
    /// ad verilmez, öneri yalnızca düşer. Ad saklanamazsa öneri kartta kalır, neden sorunlarda görünür.
    func acceptNameSuggestion(meetingID: String, suggestion: SpeakerNameSuggestion) {
        guard case .ready(let review, let applied) = speakerReviews[meetingID] else {
            return
        }
        guard currentPersons(meetingID: meetingID).contains(suggestion.person) else {
            speakerReviews[meetingID] = .ready(review: review.removingName(person: suggestion.person), applied: applied)
            return
        }
        do {
            try renameSpeakers(meetingID: meetingID, names: [suggestion.person: suggestion.name])
            speakerReviews[meetingID] = .ready(review: review.removingName(person: suggestion.person), applied: applied + 1)
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Ad kaydedilemedi: \(userFacingMessage(error: error))"))
        }
    }

    func dismissNameSuggestion(meetingID: String, suggestion: SpeakerNameSuggestion) {
        guard case .ready(let review, let applied) = speakerReviews[meetingID] else {
            return
        }
        speakerReviews[meetingID] = .ready(review: review.removingName(person: suggestion.person), applied: applied)
    }

    /// Birleştirme önerisini uygular; kalan öneriler yeni numaralara taşınır. Birleştirilemezse öneri kartta kalır, neden
    /// sorunlarda görünür.
    func acceptMergeSuggestion(meetingID: String, suggestion: SpeakerMergeSuggestion) {
        guard case .ready(let review, let applied) = speakerReviews[meetingID] else {
            return
        }
        guard currentPersons(meetingID: meetingID).isSuperset(of: [suggestion.from, suggestion.into]) else {
            speakerReviews[meetingID] = .ready(review: review.removingMerge(from: suggestion.from, into: suggestion.into), applied: applied)
            return
        }
        do {
            try mergeSpeakers(meetingID: meetingID, from: suggestion.from, into: suggestion.into)
            speakerReviews[meetingID] = .ready(review: review.afterMerge(from: suggestion.from, into: suggestion.into), applied: applied + 1)
        } catch {
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Konuşmacılar birleştirilemedi: \(userFacingMessage(error: error))"))
        }
    }

    func dismissMergeSuggestion(meetingID: String, suggestion: SpeakerMergeSuggestion) {
        guard case .ready(let review, let applied) = speakerReviews[meetingID] else {
            return
        }
        speakerReviews[meetingID] = .ready(review: review.removingMerge(from: suggestion.from, into: suggestion.into), applied: applied)
    }

    /// Toplantının şu anki kişi numaraları (gösterilen bölümlerden).
    private func currentPersons(meetingID: String) -> Set<Int> {
        guard let record = meetings.first(where: { $0.id == meetingID }) else {
            return []
        }
        return Set(meetingSegments(record: record).compactMap(\.person))
    }

    /// İki konuşmacıyı birleştirir (Mac'teki "… ile birleştir"; son geçiş aynı kişiyi ikiye böldüyse): `from`un tüm
    /// bölümleri `into`ya geçer.
    func mergeSpeakers(meetingID: String, from: Int, into: Int) throws {
        try updateMeeting(meetingID: meetingID) { (record: MeetingRecord) -> MeetingRecord in mergingPersons(record: record, from: from, into: into) }
    }

    /// Toplantının yalnız sesini (ve ses izlerini) siler; metin ve not kalır (Mac'teki "Sesi sil").
    func deleteAudio(meetingID: String) throws {
        guard meetingID != playingMeetingID, let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording,
              record.status != .processing, record.status != .queued, meetingJobs[meetingID] == nil else {
            throw StorageError.deleteFailed(path: meetingID, reason: "çalıyor, kayıtta, işleniyor ya da işlenmeyi bekliyor")
        }
        let directory: URL = try sessionDirectory(id: meetingID)
        try deleteAudioFiles(directory: directory)
        let updated: MeetingRecord = try loadMeeting(directory: directory).withAudioDeleted().with(voiceprints: nil)
        try saveMeeting(record: updated, directory: directory)
        upsert(record: updated)
    }

    /// Notu kullanıcının isteğine göre düzenler (Mac'teki "Notu değiştir": "özeti kısalt", "görevlere tarih ekle").
    /// Düzenlenirken toplantı kilitlidir; eski not geçmişe girer (⋯ › Önceki sürümler ile geri alınır). Düzenlenen not
    /// diskteki güncel kayda uygulanır (Mac'te bu arada yapılan düzenlemeler korunur). Olmazsa not değişmez ve neden
    /// sorunlarda görünür.
    func editNote(meetingID: String, instruction: String) async {
        let trimmed: String = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let record = meetings.first(where: { $0.id == meetingID }), record.note != nil,
              record.status != .recording, record.status != .processing, meetingJobs[meetingID] == nil else {
            return
        }
        guard beginMeetingJob(meetingID: meetingID, job: .editingNote) else {
            return
        }
        defer { endMeetingJob(meetingID: meetingID) }
        do {
            let llm: LLMProvider = try phoneAccountLLMProvider()
            let directory: URL = try sessionDirectory(id: meetingID)
            let edited: MeetingRecord = try await editMeetingNote(record: record, instruction: trimmed, llm: llm, userName: userName, profile: userProfile)
            guard let note = edited.note else {
                throw LLMError.empty
            }
            // Not düzenlenirken Mac'te değişmiş olabilir (başlık, adlar, görev işaretleri): yeni not diskteki güncel kayda
            // uygulanır, işaretler oradan taşınır; diskteki not geçmişe girer.
            let fresh: MeetingRecord = try loadMeeting(directory: directory)
            let versioned: MeetingRecord = withNoteVersion(
                updated: withCarriedTaskMarks(old: fresh, new: fresh.with(note: note)), previous: fresh,
                reason: String(localized: "Düzenlendi: \(trimmed)"), savedAt: Date()
            )
            try saveMeeting(record: versioned, directory: directory)
            upsert(record: versioned)
        } catch {
            Self.logger.error("Not düzenlenemedi, toplantı: \(meetingID, privacy: .public), hata: \(String(describing: error), privacy: .private)")
            actionProblems = appendUnique(messages: actionProblems, message: String(localized: "Not düzenlenemedi: \(userFacingMessage(error: error))"))
        }
    }

    /// Toplantının notundan `language` dilinde takip e-postası taslağı yazar (Mac'teki "Takip e-postası yaz"); toplantı
    /// değişmez, taslak saklanmaz. Çağrı not düzenleme gibi hesaptan gider (hakkı yoksa `phoneAccountLLMProvider` durur);
    /// not yoksa `LLMError.empty`.
    func draftFollowUpEmail(meetingID: String, language: ShareLanguage) async throws -> FollowUpEmailDraft {
        guard let record = meetings.first(where: { $0.id == meetingID }) else {
            throw StorageError.writeFailed(path: meetingID, reason: "toplantı yok")
        }
        let llm: LLMProvider = try phoneAccountLLMProvider()
        return try await AINotepadCore.draftFollowUpEmail(record: record, userName: userName, profile: userProfile, language: language, timeZone: TimeZone.current, llm: llm)
    }

    /// Takip e-postasının alıcıları: toplantı bir takvim etkinliğine bağlıysa katılımcıların e-posta adresleri (takvim
    /// izni varsa), değilse boş.
    func followUpRecipients(meetingID: String) -> [String] {
        guard let eventID = meetings.first(where: { $0.id == meetingID })?.calendarEventID else {
            return []
        }
        return eventKit.attendeeEmails(calendarEventID: eventID)
    }

    /// Notun önceki sürümünü geri yükler (`index`: geçmişte yeniden eskiye sıra); şimdiki not geçmişe girer. Kayıttaki,
    /// işlenen ya da notu yazılan toplantıda yapılmaz. Seçilen sürüm diskteki güncel kayıtta aranır ve ona uygulanır
    /// (Mac'te iCloud'la gelmiş düzenlemeler ezilmesin); geçmiş bu arada değiştiyse sıra numarası değil sürümün kendisi
    /// geri yüklenir, artık yoksa `versionNotFound`.
    func restoreNoteVersion(meetingID: String, index: Int) throws {
        guard let record = meetings.first(where: { $0.id == meetingID }), record.status != .recording, record.status != .processing,
              meetingJobs[meetingID] == nil else {
            throw StorageError.writeFailed(path: meetingID, reason: "kayıtta ya da işleniyor")
        }
        let shown: [NoteVersion] = record.noteHistory ?? []
        guard shown.indices.contains(index) else {
            throw NoteHistoryError.versionNotFound(index: index, count: shown.count)
        }
        let directory: URL = try sessionDirectory(id: meetingID)
        let fresh: MeetingRecord = try loadMeeting(directory: directory)
        let freshHistory: [NoteVersion] = fresh.noteHistory ?? []
        guard let freshIndex = freshHistory.firstIndex(of: shown[index]) else {
            throw NoteHistoryError.versionNotFound(index: index, count: freshHistory.count)
        }
        let restored: MeetingRecord = try restoringNoteVersion(
            record: fresh, index: freshIndex, reason: String(localized: "Önceki sürüm geri yüklendi"), savedAt: Date()
        )
        try saveMeeting(record: restored, directory: directory)
        upsert(record: restored)
    }

    /// Toplantının klasörü (klasör adı toplantı kimliğidir).
    func sessionDirectory(id: String) throws -> URL {
        try AppPaths.meetingDirectory(id: id, location: .local)
    }

    /// Toplantının ses kayıtları ("Diğerleri" önce); ses silindiyse ya da hiç yoksa boş.
    func audioURLs(record: MeetingRecord) throws -> [URL] {
        guard !record.audioDeleted else {
            return []
        }
        let directory: URL = try sessionDirectory(id: record.id)
        return [Speaker.others, Speaker.me].compactMap { meetingAudioURL(directory: directory, speaker: $0) }
    }
}

/// Yeniden yazılan notu (`result`, bellekteki `original`'dan üretildi) diskteki güncel kayda (`fresh`) uygular: Mac'te bu
/// arada yapılan düzenlemeler (ad, başlık, görev işaretleri) korunur, işaretler yeni görevlere taşınır. Not bu yenilemede
/// değişmediyse (ör. LLM hatası) diskteki not olduğu gibi kalır, yalnızca durum ve hata yazılır. Saf fonksiyondur.
func applyingRegeneratedNote(result: MeetingRecord, original: MeetingRecord, fresh: MeetingRecord) -> MeetingRecord {
    let withStatus: MeetingRecord = fresh.with(status: result.status, failureMessage: result.failureMessage)
    guard let note = result.note, note != original.note else {
        return withStatus
    }
    return withCarriedTaskMarks(old: fresh, new: withStatus.with(note: note))
}

/// Sayfa tam ekran Sor mu (Sor'un kökü ya da sohbeti): sol üstte geri yerine kendi "Kapat" düğmesi vardır. Saf fonksiyondur.
func isFullScreenAsk(route: PhoneRoute) -> Bool {
    switch route {
    case .ask, .askConversation:
        true
    default:
        false
    }
}
