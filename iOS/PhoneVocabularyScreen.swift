import AINotepadCore
import AINotepadUI
import KeyboardCore
import SwiftUI
import UniformTypeIdentifiers
import os

private let vocabularyLogger: Logger = Logger(subsystem: "com.senoldogan.AINotepad", category: "Vocabulary")

/// Ayarlar › Tanıma sözlüğü: kendi terimlerin (ad ve terimler; satır başına bir tane) ve sesle yazmanın kelime
/// değiştirmeleri ("jet hub" → "GitHub"). Hepsi hesabın tek sözlük metninde durur (`PhoneStore.vocabulary`): değiştirmeler
/// `duyulan => yazılan` satırlarıdır, eski terim listesi olduğu gibi kalır. Değiştirmeler düz metin dosyası olarak
/// dışa ve içe aktarılır (satır başına bir tane, aynı biçim).
struct PhoneVocabularyScreen: View {
    let store: PhoneStore
    @State private var termsText: String = ""
    @State private var replacements: [KeyboardWordReplacement] = []
    @State private var draft: ReplacementDraft?
    @State private var isExporting: Bool = false
    @State private var isImporting: Bool = false
    @State private var notice: String?
    /// Sayfa açılışında metin yüklenmeden kaydedilmesin (boş metin sözlüğü silerdi).
    @State private var isLoaded: Bool = false
    /// The terms as loaded, until the first edit: setting them on appear must not rewrite the saved text.
    @State private var loadedTerms: String?

    var body: some View {
        PhoneGroupedList {
            Section {
                TextEditor(text: $termsText)
                    .appFont(size: 16, weight: .regular)
                    .autocorrectionDisabled()
                    .frame(minHeight: 110)
            } header: {
                PhoneSecondaryText {
                    Text("Terimler")
                }
            } footer: {
                PhoneSecondaryText {
                    Text("Doğru yazılması gereken adlar ve terimler; satır başına bir tane, en fazla 30.")
                }
            }
            Section {
                ForEach(replacements, id: \.heard) { (replacement: KeyboardWordReplacement) in
                    Button {
                        draft = ReplacementDraft(original: replacement, heard: replacement.heard, written: replacement.written)
                    } label: {
                        HStack(spacing: 8) {
                            Text(verbatim: replacement.heard)
                                .foregroundStyle(Theme.muted)
                            Image(systemName: "arrow.right")
                                .imageScale(.small)
                                .foregroundStyle(Theme.muted)
                                .accessibilityHidden(true)
                            Text(verbatim: replacement.written)
                                .foregroundStyle(Theme.ink)
                        }
                    }
                }
                .onDelete { (offsets: IndexSet) in
                    var next: [KeyboardWordReplacement] = replacements
                    next.remove(atOffsets: offsets)
                    replacements = next
                    save()
                }
                Button("Değiştirme ekle", systemImage: "plus") {
                    draft = ReplacementDraft(original: nil, heard: "", written: "")
                }
                Button("Değiştirmeleri dışa aktar", systemImage: "square.and.arrow.up") {
                    isExporting = true
                }
                .disabled(replacements.isEmpty)
                Button("Değiştirmeleri içe aktar", systemImage: "square.and.arrow.down") {
                    isImporting = true
                }
            } header: {
                PhoneSecondaryText {
                    Text("Kelime değiştirme")
                }
            } footer: {
                PhoneSecondaryText {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sesle yazma duyduğu kelimeleri senin seçtiğin gibi yazar, ör. “jet hub” yerine “GitHub”. Büyük küçük harf ve aksan fark etmez.")
                        Text("Metin dosyası: satır başına bir tane, “duyulan => yazılan”.")
                        if let notice {
                            Text(verbatim: notice)
                                .foregroundStyle(Theme.ink)
                        }
                    }
                }
            }
        }
        .navigationTitle("Tanıma sözlüğü")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let parts: KeyboardVocabularyParts = keyboardVocabularyParts(text: store.vocabulary)
            loadedTerms = parts.termsText
            termsText = parts.termsText
            replacements = parts.replacements
            isLoaded = true
        }
        .onChange(of: termsText) {
            if let initial = loadedTerms {
                guard termsText != initial else {
                    return
                }
                loadedTerms = nil
            }
            save()
        }
        .sheet(item: $draft) { (value: ReplacementDraft) in
            PhoneReplacementEditor(draft: value) { (saved: ReplacementDraft) -> Void in
                commit(draft: saved)
            }
        }
        .fileExporter(
            isPresented: $isExporting, document: PhoneReplacementsDocument(text: keyboardReplacementsExport(replacements: replacements)),
            contentType: .plainText, defaultFilename: "gistsmith-replacements"
        ) { (result: Result<URL, any Error>) in
            if case .failure(let error) = result {
                vocabularyLogger.error("Replacements export failed, error: \(String(describing: error), privacy: .public)")
                notice = String(localized: "Dosya yazılamadı.")
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.plainText]) { (result: Result<URL, any Error>) in
            importFile(result: result)
        }
    }

    private func save() {
        guard isLoaded else {
            return
        }
        store.setVocabulary(text: keyboardVocabularyText(termsText: termsText, replacements: replacements))
    }

    /// Adds the edited pair, or replaces the one it was opened from; a pair with the same heard words as another replaces it.
    private func commit(draft: ReplacementDraft) {
        guard let replacement = keyboardWordReplacement(heard: draft.heard, written: draft.written) else {
            return
        }
        let kept: [KeyboardWordReplacement] = replacements.filter { $0 != draft.original }
        replacements = keyboardReplacementsMerged(existing: kept, adding: [replacement])
        save()
    }

    private func importFile(result: Result<URL, any Error>) {
        do {
            let url: URL = try result.get()
            let hasAccess: Bool = url.startAccessingSecurityScopedResource()
            defer {
                if hasAccess {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let imported: KeyboardReplacementsImport = keyboardReplacementsImport(text: try String(contentsOf: url, encoding: .utf8))
            let before: Int = replacements.count
            replacements = keyboardReplacementsMerged(existing: replacements, adding: imported.replacements)
            save()
            notice = String(localized: "Eklenen değiştirme: \(imported.replacements.count). Okunamayan satır: \(imported.skippedLines).")
            vocabularyLogger.info("Replacements imported, added: \(imported.replacements.count, privacy: .public), before: \(before, privacy: .public), skipped: \(imported.skippedLines, privacy: .public)")
        } catch {
            vocabularyLogger.error("Replacements import failed, error: \(String(describing: error), privacy: .public)")
            notice = String(localized: "Dosya okunamadı.")
        }
    }
}

/// A replacement being added (`original` nil) or edited.
private struct ReplacementDraft: Identifiable {
    let id: UUID = UUID()
    let original: KeyboardWordReplacement?
    var heard: String
    var written: String
}

/// The sheet that adds or edits one pair.
private struct PhoneReplacementEditor: View {
    @State var draft: ReplacementDraft
    let onSave: @MainActor (ReplacementDraft) -> Void
    @Environment(\.dismiss) private var dismiss: DismissAction

    var body: some View {
        NavigationStack {
            PhoneGroupedList {
                Section {
                    TextField("Duyulan", text: $draft.heard, prompt: Text(verbatim: "jet hub").foregroundStyle(Theme.muted))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Yazılacak", text: $draft.written, prompt: Text(verbatim: "GitHub").foregroundStyle(Theme.muted))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("Kelime değiştirme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        onSave(draft)
                        dismiss()
                    }
                    .disabled(keyboardWordReplacement(heard: draft.heard, written: draft.written) == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// The export and import file: plain text, one `heard => written` per line.
private struct PhoneReplacementsDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
