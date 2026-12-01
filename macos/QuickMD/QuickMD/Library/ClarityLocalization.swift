import Combine
import Foundation
import SwiftUI

// MARK: - App Language

/// Supported UI languages for ClarityPad, switchable live from Settings → General.
enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case english = "en"
    case turkish = "tr"
    case german = "de"

    var id: String { rawValue }

    /// Native display name shown in the language picker.
    var displayName: String {
        switch self {
        case .english: return "English"
        case .turkish: return "Türkçe"
        case .german: return "Deutsch"
        }
    }

    /// Locale matching the selected app language for number and date formatting.
    var locale: Locale {
        Locale(identifier: rawValue)
    }
}

// MARK: - Live Localization Store

/// Observable localization manager backed by `UserDefaults` (`"ClarityPad.appLanguage"`).
/// Views observe `ClarityL10n.shared` via `@ObservedObject` so switching languages in
/// Settings updates the entire interface immediately without restarting ClarityPad.
final class ClarityL10n: ObservableObject {

    static let defaultsKey = "ClarityPad.appLanguage"
    static let shared = ClarityL10n()

    private let defaults: UserDefaults

    @Published var language: AppLanguage {
        didSet {
            guard oldValue != language else { return }
            defaults.set(language.rawValue, forKey: Self.defaultsKey)
        }
    }

    /// Updates `language` only when it differs from the current selection, avoiding
    /// redundant `objectWillChange` notifications.
    func setLanguage(_ newLanguage: AppLanguage) {
        guard language != newLanguage else { return }
        language = newLanguage
    }

    /// Initializes a localization instance backed by the provided `UserDefaults` store.
    /// Defaults to `.english` when no valid language preference is stored.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.defaultsKey),
           let resolved = AppLanguage(rawValue: raw) {
            self.language = resolved
        } else {
            self.language = .english
        }
    }

    // MARK: - Typed Key Lookup

    /// All static interface strings across Settings, Library workspace, Stage, and menus.
    enum Key: String, CaseIterable, Sendable {
        // Settings Tabs & Language
        case settingsGeneral
        case settingsFonts
        case language
        case appLanguage
        case languageFooter

        // Settings → Local Library
        case localLibrary
        case libraryFolder
        case chooseFolder
        case importFolder
        case reload
        case revealInFinder
        case importPrompt

        // Settings → Reader & Math
        case readerAndMath
        case syncScrollInSplitView
        case smartAIMathRepair
        case displayMathAlignment
        case alignCenter
        case alignLeft

        // Settings → Selection
        case selection
        case copySelectedTextAutomatically
        case selectionFooter

        // Settings → Windows
        case windows
        case openDocumentsInSeparateWindows
        case windowsFooter

        // Settings → Contents Sidebar
        case contentsSidebar
        case show
        case contentsSidebarFooter

        // Settings → Fonts
        case fontSizeSection
        case defaultZoom
        case defaultZoomFooter
        case bodyFont
        case codeFont
        case systemFontSanFrancisco
        case systemFontSFMono
        case bodyFontPreviewSample
        case codeFontFooter

        // Sidebar / Folders Column
        case allNotes
        case foldersHeader
        case newFolder
        case newFolderShortcutHelp
        case folderNamePlaceholder
        case hideSidebarHelp
        case showSidebar
        case showSidebarShortcutHelp
        case toggleSidebar
        case hideNotesList
        case hideNotesListShortcutHelp
        case deleteFolder
        case deleteFolderTooltip
        case rename

        // Notes Column & Cards
        case searchNotesPlaceholder
        case clearSearch
        case noNotesInFolder
        case noMatchingNotes
        case noteTitlePlaceholder
        case importMd
        case importMdFilesShortcutHelp
        case newNote
        case newNoteShortcutHelp
        case moveToFolder
        case newFolderNamePlaceholder
        case create
        case cancel
        case moveUp
        case moveDown
        case deleteNote
        case unlinkFromLibrary
        case untitled
        case emptyNoteSnippet

        // Stage / View Mode / Search / Outline
        case reader
        case split
        case editor
        case viewMode
        case viewModeHelp
        case find
        case findShortcutHelp
        case findInNotePlaceholder
        case findInDocumentAccessibility
        case previousMatch
        case nextMatch
        case closeSearch
        case closeSearchHelp
        case contents
        case toggleOutline
        case contentsOutlineHelp
        case allHeadings
        case showAllHeadings
        case showHeadings
        case copySection
        case saving
        case emptyNote
        case openEditor
        case noNoteSelected
        case top

        // Empty State & Library Actions / Banners
        case emptyStateTagline
        case addContent
        case chooseLocalFolder
        case undo
        case reloadedLocalLibrary
        case noSupportedMarkdownFiles
        case exportAsLaTeXTitle
        case useFolderPrompt
        case chooseLibraryFolderMessage

        // Date Groups
        case today
        case yesterday
        case previous7Days
        case older

        // Command Palette
        case commandPalettePlaceholder
        case commandPaletteEsc
        case commandPaletteNoResults
        case sectionCommands
        case sectionLatexSnippets
        case sectionOutline
        case sectionNotes
        case cmdNewNoteSubtitle
        case cmdNewFolderSubtitle
        case cmdImportMarkdownTitle
        case cmdImportMarkdownSubtitle
        case cmdSwitchReaderTitle
        case cmdSwitchReaderSubtitle
        case cmdSwitchSplitTitle
        case cmdSwitchSplitSubtitle
        case cmdSwitchEditorTitle
        case cmdSwitchEditorSubtitle
        case cmdToggleSidebarTitle
        case cmdToggleSidebarSubtitle
        case cmdToggleOutlineTitle
        case cmdToggleOutlineSubtitle
        case cmdDisableSyncScroll
        case cmdEnableSyncScroll
        case cmdSyncScrollSubtitle
        case cmdEnableSmartAI
        case cmdSwitchStrictMarkdown
        case cmdSmartAISubtitle
        case cmdChooseLibraryFolder
        case cmdExportPDF
        case cmdExportPDFSubtitle
        case cmdExportLaTeX
        case cmdExportLaTeXSubtitle
        case cmdCopyCleanMarkdown
        case cmdCopyCleanMarkdownSubtitle
        case tplAlignedEquations
        case tplPiecewiseCases
        case tplMatrix2x2
        case tplThinkCard
        case tplThinkCardSubtitle
        case tplMarkdownTable
        case tplMarkdownTableSubtitle

        // App Menu Bar & Chrome
        case menuCommandPalette
        case menuClose
        case menuHelp
        case menuOpenFolder
        case menuOpenPrompt
        case menuBigger
        case menuSmaller
        case menuActualSize
        case menuReadingMode
        case menuExitReadingMode
        case menuTableOfContents
        case menuRecentDocuments
        case menuEditSource
        case menuDoneEditing
        case menuEditorOnly
        case menuEditSideBySide
        case menuSave
        case menuDiscardChanges
        case menuCopyMarkdown
        case menuImportMarkdown
        case menuClarityPadLibrary
        case menuToggleLibrarySidebar
        case menuFind
        case menuCheckForUpdates
        case menuUpdateCheckFailed
        case alertOK
        case resetZoom
        case copySource
        case reloadFromDiskHelp
    }

    private struct Translations {
        let en: String
        let tr: String
        let de: String

        func value(for language: AppLanguage) -> String {
            switch language {
            case .english: return en
            case .turkish: return tr
            case .german: return de
            }
        }
    }

    /// Returns the localized string for `key` in the current language.
    func str(_ key: Key) -> String {
        Self.string(for: key, language: language)
    }

    /// Shorthand subscript returning the localized string for `key` in the current language.
    subscript(_ key: Key) -> String {
        str(key)
    }

    /// Returns the localized string for `key` in the specified `language`.
    static func string(for key: Key, language: AppLanguage) -> String {
        translations(for: key).value(for: language)
    }

    // MARK: - Parameterized & Pluralized Helpers

    /// Singular/plural note count (`"1 note"` / `"2 notes"`, `"2 not"`, `"1 Notiz"` / `"2 Notizen"`).
    func notesCount(_ count: Int) -> String {
        switch language {
        case .english:
            return count == 1 ? "1 note" : "\(count) notes"
        case .turkish:
            return "\(count) not"
        case .german:
            return count == 1 ? "1 Notiz" : "\(count) Notizen"
        }
    }

    /// Contents sidebar heading depth label for `ToCDepth` (`6` = All Headings, `2`/`3`/`4` = Up to Hn).
    func tocDepthTitle(for maxLevel: Int) -> String {
        if maxLevel >= 6 {
            return str(.allHeadings)
        }
        switch language {
        case .english:
            return "Up to H\(maxLevel)"
        case .turkish:
            switch maxLevel {
            case 2: return "H2’ye Kadar"
            case 3: return "H3’e Kadar"
            case 4: return "H4’e Kadar"
            default: return "H\(maxLevel) Düzeyine Kadar"
            }
        case .german:
            return "Bis H\(maxLevel)"
        }
    }

    /// Empty-outline message when headings exist deeper than `level`.
    func noHeadingsUpTo(_ level: Int) -> String {
        switch language {
        case .english:
            return "No headings up to H\(level)"
        case .turkish:
            switch level {
            case 2: return "H2’ye kadar başlık yok"
            case 3: return "H3’e kadar başlık yok"
            case 4: return "H4’e kadar başlık yok"
            default: return "H\(level) düzeyine kadar başlık yok"
            }
        case .german:
            return "Keine Überschriften bis H\(level)"
        }
    }

    /// Picker label when a persisted font family is no longer installed on the system.
    func fontNotInstalled(_ family: String) -> String {
        switch language {
        case .english: return "\(family) (not installed)"
        case .turkish: return "\(family) (yüklü değil)"
        case .german: return "\(family) (nicht installiert)"
        }
    }

    /// Progress banner label during bulk Markdown import.
    func importingProgress(completed: Int, total: Int) -> String {
        switch language {
        case .english: return "Importing \(completed)/\(total)…"
        case .turkish: return "İçe aktarılıyor \(completed)/\(total)…"
        case .german: return "Importiere \(completed)/\(total)…"
        }
    }

    /// Toast message when a bulk import is cancelled partway through.
    func importCancelled(importedCount: Int) -> String {
        switch language {
        case .english: return "Import cancelled (\(importedCount) imported)"
        case .turkish: return "İçe aktarma iptal edildi (\(importedCount) içe aktarıldı)"
        case .german: return "Import abgebrochen (\(importedCount) importiert)"
        }
    }

    /// Toast message when a bulk import completes with `count` imported files.
    func importedFiles(_ count: Int) -> String {
        switch language {
        case .english:
            return count == 1 ? "Imported 1 file" : "Imported \(count) files"
        case .turkish:
            return "\(count) dosya içe aktarıldı"
        case .german:
            return count == 1 ? "1 Datei importiert" : "\(count) Dateien importiert"
        }
    }

    /// Toast message after exporting a file.
    func exportedFile(_ fileName: String) -> String {
        switch language {
        case .english: return "Exported \(fileName)"
        case .turkish: return "\(fileName) dışa aktarıldı"
        case .german: return "\(fileName) exportiert"
        }
    }

    /// Toast message when export fails.
    func exportFailed(_ message: String) -> String {
        switch language {
        case .english: return "Export failed: \(message)"
        case .turkish: return "Dışa aktarma başarısız: \(message)"
        case .german: return "Export fehlgeschlagen: \(message)"
        }
    }

    /// Undo banner message after deleting a folder.
    func deletedFolder(_ name: String) -> String {
        switch language {
        case .english: return "Deleted \u{201C}\(name)\u{201D}"
        case .turkish: return "\u{201C}\(name)\u{201D} silindi"
        case .german: return "\u{201E}\(name)\u{201C} gelöscht"
        }
    }

    /// Undo banner message after deleting a note.
    func deletedNote(_ title: String) -> String {
        switch language {
        case .english: return "Deleted \u{201C}\(title)\u{201D}"
        case .turkish: return "\u{201C}\(title)\u{201D} silindi"
        case .german: return "\u{201E}\(title)\u{201C} gelöscht"
        }
    }

    /// Undo banner message after unlinking an external `.md` note from the library.
    func removedFromLibrary(_ title: String) -> String {
        switch language {
        case .english: return "Removed \u{201C}\(title)\u{201D} from library"
        case .turkish: return "\u{201C}\(title)\u{201D} kitaplıktan kaldırıldı"
        case .german: return "\u{201E}\(title)\u{201C} aus Bibliothek entfernt"
        }
    }

    /// Undo banner message after clearing a note.
    func clearedNote(_ title: String) -> String {
        switch language {
        case .english: return "Cleared \u{201C}\(title)\u{201D}"
        case .turkish: return "\u{201C}\(title)\u{201D} temizlendi"
        case .german: return "\u{201E}\(title)\u{201C} geleert"
        }
    }

    /// Error message when workspace index save fails.
    func couldNotSaveIndex(_ message: String) -> String {
        switch language {
        case .english: return "Could not save workspace index: \(message)"
        case .turkish: return "Çalışma alanı dizini kaydedilemedi: \(message)"
        case .german: return "Arbeitsbereichsindex konnte nicht gespeichert werden: \(message)"
        }
    }

    /// Error message when writing a note file fails.
    func couldNotWriteNote(_ message: String) -> String {
        switch language {
        case .english: return "Could not write note: \(message)"
        case .turkish: return "Not yazılamadı: \(message)"
        case .german: return "Notiz konnte nicht geschrieben werden: \(message)"
        }
    }

    /// Error message when saving a note fails.
    func saveFailed(_ message: String) -> String {
        switch language {
        case .english: return "Save failed: \(message)"
        case .turkish: return "Kaydetme başarısız: \(message)"
        case .german: return "Speichern fehlgeschlagen: \(message)"
        }
    }

    /// Subtitle for heading entries inside the Command Palette.
    func headingSubtitle(level: Int, line: Int) -> String {
        switch language {
        case .english: return "H\(level) · Line \(line)"
        case .turkish: return "H\(level) · Satır \(line)"
        case .german: return "H\(level) · Zeile \(line)"
        }
    }

    /// Help text for the zoom reset chrome pill (`"Reset zoom to 100% (⌘0)"`).
    func resetZoomHelp(_ defaultPercent: String) -> String {
        switch language {
        case .english: return "Reset zoom to \(defaultPercent) (⌘0)"
        case .turkish: return "Yakınlaştırmayı \(defaultPercent) değerine sıfırla (⌘0)"
        case .german: return "Zoom auf \(defaultPercent) zurücksetzen (⌘0)"
        }
    }

    /// Clipboard copy toast summary (`"Copied 1,234 characters · 210 words"`).
    func copiedSummary(characters: Int, words: Int, locale: Locale? = nil) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale ?? language.locale
        let charCount = formatter.string(from: NSNumber(value: characters)) ?? String(characters)
        let wordCount = formatter.string(from: NSNumber(value: words)) ?? String(words)

        switch language {
        case .english:
            var text = "Copied \(charCount) " + (characters == 1 ? "character" : "characters")
            if words >= 2 {
                text += " \u{00B7} \(wordCount) words"
            }
            return text
        case .turkish:
            var text = "\(charCount) karakter kopyalandı"
            if words >= 2 {
                text += " \u{00B7} \(wordCount) kelime"
            }
            return text
        case .german:
            var text = "\(charCount) Zeichen kopiert"
            if words >= 2 {
                text += " \u{00B7} \(wordCount) Wörter"
            }
            return text
        }
    }

    /// Clipboard copy toast summary computed directly from copied plain text.
    func copiedSummary(for plain: String, locale: Locale? = nil) -> String {
        let characters = plain.count
        let words = plain.split(whereSeparator: { $0.isWhitespace }).count
        return copiedSummary(characters: characters, words: words, locale: locale)
    }

    /// Formats a note timestamp for the list rail (`HH:mm`, localized `Yesterday`, or localized short date).
    func formatTimestamp(
        _ date: Date,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let todayStart = calendar.startOfDay(for: now)
        if date >= todayStart {
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(language.locale))
        }
        if let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart),
           date >= yesterdayStart {
            return str(.yesterday)
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month(.abbreviated).day().locale(language.locale))
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year().locale(language.locale))
    }

    /// Translates `LibraryUndoAction` messages produced by `LibraryStore` without altering stored models.
    func localizedUndoMessage(kindRawValue: String, rawMessage: String) -> String {
        guard language != .english,
              let openQuote = rawMessage.firstIndex(of: "\u{201C}"),
              let closeQuote = rawMessage.lastIndex(of: "\u{201D}"),
              openQuote < closeQuote
        else {
            return rawMessage
        }
        let targetName = String(rawMessage[rawMessage.index(after: openQuote)..<closeQuote])
        switch kindRawValue {
        case "deleteFolder":
            return deletedFolder(targetName)
        case "deleteNote":
            if rawMessage.hasPrefix("Removed ") || rawMessage.hasPrefix("Unlinked ") {
                return removedFromLibrary(targetName)
            }
            return deletedNote(targetName)
        case "unlinkNote":
            return removedFromLibrary(targetName)
        case "clearNote":
            return clearedNote(targetName)
        default:
            return rawMessage
        }
    }

    /// Locale-aware uppercase helper so Turkish `i` maps properly to `İ`.
    func uppercased(_ text: String) -> String {
        text.uppercased(with: language.locale)
    }

    /// Alert text when an opened folder exceeds listing limits.
    func folderTooLargeToList(_ displayName: String) -> String {
        switch language {
        case .english: return "\(displayName) is too large to list"
        case .turkish: return "\(displayName) listelemek için çok büyük"
        case .german: return "\(displayName) ist zum Auflisten zu groß"
        }
    }

    /// Alert text when an opened folder has no Markdown files.
    func noMarkdownFilesInFolder(_ displayName: String) -> String {
        switch language {
        case .english: return "No Markdown files in \(displayName)"
        case .turkish: return "\(displayName) içinde Markdown dosyası yok"
        case .german: return "Keine Markdown-Dateien in \(displayName)"
        }
    }

    /// Update menu item label when a newer release is found.
    func updateAvailable(_ version: String) -> String {
        switch language {
        case .english: return "Update Available — v\(version)"
        case .turkish: return "Güncelleme Mevcut — v\(version)"
        case .german: return "Update verfügbar — v\(version)"
        }
    }

    /// Update menu item status when already running the latest release.
    func upToDate(_ version: String) -> String {
        switch language {
        case .english: return "You're up to date (v\(version))"
        case .turkish: return "Güncelsiniz (v\(version))"
        case .german: return "Sie sind auf dem neuesten Stand (v\(version))"
        }
    }

    /// Translates `LibraryDateGroup` raw titles (`"Today"`, `"Yesterday"`, `"Previous 7 Days"`, `"Older"`).
    func dateGroupTitle(rawKey: String) -> String {
        switch rawKey {
        case "Today": return str(.today)
        case "Yesterday": return str(.yesterday)
        case "Previous 7 Days": return str(.previous7Days)
        case "Older": return str(.older)
        default: return rawKey
        }
    }

    /// Translates `CommandPaletteSection` raw titles (`"Commands"`, `"LaTeX & Snippets"`, `"Outline"`, `"Notes"`).
    func commandPaletteSectionTitle(rawKey: String) -> String {
        switch rawKey {
        case "Commands": return str(.sectionCommands)
        case "LaTeX & Snippets": return str(.sectionLatexSnippets)
        case "Outline": return str(.sectionOutline)
        case "Notes": return str(.sectionNotes)
        default: return rawKey
        }
    }

    // MARK: - Complete Translation Table

    private static func translations(for key: Key) -> Translations {
        switch key {
        // Settings Tabs & Language
        case .settingsGeneral:
            return Translations(en: "General", tr: "Genel", de: "Allgemein")
        case .settingsFonts:
            return Translations(en: "Fonts", tr: "Yazı Tipleri", de: "Schriften")
        case .language:
            return Translations(en: "Language", tr: "Dil", de: "Sprache")
        case .appLanguage:
            return Translations(en: "App language", tr: "Uygulama dili", de: "App-Sprache")
        case .languageFooter:
            return Translations(
                en: "Updates the ClarityPad interface immediately without restarting.",
                tr: "ClarityPad arayüzünü yeniden başlatmadan anında günceller.",
                de: "Aktualisiert die ClarityPad-Oberfläche sofort ohne Neustart."
            )

        // Settings → Local Library
        case .localLibrary:
            return Translations(en: "Local Library", tr: "Yerel Kitaplık", de: "Lokale Bibliothek")
        case .libraryFolder:
            return Translations(en: "Library Folder", tr: "Kitaplık Klasörü", de: "Bibliotheksordner")
        case .chooseFolder:
            return Translations(en: "Choose Folder…", tr: "Klasör Seç…", de: "Ordner wählen…")
        case .importFolder:
            return Translations(en: "Import Folder…", tr: "Klasör İçe Aktar…", de: "Ordner importieren…")
        case .reload:
            return Translations(en: "Reload", tr: "Yenile", de: "Neu laden")
        case .revealInFinder:
            return Translations(en: "Reveal in Finder", tr: "Finder’da Göster", de: "Im Finder zeigen")
        case .importPrompt:
            return Translations(en: "Import", tr: "İçe Aktar", de: "Importieren")

        // Settings → Reader & Math
        case .readerAndMath:
            return Translations(en: "Reader & Math", tr: "Okuyucu ve Matematik", de: "Leser & Mathematik")
        case .syncScrollInSplitView:
            return Translations(
                en: "Sync scroll in Split view",
                tr: "Bölünmüş görünümde kaydırmayı eşitle",
                de: "Scrollen in geteilter Ansicht synchronisieren"
            )
        case .smartAIMathRepair:
            return Translations(
                en: "Smart AI math & table auto-repair",
                tr: "Akıllı AI matematik ve tablo otomatik onarımı",
                de: "Intelligente KI-Mathe- & Tabellen-Autoreparatur"
            )
        case .displayMathAlignment:
            return Translations(
                en: "Display math alignment",
                tr: "Blok matematik hizalaması",
                de: "Ausrichtung von Blockformeln"
            )
        case .alignCenter:
            return Translations(en: "Center", tr: "Orta", de: "Zentriert")
        case .alignLeft:
            return Translations(en: "Left", tr: "Sol", de: "Links")

        // Settings → Selection
        case .selection:
            return Translations(en: "Selection", tr: "Seçim", de: "Auswahl")
        case .copySelectedTextAutomatically:
            return Translations(
                en: "Copy selected text automatically",
                tr: "Seçilen metni otomatik kopyala",
                de: "Ausgewählten Text automatisch kopieren"
            )
        case .selectionFooter:
            return Translations(
                en: "Selected text is copied to the clipboard as soon as you finish selecting. Off by default because it replaces whatever you copied in another app.",
                tr: "Metni seçmeyi bitirdiğiniz anda panoya kopyalanır. Başka bir uygulamada kopyaladıklarınızın üzerine yazmaması için varsayılan olarak kapalıdır.",
                de: "Ausgewählter Text wird sofort nach Abschluss der Auswahl in die Zwischenablage kopiert. Standardmäßig deaktiviert, da sonst Inhalte aus anderen Apps überschrieben werden."
            )

        // Settings → Windows
        case .windows:
            return Translations(en: "Windows", tr: "Pencereler", de: "Fenster")
        case .openDocumentsInSeparateWindows:
            return Translations(
                en: "Open documents in separate windows",
                tr: "Belgeleri ayrı pencerelerde aç",
                de: "Dokumente in separaten Fenstern öffnen"
            )
        case .windowsFooter:
            return Translations(
                en: "Documents already open stay as they are. Takes full effect after restarting ClarityPad.",
                tr: "Zaten açık olan belgeler olduğu gibi kalır. Tam etkisi ClarityPad yeniden başlatıldığında görülür.",
                de: "Bereits geöffnete Dokumente bleiben unverändert. Wird nach einem Neustart von ClarityPad vollständig wirksam."
            )

        // Settings → Contents Sidebar
        case .contentsSidebar:
            return Translations(en: "Contents Sidebar", tr: "İçindekiler Kenar Çubuğu", de: "Inhalts-Seitenleiste")
        case .show:
            return Translations(en: "Show", tr: "Göster", de: "Anzeigen")
        case .contentsSidebarFooter:
            return Translations(
                en: "Also in the sidebar's context menu.",
                tr: "Kenar çubuğunun sağ tık menüsünde de bulunur.",
                de: "Auch im Kontextmenü der Seitenleiste verfügbar."
            )

        // Settings → Fonts
        case .fontSizeSection:
            return Translations(en: "Size", tr: "Boyut", de: "Größe")
        case .defaultZoom:
            return Translations(en: "Default Zoom", tr: "Varsayılan Yakınlaştırma", de: "Standardzoom")
        case .defaultZoomFooter:
            return Translations(
                en: "Documents open at this size. ⌘+ and ⌘− zoom one window; ⌘0 returns to this size. Print and PDF export always use 100%.",
                tr: "Belgeler bu boyutta açılır. ⌘+ ve ⌘− yalnızca o pencereyi yakınlaştırır; ⌘0 bu boyuta döner. Yazdırma ve PDF dışa aktarma her zaman %100 kullanır.",
                de: "Dokumente werden in dieser Größe geöffnet. ⌘+ und ⌘− zoomen ein einzelnes Fenster; ⌘0 kehrt zu dieser Größe zurück. Druck und PDF-Export verwenden immer 100 %."
            )
        case .bodyFont:
            return Translations(en: "Body Font", tr: "Metin Yazı Tipi", de: "Fließtextschrift")
        case .codeFont:
            return Translations(en: "Code Font", tr: "Kod Yazı Tipi", de: "Code-Schrift")
        case .systemFontSanFrancisco:
            return Translations(en: "System (San Francisco)", tr: "Sistem (San Francisco)", de: "System (San Francisco)")
        case .systemFontSFMono:
            return Translations(en: "System (SF Mono)", tr: "Sistem (SF Mono)", de: "System (SF Mono)")
        case .bodyFontPreviewSample:
            return Translations(
                en: "The quick brown fox jumps over the lazy dog — 0123456789",
                tr: "Pijamalı hasta yağız şoföre çabucak güvendi — 0123456789",
                de: "Zwölf Boxkämpfer jagen Viktor quer über den großen Sylter Deich — 0123456789"
            )
        case .codeFontFooter:
            return Translations(
                en: "Applies to the document, print and PDF export — the app's own controls keep the system font. A custom theme can override these with bodyFontFamily / codeFontFamily in its JSON.",
                tr: "Belgeye, yazdırmaya ve PDF dışa aktarmaya uygulanır — uygulamanın kendi denetimleri sistem yazı tipini korur. Özel bir tema bunları JSON içindeki bodyFontFamily / codeFontFamily ile geçersiz kılabilir.",
                de: "Gilt für das Dokument, den Druck und den PDF-Export — die Steuerelemente der App behalten die Systemschrift. Ein eigenes Theme kann dies per bodyFontFamily / codeFontFamily im JSON überschreiben."
            )

        // Sidebar / Folders Column
        case .allNotes:
            return Translations(en: "All Notes", tr: "Tüm Notlar", de: "Alle Notizen")
        case .foldersHeader:
            return Translations(en: "FOLDERS", tr: "KLASÖRLER", de: "ORDNER")
        case .newFolder:
            return Translations(en: "New Folder", tr: "Yeni Klasör", de: "Neuer Ordner")
        case .newFolderShortcutHelp:
            return Translations(en: "New Folder (⇧⌘N)", tr: "Yeni Klasör (⇧⌘N)", de: "Neuer Ordner (⇧⌘N)")
        case .folderNamePlaceholder:
            return Translations(en: "Folder name", tr: "Klasör adı", de: "Ordnername")
        case .hideSidebarHelp:
            return Translations(en: "Hide Sidebar (⌘\\)", tr: "Kenar Çubuğunu Gizle (⌘\\)", de: "Seitenleiste ausblenden (⌘\\)")
        case .showSidebar:
            return Translations(en: "Show Sidebar", tr: "Kenar Çubuğunu Göster", de: "Seitenleiste einblenden")
        case .showSidebarShortcutHelp:
            return Translations(en: "Show Sidebar (⌘\\)", tr: "Kenar Çubuğunu Göster (⌘\\)", de: "Seitenleiste einblenden (⌘\\)")
        case .toggleSidebar:
            return Translations(en: "Toggle Sidebar", tr: "Kenar Çubuğunu Aç/Kapat", de: "Seitenleiste ein-/ausblenden")
        case .hideNotesList:
            return Translations(en: "Hide Notes List", tr: "Not Listesini Gizle", de: "Notizenliste ausblenden")
        case .hideNotesListShortcutHelp:
            return Translations(en: "Hide Notes List (⌘\\)", tr: "Not Listesini Gizle (⌘\\)", de: "Notizenliste ausblenden (⌘\\)")
        case .deleteFolder:
            return Translations(en: "Delete Folder", tr: "Klasörü Sil", de: "Ordner löschen")
        case .deleteFolderTooltip:
            return Translations(en: "Delete folder", tr: "Klasörü sil", de: "Ordner löschen")
        case .rename:
            return Translations(en: "Rename", tr: "Yeniden Adlandır", de: "Umbenennen")

        // Notes Column & Cards
        case .searchNotesPlaceholder:
            return Translations(en: "Search notes…", tr: "Notlarda ara…", de: "Notizen durchsuchen…")
        case .clearSearch:
            return Translations(en: "Clear search", tr: "Aramayı temizle", de: "Suche löschen")
        case .noNotesInFolder:
            return Translations(en: "No notes in this folder", tr: "Bu klasörde not yok", de: "Keine Notizen in diesem Ordner")
        case .noMatchingNotes:
            return Translations(en: "No matching notes", tr: "Eşleşen not yok", de: "Keine passenden Notizen")
        case .noteTitlePlaceholder:
            return Translations(en: "Note title", tr: "Not başlığı", de: "Notiztitel")
        case .importMd:
            return Translations(en: "Import .md", tr: ".md İçe Aktar", de: ".md importieren")
        case .importMdFilesShortcutHelp:
            return Translations(en: "Import .md Files (⇧⌘I)", tr: ".md Dosyalarını İçe Aktar (⇧⌘I)", de: ".md-Dateien importieren (⇧⌘I)")
        case .newNote:
            return Translations(en: "New Note", tr: "Yeni Not", de: "Neue Notiz")
        case .newNoteShortcutHelp:
            return Translations(en: "New Note (⌘N)", tr: "Yeni Not (⌘N)", de: "Neue Notiz (⌘N)")
        case .moveToFolder:
            return Translations(en: "Move to folder…", tr: "Klasöre taşı…", de: "In Ordner bewegen…")
        case .newFolderNamePlaceholder:
            return Translations(en: "New folder name", tr: "Yeni klasör adı", de: "Neuer Ordnername")
        case .create:
            return Translations(en: "Create", tr: "Oluştur", de: "Erstellen")
        case .cancel:
            return Translations(en: "Cancel", tr: "İptal", de: "Abbrechen")
        case .moveUp:
            return Translations(en: "Move Up", tr: "Yukarı Taşı", de: "Nach oben")
        case .moveDown:
            return Translations(en: "Move Down", tr: "Aşağı Taşı", de: "Nach unten")
        case .deleteNote:
            return Translations(en: "Delete Note", tr: "Notu Sil", de: "Notiz löschen")
        case .unlinkFromLibrary:
            return Translations(en: "Unlink from Library", tr: "Kitaplıktan Kaldır", de: "Aus Bibliothek entfernen")
        case .untitled:
            return Translations(en: "Untitled", tr: "Başlıksız", de: "Ohne Titel")
        case .emptyNoteSnippet:
            return Translations(en: "No additional text", tr: "Ek metin yok", de: "Kein weiterer Text")

        // Stage / View Mode / Search / Outline
        case .reader:
            return Translations(en: "Reader", tr: "Okuyucu", de: "Leser")
        case .split:
            return Translations(en: "Split", tr: "Bölünmüş", de: "Geteilt")
        case .editor:
            return Translations(en: "Editor", tr: "Düzenleyici", de: "Editor")
        case .viewMode:
            return Translations(en: "View Mode", tr: "Görünüm Modu", de: "Darstellungsmodus")
        case .viewModeHelp:
            return Translations(
                en: "Toggle Split View (⌘E)",
                tr: "Bölünmüş Görünümü Aç/Kapat (⌘E)",
                de: "Geteilte Ansicht umschalten (⌘E)"
            )
        case .find:
            return Translations(en: "Find", tr: "Bul", de: "Suchen")
        case .findShortcutHelp:
            return Translations(en: "Find (⌘F)", tr: "Bul (⌘F)", de: "Suchen (⌘F)")
        case .findInNotePlaceholder:
            return Translations(en: "Find in note…", tr: "Notta bul…", de: "In Notiz suchen…")
        case .findInDocumentAccessibility:
            return Translations(en: "Find in document", tr: "Belgede bul", de: "Im Dokument suchen")
        case .previousMatch:
            return Translations(en: "Previous match", tr: "Önceki eşleşme", de: "Vorheriger Treffer")
        case .nextMatch:
            return Translations(en: "Next match", tr: "Sonraki eşleşme", de: "Nächster Treffer")
        case .closeSearch:
            return Translations(en: "Close search", tr: "Aramayı kapat", de: "Suche schließen")
        case .closeSearchHelp:
            return Translations(en: "Close search (Esc)", tr: "Aramayı kapat (Esc)", de: "Suche schließen (Esc)")
        case .contents:
            return Translations(en: "Contents", tr: "İçindekiler", de: "Inhalt")
        case .toggleOutline:
            return Translations(en: "Toggle Outline", tr: "İçindekileri Aç/Kapat", de: "Gliederung ein-/ausblenden")
        case .contentsOutlineHelp:
            return Translations(en: "Contents Outline (⇧⌘T)", tr: "İçindekiler Taslağı (⇧⌘T)", de: "Inhaltsgliederung (⇧⌘T)")
        case .allHeadings:
            return Translations(en: "All Headings", tr: "Tüm Başlıklar", de: "Alle Überschriften")
        case .showAllHeadings:
            return Translations(en: "Show All Headings", tr: "Tüm Başlıkları Göster", de: "Alle Überschriften anzeigen")
        case .showHeadings:
            return Translations(en: "Show Headings", tr: "Başlıkları Göster", de: "Überschriften anzeigen")
        case .copySection:
            return Translations(en: "Copy section", tr: "Bölümü kopyala", de: "Abschnitt kopieren")
        case .saving:
            return Translations(en: "Saving…", tr: "Kaydediliyor…", de: "Sichern…")
        case .emptyNote:
            return Translations(en: "Empty note", tr: "Boş not", de: "Leere Notiz")
        case .openEditor:
            return Translations(en: "Open Editor", tr: "Düzenleyiciyi Aç", de: "Editor öffnen")
        case .noNoteSelected:
            return Translations(en: "No note selected", tr: "Seçili not yok", de: "Keine Notiz ausgewählt")
        case .top:
            return Translations(en: "Top", tr: "Başa Dön", de: "Nach oben")

        // Empty State & Library Actions / Banners
        case .emptyStateTagline:
            return Translations(
                en: "Local Markdown notebooks & AI math reader",
                tr: "Yerel Markdown defterleri ve AI matematik okuyucu",
                de: "Lokale Markdown-Notizbücher & KI-Mathe-Leser"
            )
        case .addContent:
            return Translations(en: "Add content", tr: "İçerik ekle", de: "Inhalt hinzufügen")
        case .chooseLocalFolder:
            return Translations(en: "Choose local folder…", tr: "Yerel klasör seç…", de: "Lokalen Ordner wählen…")
        case .undo:
            return Translations(en: "Undo", tr: "Geri Al", de: "Rückgängig")
        case .reloadedLocalLibrary:
            return Translations(en: "Reloaded local library", tr: "Yerel kitaplık yenilendi", de: "Lokale Bibliothek neu geladen")
        case .noSupportedMarkdownFiles:
            return Translations(
                en: "No supported Markdown files found",
                tr: "Desteklenen Markdown dosyası bulunamadı",
                de: "Keine unterstützten Markdown-Dateien gefunden"
            )
        case .exportAsLaTeXTitle:
            return Translations(en: "Export as LaTeX", tr: "LaTeX olarak dışa aktar", de: "Als LaTeX exportieren")
        case .useFolderPrompt:
            return Translations(en: "Use Folder", tr: "Klasörü Kullan", de: "Ordner verwenden")
        case .chooseLibraryFolderMessage:
            return Translations(
                en: "Choose a local folder for ClarityPad notebooks and Markdown files.",
                tr: "ClarityPad defterleri ve Markdown dosyaları için yerel bir klasör seçin.",
                de: "Wählen Sie einen lokalen Ordner für ClarityPad-Notizbücher und Markdown-Dateien."
            )

        // Date Groups
        case .today:
            return Translations(en: "Today", tr: "Bugün", de: "Heute")
        case .yesterday:
            return Translations(en: "Yesterday", tr: "Dün", de: "Gestern")
        case .previous7Days:
            return Translations(en: "Previous 7 Days", tr: "Önceki 7 Gün", de: "Letzte 7 Tage")
        case .older:
            return Translations(en: "Older", tr: "Daha Eski", de: "Älter")

        // Command Palette
        case .commandPalettePlaceholder:
            return Translations(
                en: "Type a command, LaTeX snippet, heading, or note…",
                tr: "Bir komut, LaTeX parçacığı, başlık veya not yazın…",
                de: "Befehl, LaTeX-Snippet, Überschrift oder Notiz eingeben…"
            )
        case .commandPaletteEsc:
            return Translations(en: "Esc", tr: "Esc", de: "Esc")
        case .commandPaletteNoResults:
            return Translations(en: "No matching results", tr: "Eşleşen sonuç yok", de: "Keine passenden Ergebnisse")
        case .sectionCommands:
            return Translations(en: "Commands", tr: "Komutlar", de: "Befehle")
        case .sectionLatexSnippets:
            return Translations(en: "LaTeX & Snippets", tr: "LaTeX ve Parçacıklar", de: "LaTeX & Snippets")
        case .sectionOutline:
            return Translations(en: "Outline", tr: "Taslak", de: "Gliederung")
        case .sectionNotes:
            return Translations(en: "Notes", tr: "Notlar", de: "Notizen")
        case .cmdNewNoteSubtitle:
            return Translations(
                en: "Create a Markdown note in Reader view",
                tr: "Okuyucu görünümünde bir Markdown notu oluştur",
                de: "Markdown-Notiz in der Leseansicht erstellen"
            )
        case .cmdNewFolderSubtitle:
            return Translations(
                en: "Create a local notebook folder",
                tr: "Yerel bir defter klasörü oluştur",
                de: "Lokalen Notizbuch-Ordner erstellen"
            )
        case .cmdImportMarkdownTitle:
            return Translations(
                en: "Import Markdown Files…",
                tr: "Markdown Dosyalarını İçe Aktar…",
                de: "Markdown-Dateien importieren…"
            )
        case .cmdImportMarkdownSubtitle:
            return Translations(
                en: "Import .md or .txt notes",
                tr: ".md veya .txt notları içe aktar",
                de: ".md- oder .txt-Notizen importieren"
            )
        case .cmdSwitchReaderTitle:
            return Translations(en: "Switch to Reader Mode", tr: "Okuyucu Moduna Geç", de: "Zum Lesemodus wechseln")
        case .cmdSwitchReaderSubtitle:
            return Translations(en: "Distraction-free preview", tr: "Dikkat dağıtmayan önizleme", de: "Ablenkungsfreie Vorschau")
        case .cmdSwitchSplitTitle:
            return Translations(en: "Switch to Split View", tr: "Bölünmüş Görünüme Geç", de: "Zur geteilten Ansicht wechseln")
        case .cmdSwitchSplitSubtitle:
            return Translations(en: "Editor + live rendered preview", tr: "Düzenleyici + canlı önizleme", de: "Editor + Live-Vorschau")
        case .cmdSwitchEditorTitle:
            return Translations(en: "Switch to Editor Only", tr: "Yalnızca Düzenleyiciye Geç", de: "Nur-Editor-Modus aktivieren")
        case .cmdSwitchEditorSubtitle:
            return Translations(
                en: "Focused source Markdown editor",
                tr: "Odaklı kaynak Markdown düzenleyici",
                de: "Fokussierter Markdown-Quelltexteditor"
            )
        case .cmdToggleSidebarTitle:
            return Translations(en: "Toggle Sidebar", tr: "Kenar Çubuğunu Aç/Kapat", de: "Seitenleiste ein-/ausblenden")
        case .cmdToggleSidebarSubtitle:
            return Translations(
                en: "Show or hide folders and notes",
                tr: "Klasörleri ve notları göster veya gizle",
                de: "Ordner und Notizen ein- oder ausblenden"
            )
        case .cmdToggleOutlineTitle:
            return Translations(en: "Toggle Contents Outline", tr: "İçindekiler Taslağını Aç/Kapat", de: "Inhaltsgliederung ein-/ausblenden")
        case .cmdToggleOutlineSubtitle:
            return Translations(en: "Jump between headings", tr: "Başlıklar arasında atla", de: "Zwischen Überschriften springen")
        case .cmdDisableSyncScroll:
            return Translations(en: "Disable Sync Scroll", tr: "Eşzamanlı Kaydırmayı Kapat", de: "Synchrones Scrollen deaktivieren")
        case .cmdEnableSyncScroll:
            return Translations(en: "Enable Sync Scroll", tr: "Eşzamanlı Kaydırmayı Aç", de: "Synchrones Scrollen aktivieren")
        case .cmdSyncScrollSubtitle:
            return Translations(
                en: "Lock editor and preview scroll positions in Split view",
                tr: "Bölünmüş görünümde düzenleyici ve önizleme kaydırmasını kilitle",
                de: "Scrollposition von Editor und Vorschau synchronisieren"
            )
        case .cmdEnableSmartAI:
            return Translations(
                en: "Enable Smart AI Math Auto-Repair",
                tr: "Akıllı AI Matematik Onarımını Aç",
                de: "Intelligente KI-Mathe-Autoreparatur aktivieren"
            )
        case .cmdSwitchStrictMarkdown:
            return Translations(
                en: "Switch to Strict Markdown Mode",
                tr: "Katı Markdown Moduna Geç",
                de: "Zum strikten Markdown-Modus wechseln"
            )
        case .cmdSmartAISubtitle:
            return Translations(
                en: "Zero-touch LaTeX delimiters, bare equations, and table repair",
                tr: "Otomatik LaTeX sınırlayıcı, denklem ve tablo onarımı",
                de: "Automatische LaTeX-Trennzeichen-, Formel- und Tabellenreparatur"
            )
        case .cmdChooseLibraryFolder:
            return Translations(
                en: "Choose Local Library Folder…",
                tr: "Yerel Kitaplık Klasörü Seç…",
                de: "Lokalen Bibliotheksordner wählen…"
            )
        case .cmdExportPDF:
            return Translations(en: "Export as PDF…", tr: "PDF Olarak Dışa Aktar…", de: "Als PDF exportieren…")
        case .cmdExportPDFSubtitle:
            return Translations(en: "Multi-page rendered PDF", tr: "Çok sayfalı PDF belgesi", de: "Mehrseitiges gerendertes PDF")
        case .cmdExportLaTeX:
            return Translations(en: "Export as LaTeX (.tex)…", tr: "LaTeX (.tex) Olarak Dışa Aktar…", de: "Als LaTeX (.tex) exportieren…")
        case .cmdExportLaTeXSubtitle:
            return Translations(
                en: "Standalone Overleaf-ready .tex",
                tr: "Overleaf’e hazır bağımsız .tex dosyası",
                de: "Eigenständige Overleaf-fähige .tex-Datei"
            )
        case .cmdCopyCleanMarkdown:
            return Translations(en: "Copy Clean Markdown", tr: "Temiz Markdown’ı Kopyala", de: "Bereinigtes Markdown kopieren")
        case .cmdCopyCleanMarkdownSubtitle:
            return Translations(
                en: "Copy normalized Markdown to clipboard",
                tr: "Düzenlenmiş Markdown’ı panoya kopyala",
                de: "Normalisiertes Markdown in die Zwischenablage kopieren"
            )
        case .tplAlignedEquations:
            return Translations(en: "Insert Aligned Equations", tr: "Hizalı Denklemler Ekle", de: "Ausgerichtete Gleichungen einfügen")
        case .tplPiecewiseCases:
            return Translations(en: "Insert Piecewise Cases", tr: "Parçalı Fonksiyon Ekle", de: "Fallunterscheidung einfügen")
        case .tplMatrix2x2:
            return Translations(en: "Insert 2x2 Matrix", tr: "2x2 Matris Ekle", de: "2x2-Matrix einfügen")
        case .tplThinkCard:
            return Translations(en: "Insert Think Card (<think>)", tr: "Düşünce Kartı Ekle (<think>)", de: "Denkkarte einfügen (<think>)")
        case .tplThinkCardSubtitle:
            return Translations(
                en: "Reasoning block rendered natively",
                tr: "Doğal olarak işlenen akıl yürütme bloğu",
                de: "Nativ gerenderter Denkblock"
            )
        case .tplMarkdownTable:
            return Translations(en: "Insert Markdown Table", tr: "Markdown Tablosu Ekle", de: "Markdown-Tabelle einfügen")
        case .tplMarkdownTableSubtitle:
            return Translations(en: "GFM table scaffold", tr: "GFM tablo şablonu", de: "GFM-Tabellenvorlage")

        // App Menu Bar & Chrome
        case .menuCommandPalette:
            return Translations(en: "Command Palette…", tr: "Komut Paleti…", de: "Befehlspalette…")
        case .menuClose:
            return Translations(en: "Close", tr: "Kapat", de: "Schließen")
        case .menuHelp:
            return Translations(en: "ClarityPad Help", tr: "ClarityPad Yardımı", de: "ClarityPad-Hilfe")
        case .menuOpenFolder:
            return Translations(en: "Open Folder…", tr: "Klasör Aç…", de: "Ordner öffnen…")
        case .menuOpenPrompt:
            return Translations(en: "Open", tr: "Aç", de: "Öffnen")
        case .menuBigger:
            return Translations(en: "Bigger", tr: "Büyüt", de: "Größer")
        case .menuSmaller:
            return Translations(en: "Smaller", tr: "Küçült", de: "Kleiner")
        case .menuActualSize:
            return Translations(en: "Actual Size", tr: "Gerçek Boyut", de: "Originalgröße")
        case .menuReadingMode:
            return Translations(en: "Reading Mode", tr: "Okuma Modu", de: "Lesemodus")
        case .menuExitReadingMode:
            return Translations(en: "Exit Reading Mode", tr: "Okuma Modundan Çık", de: "Lesemodus beenden")
        case .menuTableOfContents:
            return Translations(en: "Table of Contents", tr: "İçindekiler", de: "Inhaltsverzeichnis")
        case .menuRecentDocuments:
            return Translations(en: "Recent Documents", tr: "Son Kullanılan Belgeler", de: "Zuletzt benutzte Dokumente")
        case .menuEditSource:
            return Translations(en: "Edit Source", tr: "Kaynağı Düzenle", de: "Quelltext bearbeiten")
        case .menuDoneEditing:
            return Translations(en: "Done Editing", tr: "Düzenlemeyi Bitir", de: "Bearbeitung beenden")
        case .menuEditorOnly:
            return Translations(en: "Editor Only", tr: "Yalnızca Düzenleyici", de: "Nur Editor")
        case .menuEditSideBySide:
            return Translations(en: "Edit Side by Side", tr: "Yan Yana Düzenle", de: "Nebeneinander bearbeiten")
        case .menuSave:
            return Translations(en: "Save", tr: "Kaydet", de: "Sichern")
        case .menuDiscardChanges:
            return Translations(en: "Discard Changes", tr: "Değişikliklerden Vazgeç", de: "Änderungen verwerfen")
        case .menuCopyMarkdown:
            return Translations(en: "Copy Markdown", tr: "Markdown’ı Kopyala", de: "Markdown kopieren")
        case .menuImportMarkdown:
            return Translations(en: "Import Markdown…", tr: "Markdown İçe Aktar…", de: "Markdown importieren…")
        case .menuClarityPadLibrary:
            return Translations(en: "ClarityPad Library", tr: "ClarityPad Kitaplığı", de: "ClarityPad-Bibliothek")
        case .menuToggleLibrarySidebar:
            return Translations(
                en: "Toggle Library Sidebar",
                tr: "Kitaplık Kenar Çubuğunu Aç/Kapat",
                de: "Bibliotheks-Seitenleiste ein-/ausblenden"
            )
        case .menuFind:
            return Translations(en: "Find…", tr: "Bul…", de: "Suchen…")
        case .menuCheckForUpdates:
            return Translations(en: "Check for Updates…", tr: "Güncellemeleri Denetle…", de: "Nach Updates suchen…")
        case .menuUpdateCheckFailed:
            return Translations(
                en: "Update check failed — try again later",
                tr: "Güncelleme denetimi başarısız — daha sonra tekrar deneyin",
                de: "Update-Prüfung fehlgeschlagen — später erneut versuchen"
            )
        case .alertOK:
            return Translations(en: "OK", tr: "Tamam", de: "OK")
        case .resetZoom:
            return Translations(en: "Reset zoom", tr: "Yakınlaştırmayı sıfırla", de: "Zoom zurücksetzen")
        case .copySource:
            return Translations(en: "Copy source", tr: "Kaynağı kopyala", de: "Quelltext kopieren")
        case .reloadFromDiskHelp:
            return Translations(en: "Reload from disk (⌘R)", tr: "Diskten yeniden yükle (⌘R)", de: "Von Festplatte neu laden (⌘R)")
        }
    }
}
