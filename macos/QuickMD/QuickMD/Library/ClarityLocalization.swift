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

        // Shared Spaces — Core Vocabulary, Roles & Note Types (EN/TR/DE, zero Git jargon)
        case sharedHeader
        case space
        case sync
        case syncNow
        case shareAsSpace
        case manageSpace
        case joinASpace
        case copyLink
        case copyLinkToNote
        case copyForAI
        case copyFolderPath
        case promptsMenu
        case pasteAIOutputAsNote
        case openSpaceFolderInFinder
        case versionHistory
        case restoreThisVersion
        case restoringVersion
        case suggestAChange
        case sendSuggestion
        case acceptSuggestion
        case declineSuggestion
        case inviteButton
        case twoVersionsCompare

        // Shared Spaces — Note Types (D7)
        case noteTypeLectureNotes
        case noteTypeExamAnalysis
        case noteTypeSolvedProblems
        case noteTypeQuestionBank
        case noteTypeSummary
        case noteTypeFlashcards
        case noteTypeSourceTranscript
        case noteTypeOpenQuestions
        case noteTypeOther

        // Shared Spaces — Note Status & Roles & Sync Status
        case noteStatusDraft
        case noteStatusNeedsReview
        case noteStatusReviewed
        case roleReader
        case roleContributor
        case roleEditor
        case roleOwner
        case syncStatusSynced
        case syncStatusSyncing
        case syncStatusOffline
        case syncStatusAttention

        // Shared Spaces — Settings & Device-Flow Sign-In
        case githubAccount
        case signInWithGitHub
        case signIn
        case signOut
        case notSignedIn
        case manageAccessOnGitHub
        case signOutRevokeNote
        case deviceFlowTitle
        case deviceFlowInstructions
        case copyCode
        case codeCopied
        case openBrowser
        case waitingForAuthorization
        case publicSpacesOnly
        case signInPermissionNote
        case advancedTokenOption
        case tokenPlaceholder
        case useToken
        case startSignIn

        // Shared Spaces — Share Wizard & Post-Share Tabs
        case shareSpaceTitle
        case spaceNameLabel
        case spaceVisibilityLabel
        case visibilityPrivate
        case visibilityPublic
        case privateVisibilityHint
        case publicVisibilityWarning
        case deletedNotesHistoryNotice
        case spaceLanguageLabel
        case createSpace
        case creatingSpace
        case tabLink
        case tabPeople
        case tabSuggestions
        case macAppLinkLabel
        case webLinkLabel
        case linkCopied
        case copyMacLink
        case copyWebLink
        case openWebLink
        case invitePersonPlaceholder
        case activeMembers
        case pendingInvitations
        case removePerson
        case cancelInvitation
        case inviteLimitReached
        case noMembersYet
        case editorsOnlyPeopleNote
        case noOpenSuggestions
        case reviewSuggestion

        // Shared Spaces — Join Space View
        case joinSpaceTitle
        case joinSpacePlaceholder
        case joinSpaceInspect
        case addToMyLibrary
        case acceptInvitation
        case publicReadOnlyBadge
        case invitationFoundBanner
        case privateAccessRequired
        case copyUsername
        case signInToCheckAccess
        case loadingSpacePreview
        case closePreview
        case notesPreviewHeader
        case signInForFasterSync

        // Shared Spaces — Version History & Conflict Compare
        case noVersionHistory
        case loadingVersionHistory
        case selectVersionPrompt
        case changedBlocksHighlighted
        case currentVersionBadge
        case keepMine
        case keepTheirs
        case keepBoth
        case yourVersionHeader
        case remoteVersionHeader
        case conflictCompareSubtitle

        // Shared Spaces — External Changes Review
        case externalChangesTitle
        case externalChangesSubtitle
        case reviewAndSend
        case syncAllChanges
        case externalAdded
        case externalModified
        case externalDeleted
        case beforeLabel
        case afterLabel

        // Shared Spaces — Contributor / Reader / Suggestions Review (Phase 3)
        case contributorEditBarText
        case readerLocalOnlyBarText
        case suggestionMessagePlaceholder
        case suggestionSent
        case suggestionOutOfDate
        case acceptAsSeparateNote
        case exportSuggestionFile
        case suggestionFileImported
        case diffSideBySide
        case diffInline
        case saveAsOwnNote

        // Shared Spaces — AI Hand-off (Phase 4)
        case copyForAISubtitle
        case copyToClipboard
        case downloadAsOneMd
        case largeContextWarning
        case promptConvertSource
        case promptContribute
        case promptMergeIntoMain
        case promptLintSpace
        case folderPathCopied
        case clipboardEmpty
        case chooseSpacesParentPrompt
        case done
        case retry
        case refresh
        case openSpace
        case importSuggestionFile
        case offlineSuggestionBadge
        case spaceSettingsOnGitHub
        case noteStatusReviewedTooltip
        case rescan
        case dismiss
        case renderedDiff
        case lineDiff
        case noExternalChanges
        case aiPackCopied
        case conflictResolved
        case versionRestored
        case suggestionAccepted
        case suggestionDeclined
        case inviteSent
        case usernameCopied
        case spaceSynced
        case externalChangesSynced
        case chooseSpacesFolder
        case localFolderLabel
        case notMaterializedYet
        case signInToSuggest
        case alreadyInLibrary
        case roleInvited
        case roleNoAccess
        case loadingSuggestions
        case loadingPeople
        case saveAsSeparateNote
        case noPreviewNotes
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

    // MARK: - Shared Spaces Helpers

    /// Localized label for a `SpaceNoteType` raw string (D7).
    func spaceNoteTypeLabel(rawKey: String) -> String {
        switch rawKey {
        case "lecture-notes": return str(.noteTypeLectureNotes)
        case "exam-analysis": return str(.noteTypeExamAnalysis)
        case "solved-problems": return str(.noteTypeSolvedProblems)
        case "question-bank": return str(.noteTypeQuestionBank)
        case "summary": return str(.noteTypeSummary)
        case "flashcards": return str(.noteTypeFlashcards)
        case "source-transcript": return str(.noteTypeSourceTranscript)
        case "open-questions": return str(.noteTypeOpenQuestions)
        case "other": return str(.noteTypeOther)
        default: return rawKey
        }
    }

    /// Localized label for note frontmatter `status` (`draft | needs-review | reviewed`).
    func spaceNoteStatusLabel(rawKey: String) -> String {
        switch rawKey {
        case "draft": return str(.noteStatusDraft)
        case "needs-review": return str(.noteStatusNeedsReview)
        case "reviewed": return str(.noteStatusReviewed)
        default: return rawKey
        }
    }

    /// Localized label for space member role (`reader | contributor | editor | owner`).
    func spaceRoleLabel(rawKey: String) -> String {
        switch rawKey {
        case "reader": return str(.roleReader)
        case "contributor": return str(.roleContributor)
        case "editor": return str(.roleEditor)
        case "owner": return str(.roleOwner)
        case "invited": return str(.roleInvited)
        case "no_access": return str(.roleNoAccess)
        default: return rawKey
        }
    }

    /// Localized label for sync status (`synced | syncing | offline | attention`).
    func spaceSyncStatusLabel(rawKey: String) -> String {
        switch rawKey {
        case "synced": return str(.syncStatusSynced)
        case "syncing": return str(.syncStatusSyncing)
        case "offline": return str(.syncStatusOffline)
        case "attention": return str(.syncStatusAttention)
        default: return rawKey
        }
    }

    /// Signed-in status string for Settings and Share Sheet.
    func signedInAs(_ username: String) -> String {
        switch language {
        case .english: return "Signed in as @\(username)"
        case .turkish: return "@\(username) olarak giriş yapıldı"
        case .german: return "Angemeldet als @\(username)"
        }
    }

    /// Private-space non-invited prompt with the user's handle.
    func askOwnerToAdd(_ username: String) -> String {
        switch language {
        case .english: return "Ask the owner to add @\(username)"
        case .turkish: return "Alan sahibinden @\(username) hesabını eklemesini isteyin"
        case .german: return "Bitten Sie den Eigentümer, @\(username) hinzuzufügen"
        }
    }

    /// Banner text when files in a space folder are edited outside ClarityPad.
    func externalChangesBanner(_ count: Int) -> String {
        switch language {
        case .english:
            return count == 1
                ? "1 change from outside ClarityPad — Review & send"
                : "\(count) changes from outside ClarityPad — Review & send"
        case .turkish:
            return "ClarityPad dışından \(count) değişiklik — İncele ve gönder"
        case .german:
            return count == 1
                ? "1 Änderung außerhalb von ClarityPad — Prüfen & senden"
                : "\(count) Änderungen außerhalb von ClarityPad — Prüfen & senden"
        }
    }

    /// Approximate token count label for Copy for AI (`≈ chars / 4`).
    func approxTokens(_ count: Int, locale: Locale? = nil) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale ?? language.locale
        let formatted = formatter.string(from: NSNumber(value: count)) ?? String(count)
        switch language {
        case .english: return "≈ \(formatted) tokens"
        case .turkish: return "≈ \(formatted) token"
        case .german: return "≈ \(formatted) Tokens"
        }
    }

    /// Toast message after copying a prompt from `.claritypad/prompts/`.
    func promptCopied(_ name: String) -> String {
        switch language {
        case .english: return "Copied prompt \u{201C}\(name)\u{201D}"
        case .turkish: return "\u{201C}\(name)\u{201D} istemi kopyalandı"
        case .german: return "Prompt \u{201E}\(name)\u{201C} kopiert"
        }
    }

    /// Toast message after creating a note from pasted AI output.
    func pastedAIOutputCreated(_ title: String) -> String {
        switch language {
        case .english: return "Created note \u{201C}\(title)\u{201D}"
        case .turkish: return "\u{201C}\(title)\u{201D} notu oluşturuldu"
        case .german: return "Notiz \u{201E}\(title)\u{201C} erstellt"
        }
    }

    /// Relative time description localized in the active app language.
    func relativeTimestamp(_ date: Date, relativeTo now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.locale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// Localized title for a built-in `.claritypad/prompts/*.md` file name.
    func spacePromptDisplayName(fileName: String) -> String {
        let stem = fileName.hasSuffix(".md") ? String(fileName.dropLast(3)) : fileName
        switch stem {
        case "convert-source-to-md": return str(.promptConvertSource)
        case "contribute": return str(.promptContribute)
        case "merge-into-main": return str(.promptMergeIntoMain)
        case "lint-space": return str(.promptLintSpace)
        default: return stem
        }
    }

    /// Invitation subtitle naming who invited the current user.
    func invitedBy(_ inviter: String) -> String {
        switch language {
        case .english: return "Invited by @\(inviter)"
        case .turkish: return "@\(inviter) tarafından davet edildiniz"
        case .german: return "Eingeladen von @\(inviter)"
        }
    }

    /// Selected external file count label for ExternalChangesReviewSheet.
    func selectedChangesCount(_ selected: Int, total: Int) -> String {
        switch language {
        case .english: return "\(selected) of \(total) selected"
        case .turkish: return "\(total) değişiklikten \(selected) seçili"
        case .german: return "\(selected) von \(total) ausgewählt"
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

        // Shared Spaces — Core Vocabulary, Roles & Note Types
        case .sharedHeader:
            return Translations(en: "SHARED", tr: "ORTAK ALANLAR", de: "GETEILT")
        case .space:
            return Translations(en: "Space", tr: "Ortak Alan", de: "Geteilter Bereich")
        case .sync:
            return Translations(en: "Sync", tr: "Eşitle", de: "Synchronisieren")
        case .syncNow:
            return Translations(en: "Sync Now", tr: "Şimdi Eşitle", de: "Jetzt synchronisieren")
        case .shareAsSpace:
            return Translations(en: "Share as Space…", tr: "Ortak Alan Olarak Paylaş…", de: "Als geteilten Bereich freigeben…")
        case .manageSpace:
            return Translations(en: "Manage Space…", tr: "Ortak Alanı Yönet…", de: "Bereich verwalten…")
        case .joinASpace:
            return Translations(en: "Join a Space…", tr: "Bir Ortak Alana Katıl…", de: "Geteiltem Bereich beitreten…")
        case .copyLink:
            return Translations(en: "Copy Link", tr: "Bağlantıyı Kopyala", de: "Link kopieren")
        case .copyLinkToNote:
            return Translations(en: "Copy Link to Note", tr: "Not Bağlantısını Kopyala", de: "Link zur Notiz kopieren")
        case .copyForAI:
            return Translations(en: "Copy for AI", tr: "AI için Kopyala", de: "Für KI kopieren")
        case .copyFolderPath:
            return Translations(en: "Copy Folder Path", tr: "Klasör Yolunu Kopyala", de: "Ordnerpfad kopieren")
        case .promptsMenu:
            return Translations(en: "Prompts", tr: "İstemler", de: "Prompts")
        case .pasteAIOutputAsNote:
            return Translations(en: "Paste AI Output as Note", tr: "AI Çıktısını Not Olarak Yapıştır", de: "KI-Ausgabe als Notiz einfügen")
        case .openSpaceFolderInFinder:
            return Translations(en: "Reveal Space Folder in Finder", tr: "Ortak Alan Klasörünü Finder’da Göster", de: "Bereichsordner im Finder zeigen")
        case .versionHistory:
            return Translations(en: "Version history", tr: "Sürüm geçmişi", de: "Versionsverlauf")
        case .restoreThisVersion:
            return Translations(en: "Restore this version", tr: "Bu sürüme dön", de: "Diese Version wiederherstellen")
        case .restoringVersion:
            return Translations(en: "Restoring…", tr: "Geri yükleniyor…", de: "Wird wiederhergestellt…")
        case .suggestAChange:
            return Translations(en: "Suggest a change", tr: "Öneri gönder", de: "Änderung vorschlagen")
        case .sendSuggestion:
            return Translations(en: "Send suggestion", tr: "Öneri gönder", de: "Vorschlag senden")
        case .acceptSuggestion:
            return Translations(en: "Accept", tr: "Kabul Et", de: "Akzeptieren")
        case .declineSuggestion:
            return Translations(en: "Decline", tr: "Reddet", de: "Ablehnen")
        case .inviteButton:
            return Translations(en: "Invite", tr: "Davet et", de: "Einladen")
        case .twoVersionsCompare:
            return Translations(
                en: "Two versions — compare",
                tr: "İki sürüm var — karşılaştır",
                de: "Zwei Versionen — vergleichen"
            )

        // Shared Spaces — Note Types (D7)
        case .noteTypeLectureNotes:
            return Translations(en: "Lecture notes", tr: "Ders notları", de: "Vorlesungsnotizen")
        case .noteTypeExamAnalysis:
            return Translations(en: "Exam analysis", tr: "Sınav analizi", de: "Prüfungsanalyse")
        case .noteTypeSolvedProblems:
            return Translations(en: "Solved problems", tr: "Çözümlü sorular", de: "Gelöste Aufgaben")
        case .noteTypeQuestionBank:
            return Translations(en: "Question bank", tr: "Soru bankası", de: "Fragensammlung")
        case .noteTypeSummary:
            return Translations(en: "Summary", tr: "Özet", de: "Zusammenfassung")
        case .noteTypeFlashcards:
            return Translations(en: "Flashcards", tr: "Bilgi kartları", de: "Lernkarten")
        case .noteTypeSourceTranscript:
            return Translations(en: "Source transcript", tr: "Kaynak dökümü", de: "Quellentranskript")
        case .noteTypeOpenQuestions:
            return Translations(en: "Open questions", tr: "Açık sorular", de: "Offene Fragen")
        case .noteTypeOther:
            return Translations(en: "Other", tr: "Diğer", de: "Sonstiges")

        // Shared Spaces — Note Status, Roles & Sync Status
        case .noteStatusDraft:
            return Translations(en: "Draft", tr: "Taslak", de: "Entwurf")
        case .noteStatusNeedsReview:
            return Translations(en: "Needs review", tr: "İnceleme gerekli", de: "Prüfung nötig")
        case .noteStatusReviewed:
            return Translations(en: "Reviewed", tr: "İncelendi", de: "Geprüft")
        case .roleReader:
            return Translations(en: "Reader", tr: "Okuyucu", de: "Leser")
        case .roleContributor:
            return Translations(en: "Contributor", tr: "Katkıcı", de: "Beitragender")
        case .roleEditor:
            return Translations(en: "Editor", tr: "Editör", de: "Bearbeiter")
        case .roleOwner:
            return Translations(en: "Owner", tr: "Sahip", de: "Eigentümer")
        case .syncStatusSynced:
            return Translations(en: "Synced", tr: "Eşitlendi", de: "Synchronisiert")
        case .syncStatusSyncing:
            return Translations(en: "Syncing…", tr: "Eşitleniyor…", de: "Synchronisiert…")
        case .syncStatusOffline:
            return Translations(en: "Offline", tr: "Çevrimdışı", de: "Offline")
        case .syncStatusAttention:
            return Translations(en: "Needs attention", tr: "Dikkat gerekiyor", de: "Aufmerksamkeit erforderlich")

        // Shared Spaces — Settings & Device-Flow Sign-In
        case .githubAccount:
            return Translations(en: "GitHub Account", tr: "GitHub Hesabı", de: "GitHub-Konto")
        case .signInWithGitHub:
            return Translations(
                en: "Sign in with GitHub account",
                tr: "GitHub hesabıyla giriş yap",
                de: "Mit GitHub-Konto anmelden"
            )
        case .signIn:
            return Translations(en: "Sign In", tr: "Giriş Yap", de: "Anmelden")
        case .signOut:
            return Translations(en: "Sign Out", tr: "Çıkış Yap", de: "Abmelden")
        case .notSignedIn:
            return Translations(en: "Not signed in", tr: "Giriş yapılmadı", de: "Nicht angemeldet")
        case .manageAccessOnGitHub:
            return Translations(
                en: "Manage GitHub account access",
                tr: "GitHub hesabı erişimini yönet",
                de: "GitHub-Konto-Zugriff verwalten"
            )
        case .signOutRevokeNote:
            return Translations(
                en: "Signing out removes the local token. To revoke access completely, visit your GitHub account settings.",
                tr: "Çıkış yapmak yerel anahtarı kaldırır. Erişimi tamamen iptal etmek için GitHub hesabı ayarlarını ziyaret edin.",
                de: "Durch das Abmelden wird das lokale Token entfernt. Um den Zugriff vollständig zu widerrufen, öffnen Sie die Einstellungen Ihres GitHub-Kontos."
            )
        case .deviceFlowTitle:
            return Translations(
                en: "Sign in to your GitHub account",
                tr: "GitHub hesabınıza giriş yapın",
                de: "Bei Ihrem GitHub-Konto anmelden"
            )
        case .deviceFlowInstructions:
            return Translations(
                en: "Open github.com/login/device and enter this code:",
                tr: "github.com/login/device adresini açın ve şu kodu girin:",
                de: "Öffnen Sie github.com/login/device und geben Sie diesen Code ein:"
            )
        case .copyCode:
            return Translations(en: "Copy Code", tr: "Kodu Kopyala", de: "Code kopieren")
        case .codeCopied:
            return Translations(en: "Code copied", tr: "Kod kopyalandı", de: "Code kopiert")
        case .openBrowser:
            return Translations(en: "Open Browser", tr: "Tarayıcıyı Aç", de: "Browser öffnen")
        case .waitingForAuthorization:
            return Translations(en: "Waiting for authorization…", tr: "Onay bekleniyor…", de: "Warte auf Bestätigung…")
        case .publicSpacesOnly:
            return Translations(en: "Public spaces only", tr: "Yalnızca herkese açık alanlar", de: "Nur öffentliche Bereiche")
        case .signInPermissionNote:
            return Translations(
                en: "ClarityPad uses your GitHub account to store and sync Shared Spaces. It only touches the spaces you create or join.",
                tr: "ClarityPad, Ortak Alanları depolamak ve eşitlemek için GitHub hesabınızı kullanır. Yalnızca oluşturduğunuz veya katıldığınız alanlara erişir.",
                de: "ClarityPad nutzt Ihr GitHub-Konto, um geteilte Bereiche zu speichern und zu synchronisieren. Es greift nur auf Bereiche zu, die Sie erstellen oder denen Sie beitreten."
            )
        case .advancedTokenOption:
            return Translations(
                en: "Advanced: Paste personal access token",
                tr: "Gelişmiş: Kişisel erişim anahtarı yapıştır",
                de: "Erweitert: Persönliches Zugriffstoken einfügen"
            )
        case .tokenPlaceholder:
            return Translations(en: "Paste token…", tr: "Anahtarı yapıştırın…", de: "Token einfügen…")
        case .useToken:
            return Translations(en: "Use Token", tr: "Anahtarı Kullan", de: "Token verwenden")
        case .startSignIn:
            return Translations(en: "Get Sign-In Code", tr: "Giriş Kodu Al", de: "Anmeldecode anfordern")

        // Shared Spaces — Share Wizard & Post-Share Tabs
        case .shareSpaceTitle:
            return Translations(en: "Share as Space", tr: "Ortak Alan Olarak Paylaş", de: "Als geteilten Bereich freigeben")
        case .spaceNameLabel:
            return Translations(en: "Space name", tr: "Ortak Alan adı", de: "Name des Bereichs")
        case .spaceVisibilityLabel:
            return Translations(en: "Visibility", tr: "Görünürlük", de: "Sichtbarkeit")
        case .visibilityPrivate:
            return Translations(en: "Private", tr: "Özel", de: "Privat")
        case .visibilityPublic:
            return Translations(en: "Public", tr: "Herkese Açık", de: "Öffentlich")
        case .privateVisibilityHint:
            return Translations(
                en: "Everyone you invite to a private space can edit. To let people only read, make the space public.",
                tr: "Özel bir ortak alana davet ettiğiniz herkes düzenleyebilir. Kişilerin yalnızca okumasını sağlamak için alanı herkese açık yapın.",
                de: "Alle Eingeladenen in einem privaten Bereich können bearbeiten. Damit Personen nur lesen können, machen Sie den Bereich öffentlich."
            )
        case .publicVisibilityWarning:
            return Translations(
                en: "Anyone can read this. Don't publish exams, workbooks, or course material you aren't allowed to share.",
                tr: "Bunu herkes okuyabilir. Paylaşma izniniz olmayan sınavları, çalışma kitaplarını veya ders materyallerini yayınlamayın.",
                de: "Jeder kann dies lesen. Veröffentlichen Sie keine Prüfungen, Arbeitshefte oder Kursmaterialien ohne Freigabe (UrhG §60a erlaubt nur begrenzte Lehrzwecke, keine offene Veröffentlichung)."
            )
        case .deletedNotesHistoryNotice:
            return Translations(
                en: "Deleted notes stay in the version history and in copies others already synced. Don't put personal or sensitive data here.",
                tr: "Silinen notlar sürüm geçmişinde ve başkalarının daha önce eşitlediği kopyalarda kalır. Buraya kişisel veya hassas veriler koymayın.",
                de: "Gelöschte Notizen bleiben im Versionsverlauf sowie in bereits synchronisierten Kopien anderer erhalten. Speichern Sie hier keine personenbezogenen oder sensiblen Daten."
            )
        case .spaceLanguageLabel:
            return Translations(en: "Template language", tr: "Şablon dili", de: "Vorlagensprache")
        case .createSpace:
            return Translations(en: "Create Space", tr: "Ortak Alan Oluştur", de: "Bereich erstellen")
        case .creatingSpace:
            return Translations(en: "Creating space…", tr: "Ortak alan oluşturuluyor…", de: "Bereich wird erstellt…")
        case .tabLink:
            return Translations(en: "Link", tr: "Bağlantı", de: "Link")
        case .tabPeople:
            return Translations(en: "People", tr: "Kişiler", de: "Personen")
        case .tabSuggestions:
            return Translations(en: "Suggestions", tr: "Öneriler", de: "Vorschläge")
        case .macAppLinkLabel:
            return Translations(en: "Mac app link", tr: "Mac uygulaması bağlantısı", de: "Mac-App-Link")
        case .webLinkLabel:
            return Translations(en: "Web link", tr: "Web bağlantısı", de: "Web-Link")
        case .linkCopied:
            return Translations(en: "Link copied", tr: "Bağlantı kopyalandı", de: "Link kopiert")
        case .copyMacLink:
            return Translations(en: "Copy Mac Link", tr: "Mac Bağlantısını Kopyala", de: "Mac-Link kopieren")
        case .copyWebLink:
            return Translations(en: "Copy Web Link", tr: "Web Bağlantısını Kopyala", de: "Web-Link kopieren")
        case .openWebLink:
            return Translations(en: "Open Web Link", tr: "Web Bağlantısını Aç", de: "Web-Link öffnen")
        case .invitePersonPlaceholder:
            return Translations(en: "Username or email", tr: "Kullanıcı adı veya e-posta", de: "Benutzername oder E-Mail")
        case .activeMembers:
            return Translations(en: "Active", tr: "Aktif", de: "Aktiv")
        case .pendingInvitations:
            return Translations(en: "Pending invitations", tr: "Bekleyen davetler", de: "Ausstehende Einladungen")
        case .removePerson:
            return Translations(en: "Remove", tr: "Kaldır", de: "Entfernen")
        case .cancelInvitation:
            return Translations(en: "Cancel invite", tr: "Daveti iptal et", de: "Einladung widerrufen")
        case .inviteLimitReached:
            return Translations(
                en: "Daily invite limit reached (50 per 24 hours). Make the space public so people can read and send suggestions without an invitation.",
                tr: "Günlük davet sınırına ulaşıldı (24 saatte 50). Kişilerin davetsiz okuyup öneri gönderebilmesi için alanı herkese açık yapın.",
                de: "Tägliches Einladungslimit erreicht (50 pro 24 Stunden). Machen Sie den Bereich öffentlich, damit Personen ohne Einladung lesen und Vorschläge senden können."
            )
        case .noMembersYet:
            return Translations(
                en: "Only you have access right now.",
                tr: "Şu anda yalnızca sizin erişiminiz var.",
                de: "Derzeit haben nur Sie Zugriff."
            )
        case .editorsOnlyPeopleNote:
            return Translations(
                en: "Only editors and the space owner can manage people.",
                tr: "Kişileri yalnızca editörler ve alan sahibi yönetebilir.",
                de: "Nur Bearbeiter und der Eigentümer können Personen verwalten."
            )
        case .noOpenSuggestions:
            return Translations(
                en: "No open suggestions right now.",
                tr: "Şu anda açık öneri yok.",
                de: "Derzeit gibt es keine offenen Vorschläge."
            )
        case .reviewSuggestion:
            return Translations(en: "Review", tr: "İncele", de: "Prüfen")

        // Shared Spaces — Join Space View
        case .joinSpaceTitle:
            return Translations(en: "Join a Space", tr: "Bir Ortak Alana Katıl", de: "Geteiltem Bereich beitreten")
        case .joinSpacePlaceholder:
            return Translations(
                en: "Paste a ClarityPad link or owner/name…",
                tr: "ClarityPad bağlantısı veya sahip/ad yapıştırın…",
                de: "ClarityPad-Link oder Eigentümer/Name einfügen…"
            )
        case .joinSpaceInspect:
            return Translations(en: "Preview Space", tr: "Alanı Önizle", de: "Bereich ansehen")
        case .addToMyLibrary:
            return Translations(en: "Add to my library", tr: "Kitaplığıma ekle", de: "Zu meiner Bibliothek hinzufügen")
        case .acceptInvitation:
            return Translations(en: "Accept invitation", tr: "Daveti kabul et", de: "Einladung annehmen")
        case .publicReadOnlyBadge:
            return Translations(en: "Public · Read-only", tr: "Herkese açık · Salt okunur", de: "Öffentlich · Nur Lesen")
        case .invitationFoundBanner:
            return Translations(
                en: "You have a pending invitation to edit this space.",
                tr: "Bu ortak alanı düzenlemek için bekleyen bir davetiniz var.",
                de: "Sie haben eine ausstehende Einladung zum Bearbeiten dieses Bereichs."
            )
        case .privateAccessRequired:
            return Translations(en: "This space is private.", tr: "Bu ortak alan özeldir.", de: "Dieser Bereich ist privat.")
        case .copyUsername:
            return Translations(en: "Copy username", tr: "Kullanıcı adını kopyala", de: "Benutzernamen kopieren")
        case .signInToCheckAccess:
            return Translations(
                en: "Sign in to check access or accept an invitation.",
                tr: "Erişimi kontrol etmek veya daveti kabul etmek için giriş yapın.",
                de: "Melden Sie sich an, um Zugriff zu prüfen oder eine Einladung anzunehmen."
            )
        case .loadingSpacePreview:
            return Translations(en: "Loading space preview…", tr: "Ortak alan önizlemesi yükleniyor…", de: "Bereichsvorschau wird geladen…")
        case .closePreview:
            return Translations(en: "Close", tr: "Kapat", de: "Schließen")
        case .notesPreviewHeader:
            return Translations(en: "Notes in this space", tr: "Bu alandaki notlar", de: "Notizen in diesem Bereich")
        case .signInForFasterSync:
            return Translations(
                en: "Sign in for faster sync",
                tr: "Daha hızlı eşitleme için giriş yapın",
                de: "Für schnellere Synchronisierung anmelden"
            )

        // Shared Spaces — Version History & Conflict Compare
        case .noVersionHistory:
            return Translations(en: "No earlier versions yet.", tr: "Henüz daha eski sürüm yok.", de: "Noch keine früheren Versionen.")
        case .loadingVersionHistory:
            return Translations(en: "Loading version history…", tr: "Sürüm geçmişi yükleniyor…", de: "Versionsverlauf wird geladen…")
        case .selectVersionPrompt:
            return Translations(en: "Select a version to preview it.", tr: "Önizlemek için bir sürüm seçin.", de: "Wählen Sie eine Version für die Vorschau.")
        case .changedBlocksHighlighted:
            return Translations(en: "Changed blocks highlighted", tr: "Değişen bloklar vurgulandı", de: "Geänderte Abschnitte hervorgehoben")
        case .currentVersionBadge:
            return Translations(en: "Current", tr: "Güncel", de: "Aktuell")
        case .keepMine:
            return Translations(en: "Keep mine", tr: "Benimkini tut", de: "Meine behalten")
        case .keepTheirs:
            return Translations(en: "Keep theirs", tr: "Diğerini tut", de: "Deren behalten")
        case .keepBoth:
            return Translations(en: "Keep both", tr: "İkisini de tut", de: "Beide behalten")
        case .yourVersionHeader:
            return Translations(en: "My version", tr: "Benim sürümüm", de: "Meine Version")
        case .remoteVersionHeader:
            return Translations(en: "Shared version", tr: "Paylaşılan sürüm", de: "Geteilte Version")
        case .conflictCompareSubtitle:
            return Translations(
                en: "Both versions were saved so nothing was lost. Choose which version to keep.",
                tr: "Hiçbir şey kaybolmaması için her iki sürüm de saklandı. Hangisini tutacağınızı seçin.",
                de: "Beide Versionen wurden gesichert, damit nichts verloren geht. Wählen Sie, welche Version Sie behalten möchten."
            )

        // Shared Spaces — External Changes Review
        case .externalChangesTitle:
            return Translations(
                en: "Changes from outside ClarityPad",
                tr: "ClarityPad dışından değişiklikler",
                de: "Änderungen außerhalb von ClarityPad"
            )
        case .externalChangesSubtitle:
            return Translations(
                en: "Review files edited by external tools or AI agents before syncing them to the space.",
                tr: "Harici araçlar veya AI ajanları tarafından düzenlenen dosyaları ortak alana eşitlemeden önce inceleyin.",
                de: "Prüfen Sie Dateien, die von externen Tools oder KI-Agenten bearbeitet wurden, bevor Sie sie synchronisieren."
            )
        case .reviewAndSend:
            return Translations(en: "Review & send", tr: "İncele ve gönder", de: "Prüfen & senden")
        case .syncAllChanges:
            return Translations(en: "Sync changes", tr: "Değişiklikleri eşitle", de: "Änderungen synchronisieren")
        case .externalAdded:
            return Translations(en: "Added", tr: "Eklendi", de: "Hinzugefügt")
        case .externalModified:
            return Translations(en: "Modified", tr: "Değiştirildi", de: "Geändert")
        case .externalDeleted:
            return Translations(en: "Deleted", tr: "Silindi", de: "Gelöscht")
        case .beforeLabel:
            return Translations(en: "Before", tr: "Önce", de: "Vorher")
        case .afterLabel:
            return Translations(en: "After", tr: "Sonra", de: "Nachher")

        // Shared Spaces — Contributor / Reader / Suggestions Review (Phase 3)
        case .contributorEditBarText:
            return Translations(
                en: "Your change will be sent as a suggestion to the editors.",
                tr: "Değişikliğiniz editörlere öneri olarak gönderilecek.",
                de: "Ihre Änderung wird als Vorschlag an die Bearbeiter gesendet."
            )
        case .readerLocalOnlyBarText:
            return Translations(
                en: "You have read-only access. Edits stay local — export a suggestion file or save as your own note.",
                tr: "Salt okunur erişiminiz var. Düzenlemeler yerel kalır — öneri dosyası dışa aktarın veya kendi notunuz olarak kaydedin.",
                de: "Sie haben nur Lesezugriff. Änderungen bleiben lokal — exportieren Sie eine Vorschlagsdatei oder speichern Sie eine eigene Notiz."
            )
        case .suggestionMessagePlaceholder:
            return Translations(
                en: "Optional one-line note for editors…",
                tr: "Editörler için isteğe bağlı tek satırlık not…",
                de: "Optionale kurze Notiz für Bearbeiter…"
            )
        case .suggestionSent:
            return Translations(en: "Suggestion sent to editors", tr: "Öneri editörlere gönderildi", de: "Vorschlag an Bearbeiter gesendet")
        case .suggestionOutOfDate:
            return Translations(
                en: "This suggestion is out of date with the latest note.",
                tr: "Bu öneri notun en güncel sürümüyle uyuşmuyor.",
                de: "Dieser Vorschlag ist gegenüber der neuesten Notiz veraltet."
            )
        case .acceptAsSeparateNote:
            return Translations(
                en: "Accept anyway as separate note",
                tr: "Yine de ayrı not olarak kabul et",
                de: "Trotzdem als eigene Notiz akzeptieren"
            )
        case .exportSuggestionFile:
            return Translations(
                en: "Export Suggestion File…",
                tr: "Öneri Dosyasını Dışa Aktar…",
                de: "Vorschlagsdatei exportieren…"
            )
        case .suggestionFileImported:
            return Translations(
                en: "Opened suggestion file for review",
                tr: "Öneri dosyası inceleme için açıldı",
                de: "Vorschlagsdatei zur Prüfung geöffnet"
            )
        case .diffSideBySide:
            return Translations(en: "Side by side", tr: "Yan yana", de: "Nebeneinander")
        case .diffInline:
            return Translations(en: "Inline", tr: "Satır içi", de: "Eingebettet")
        case .saveAsOwnNote:
            return Translations(en: "Save as own note", tr: "Kendi notum olarak kaydet", de: "Als eigene Notiz speichern")

        // Shared Spaces — AI Hand-off (Phase 4)
        case .copyForAISubtitle:
            return Translations(
                en: "Includes space conventions, index, and selected note text in one clean bundle.",
                tr: "Ortak alan kurallarını, dizini ve seçili not metnini tek bir temiz pakette birleştirir.",
                de: "Enthält Bereichskonventionen, Index und ausgewählte Notizen in einem Paket."
            )
        case .copyToClipboard:
            return Translations(en: "Copy to Clipboard", tr: "Panoya Kopyala", de: "In Zwischenablage kopieren")
        case .downloadAsOneMd:
            return Translations(en: "Download as one .md…", tr: "Tek .md Olarak Kaydet…", de: "Als eine .md speichern…")
        case .largeContextWarning:
            return Translations(
                en: "Large context (over 150k tokens). Some AI chat windows may trim long inputs.",
                tr: "Büyük bağlam (150 bin token üzeri). Bazı AI sohbet pencereleri uzun girdileri kırpabilir.",
                de: "Großer Kontext (über 150.000 Tokens). Einige KI-Chats kürzen lange Eingaben."
            )
        case .promptConvertSource:
            return Translations(
                en: "Convert source to Markdown",
                tr: "Kaynağı Markdown’a dönüştür",
                de: "Quelle in Markdown umwandeln"
            )
        case .promptContribute:
            return Translations(en: "Write a conforming note", tr: "Alana uygun not yaz", de: "Passende Notiz schreiben")
        case .promptMergeIntoMain:
            return Translations(en: "Combine into main note", tr: "Ana notta birleştir", de: "In Hauptnotiz zusammenführen")
        case .promptLintSpace:
            return Translations(
                en: "Check space for gaps & conflicts",
                tr: "Alandaki eksikleri ve çelişkileri denetle",
                de: "Bereich auf Lücken & Widersprüche prüfen"
            )
        case .folderPathCopied:
            return Translations(en: "Folder path copied", tr: "Klasör yolu kopyalandı", de: "Ordnerpfad kopiert")
        case .clipboardEmpty:
            return Translations(
                en: "Clipboard has no text to paste",
                tr: "Panoda yapıştırılacak metin yok",
                de: "Zwischenablage enthält keinen Text"
            )
        case .chooseSpacesParentPrompt:
            return Translations(
                en: "Choose where ClarityPad keeps shared spaces",
                tr: "ClarityPad’in ortak alanları saklayacağı klasörü seçin",
                de: "Wählen Sie den Speicherort für geteilte Bereiche"
            )
        case .done:
            return Translations(en: "Done", tr: "Bitti", de: "Fertig")
        case .retry:
            return Translations(en: "Retry", tr: "Tekrar Dene", de: "Erneut versuchen")
        case .refresh:
            return Translations(en: "Refresh", tr: "Yenile", de: "Aktualisieren")
        case .openSpace:
            return Translations(en: "Open Space", tr: "Ortak Alanı Aç", de: "Bereich öffnen")
        case .importSuggestionFile:
            return Translations(
                en: "Import Suggestion File…",
                tr: "Öneri Dosyasını İçe Aktar…",
                de: "Vorschlagsdatei importieren…"
            )
        case .offlineSuggestionBadge:
            return Translations(en: "Suggestion file", tr: "Öneri dosyası", de: "Vorschlagsdatei")
        case .spaceSettingsOnGitHub:
            return Translations(
                en: "Manage space settings on GitHub…",
                tr: "Alan ayarlarını GitHub’da yönet…",
                de: "Bereichseinstellungen auf GitHub verwalten…"
            )
        case .noteStatusReviewedTooltip:
            return Translations(
                en: "Checked by a human (see version history for who and when)",
                tr: "Bir kişi tarafından incelendi (kim ve ne zaman için sürüm geçmişine bakın)",
                de: "Von einer Person geprüft (Details im Versionsverlauf)"
            )
        case .rescan:
            return Translations(en: "Rescan", tr: "Yeniden Tara", de: "Neu scannen")
        case .dismiss:
            return Translations(en: "Dismiss", tr: "Kapat", de: "Ausblenden")
        case .renderedDiff:
            return Translations(en: "Rendered", tr: "Önizleme", de: "Vorschau")
        case .lineDiff:
            return Translations(en: "Line changes", tr: "Satır farkları", de: "Zeilenänderungen")
        case .noExternalChanges:
            return Translations(
                en: "No external changes detected.",
                tr: "Dışarıdan değişiklik algılanmadı.",
                de: "Keine externen Änderungen erkannt."
            )
        case .aiPackCopied:
            return Translations(
                en: "Copied AI context pack",
                tr: "AI bağlam paketi kopyalandı",
                de: "KI-Kontextpaket kopiert"
            )
        case .conflictResolved:
            return Translations(
                en: "Two versions resolved",
                tr: "Sürüm farkı çözüldü",
                de: "Versionsunterschied gelöst"
            )
        case .versionRestored:
            return Translations(
                en: "Restored selected version",
                tr: "Seçilen sürüm geri yüklendi",
                de: "Ausgewählte Version wiederhergestellt"
            )
        case .suggestionAccepted:
            return Translations(en: "Suggestion accepted", tr: "Öneri kabul edildi", de: "Vorschlag akzeptiert")
        case .suggestionDeclined:
            return Translations(en: "Suggestion declined", tr: "Öneri reddedildi", de: "Vorschlag abgelehnt")
        case .inviteSent:
            return Translations(en: "Invitation sent", tr: "Davet gönderildi", de: "Einladung gesendet")
        case .usernameCopied:
            return Translations(en: "Username copied", tr: "Kullanıcı adı kopyalandı", de: "Benutzername kopiert")
        case .spaceSynced:
            return Translations(en: "Space synced", tr: "Ortak alan eşitlendi", de: "Bereich synchronisiert")
        case .externalChangesSynced:
            return Translations(
                en: "External changes synced",
                tr: "Harici değişiklikler eşitlendi",
                de: "Externe Änderungen synchronisiert"
            )
        case .chooseSpacesFolder:
            return Translations(
                en: "Choose Spaces Folder…",
                tr: "Ortak Alan Klasörü Seç…",
                de: "Bereichsordner wählen…"
            )
        case .localFolderLabel:
            return Translations(en: "Local folder", tr: "Yerel klasör", de: "Lokaler Ordner")
        case .notMaterializedYet:
            return Translations(
                en: "Not linked to a local folder yet",
                tr: "Henüz yerel bir klasöre bağlı değil",
                de: "Noch nicht mit einem lokalen Ordner verknüpft"
            )
        case .signInToSuggest:
            return Translations(
                en: "Sign in with your GitHub account to suggest changes",
                tr: "Öneri göndermek için GitHub hesabınızla giriş yapın",
                de: "Mit GitHub-Konto anmelden, um Änderungen vorzuschlagen"
            )
        case .alreadyInLibrary:
            return Translations(
                en: "Already in your library",
                tr: "Zaten kitaplığınızda",
                de: "Bereits in Ihrer Bibliothek"
            )
        case .roleInvited:
            return Translations(en: "Invited", tr: "Davetli", de: "Eingeladen")
        case .roleNoAccess:
            return Translations(en: "No access", tr: "Erişim yok", de: "Kein Zugriff")
        case .loadingSuggestions:
            return Translations(
                en: "Loading suggestions…",
                tr: "Öneriler yükleniyor…",
                de: "Vorschläge werden geladen…"
            )
        case .loadingPeople:
            return Translations(
                en: "Loading people…",
                tr: "Kişiler yükleniyor…",
                de: "Personen werden geladen…"
            )
        case .saveAsSeparateNote:
            return Translations(
                en: "Save as separate note",
                tr: "Ayrı not olarak kaydet",
                de: "Als eigene Notiz speichern"
            )
        case .noPreviewNotes:
            return Translations(
                en: "No notes in this space yet.",
                tr: "Bu ortak alanda henüz not yok.",
                de: "Noch keine Notizen in diesem Bereich."
            )
        }
    }
}
