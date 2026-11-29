import AINotepadUI
import KeyboardCore
import SwiftUI

/// Settings › Keyboard › Voice typing: why the keyboard opens Gistsmith for voice typing instead of dictating by itself
/// (`KeyboardInPlaceBlocker`, from the keyboard's report), and the fix: a deep link to Settings, or the model download.
struct PhoneKeyboardInPlaceBlockerRow: View {
    let blocker: KeyboardInPlaceBlocker
    let host: PhoneKeyboardHost

    var body: some View {
        if let message = Self.message(blocker: blocker) {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(message)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .appFont(size: 14, weight: .regular)
                .foregroundStyle(Theme.muted)
                fix
            }
        }
    }

    @ViewBuilder
    private var fix: some View {
        switch blocker {
        case .fullAccessOff, .microphonePermissionMissing:
            // Gistsmith's page in Settings: Keyboards (Allow Full Access) and Microphone are both on it.
            Button("Ayarları aç", systemImage: "gearshape") {
                openPhoneSettings(urlString: UIApplication.openSettingsURLString)
            }
        case .languageModelMissing:
            if #available(iOS 26, *) {
                Button("Modeli indir", systemImage: "arrow.down.circle") {
                    Task { await host.prepareDictation() }
                }
            }
        case .notEnoughMemory, .systemTooOld:
            EmptyView()
        }
    }

    /// The sentence for a blocker; nil for `systemTooOld` (voice typing is not offered there at all).
    private static func message(blocker: KeyboardInPlaceBlocker) -> LocalizedStringKey? {
        switch blocker {
        case .fullAccessOff:
            "Tam Erişim kapalı: klavye Gistsmith'e ulaşamıyor, bu yüzden sesle yazmak için uygulamayı açıyor. Ayarlar › Klavyeler'de Tam Erişim'e izin ver."
        case .microphonePermissionMissing:
            "Gistsmith'in mikrofon izni yok: klavye uygulamayı açmadan dinleyemiyor, sesle yazmak için uygulamayı açıyor."
        case .languageModelMissing:
            "Bu dilin cihaz içi dikte modeli yüklü değil: klavye sesle yazmak için uygulamayı açıyor. Model inince uygulamayı açmadan dinler."
        case .notEnoughMemory:
            "Klavyeye ayrılan bellek şu an dar: sesle yazmak için uygulamayı açıyor. Başka uygulamaları kapatınca düzelebilir."
        case .systemTooOld:
            nil
        }
    }
}
