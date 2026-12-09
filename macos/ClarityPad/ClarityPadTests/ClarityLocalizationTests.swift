import Combine
import XCTest

final class ClarityLocalizationTests: XCTestCase {

    // MARK: - AppLanguage Metadata & Codable

    func testAppLanguageCasesRawValuesAndDisplayNames() {
        XCTAssertEqual(AppLanguage.allCases, [.english, .turkish, .german])
        XCTAssertEqual(AppLanguage.english.rawValue, "en")
        XCTAssertEqual(AppLanguage.turkish.rawValue, "tr")
        XCTAssertEqual(AppLanguage.german.rawValue, "de")

        XCTAssertEqual(AppLanguage.english.displayName, "English")
        XCTAssertEqual(AppLanguage.turkish.displayName, "Türkçe")
        XCTAssertEqual(AppLanguage.german.displayName, "Deutsch")

        for language in AppLanguage.allCases {
            XCTAssertEqual(language.id, language.rawValue)
        }
    }

    func testAppLanguageCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for language in AppLanguage.allCases {
            let data = try encoder.encode(language)
            let decoded = try decoder.decode(AppLanguage.self, from: data)
            XCTAssertEqual(decoded, language)
        }
    }

    // MARK: - UserDefaults Persistence & Live Updates

    func testDefaultsPersistenceFallbackAndLiveNotifications() throws {
        let suite = try TemporaryDefaults("ClarityL10n")
        defer { suite.remove() }
        let defaults = suite.defaults

        XCTAssertEqual(ClarityL10n.defaultsKey, "ClarityPad.appLanguage")

        // Fresh install defaults to English.
        let fresh = ClarityL10n(defaults: defaults)
        XCTAssertEqual(fresh.language, .english)

        // Unknown / empty stored values safely fall back to English.
        defaults.set("fr", forKey: ClarityL10n.defaultsKey)
        XCTAssertEqual(ClarityL10n(defaults: defaults).language, .english)
        defaults.set("", forKey: ClarityL10n.defaultsKey)
        XCTAssertEqual(ClarityL10n(defaults: defaults).language, .english)

        // Live switching updates defaults immediately and emits ObservableObject change.
        var changeCount = 0
        var publishedLanguages: [AppLanguage] = []
        let willChangeCancellable = fresh.objectWillChange.sink { _ in
            changeCount += 1
        }
        let publishedCancellable = fresh.$language.sink { lang in
            publishedLanguages.append(lang)
        }
        defer {
            willChangeCancellable.cancel()
            publishedCancellable.cancel()
        }

        fresh.language = .turkish
        XCTAssertEqual(changeCount, 1)
        XCTAssertEqual(defaults.string(forKey: ClarityL10n.defaultsKey), "tr")
        XCTAssertEqual(ClarityL10n(defaults: defaults).language, .turkish)

        // Calling setLanguage with the already active language emits no redundant update.
        fresh.setLanguage(.turkish)
        XCTAssertEqual(changeCount, 1)

        fresh.language = .german
        XCTAssertEqual(changeCount, 2)
        XCTAssertEqual(defaults.string(forKey: ClarityL10n.defaultsKey), "de")
        XCTAssertEqual(ClarityL10n(defaults: defaults).language, .german)
        XCTAssertEqual(publishedLanguages, [.english, .turkish, .german])
    }

    // MARK: - Exhaustive Key Completeness

    func testAllKeysHaveNonEmptyTranslationsInAllLanguages() {
        for key in ClarityL10n.Key.allCases {
            for language in AppLanguage.allCases {
                let value = ClarityL10n.string(for: key, language: language)
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Missing translation for key \(key.rawValue) in \(language.rawValue)"
                )
            }
        }
    }

    func testRepresentativeSettingsAndWorkspaceStringsAcrossLanguages() throws {
        let suite = try TemporaryDefaults("ClarityL10nStrings")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        XCTAssertEqual(l10n[.settingsGeneral], "General")
        XCTAssertEqual(l10n[.settingsFonts], "Fonts")
        XCTAssertEqual(l10n[.language], "Language")
        XCTAssertEqual(l10n[.allNotes], "All Notes")
        XCTAssertEqual(l10n[.searchNotesPlaceholder], "Search notes…")
        XCTAssertEqual(l10n[.findInNotePlaceholder], "Find in note…")
        XCTAssertEqual(l10n[.viewModeHelp], "Toggle Split View (⌘E)")
        XCTAssertEqual(l10n[.unlinkFromLibrary], "Unlink from Library")

        l10n.language = .turkish
        XCTAssertEqual(l10n[.settingsGeneral], "Genel")
        XCTAssertEqual(l10n[.settingsFonts], "Yazı Tipleri")
        XCTAssertEqual(l10n[.language], "Dil")
        XCTAssertEqual(l10n[.allNotes], "Tüm Notlar")
        XCTAssertEqual(l10n[.searchNotesPlaceholder], "Notlarda ara…")
        XCTAssertEqual(l10n[.findInNotePlaceholder], "Notta bul…")
        XCTAssertEqual(l10n[.reader], "Okuyucu")
        XCTAssertEqual(l10n[.split], "Bölünmüş")
        XCTAssertEqual(l10n[.editor], "Düzenleyici")
        XCTAssertEqual(l10n[.viewModeHelp], "Bölünmüş Görünümü Aç/Kapat (⌘E)")
        XCTAssertEqual(l10n[.unlinkFromLibrary], "Kitaplıktan Kaldır")

        l10n.language = .german
        XCTAssertEqual(l10n[.settingsGeneral], "Allgemein")
        XCTAssertEqual(l10n[.settingsFonts], "Schriften")
        XCTAssertEqual(l10n[.language], "Sprache")
        XCTAssertEqual(l10n[.allNotes], "Alle Notizen")
        XCTAssertEqual(l10n[.searchNotesPlaceholder], "Notizen durchsuchen…")
        XCTAssertEqual(l10n[.findInNotePlaceholder], "In Notiz suchen…")
        XCTAssertEqual(l10n[.reader], "Leser")
        XCTAssertEqual(l10n[.split], "Geteilt")
        XCTAssertEqual(l10n[.editor], "Editor")
        XCTAssertEqual(l10n[.viewModeHelp], "Geteilte Ansicht umschalten (⌘E)")
        XCTAssertEqual(l10n[.unlinkFromLibrary], "Aus Bibliothek entfernen")
    }

    // MARK: - Pluralization & Parameterized Helpers

    func testNotesCountPluralizationPerLanguage() throws {
        let suite = try TemporaryDefaults("ClarityL10nNotesCount")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        XCTAssertEqual(l10n.notesCount(0), "0 notes")
        XCTAssertEqual(l10n.notesCount(1), "1 note")
        XCTAssertEqual(l10n.notesCount(12), "12 notes")

        l10n.language = .turkish
        XCTAssertEqual(l10n.notesCount(0), "0 not")
        XCTAssertEqual(l10n.notesCount(1), "1 not")
        XCTAssertEqual(l10n.notesCount(12), "12 not")

        l10n.language = .german
        XCTAssertEqual(l10n.notesCount(0), "0 Notizen")
        XCTAssertEqual(l10n.notesCount(1), "1 Notiz")
        XCTAssertEqual(l10n.notesCount(12), "12 Notizen")
    }

    func testImportedFilesPluralizationAndDepthTitles() throws {
        let suite = try TemporaryDefaults("ClarityL10nHelpers")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        XCTAssertEqual(l10n.importedFiles(1), "Imported 1 file")
        XCTAssertEqual(l10n.importedFiles(4), "Imported 4 files")
        XCTAssertEqual(l10n.tocDepthTitle(for: 6), "All Headings")
        XCTAssertEqual(l10n.tocDepthTitle(for: 2), "Up to H2")
        XCTAssertEqual(l10n.noHeadingsUpTo(3), "No headings up to H3")
        XCTAssertEqual(l10n.dateGroupTitle(rawKey: "Yesterday"), "Yesterday")

        l10n.language = .turkish
        XCTAssertEqual(l10n.importedFiles(1), "1 dosya içe aktarıldı")
        XCTAssertEqual(l10n.importedFiles(4), "4 dosya içe aktarıldı")
        XCTAssertEqual(l10n.tocDepthTitle(for: 6), "Tüm Başlıklar")
        XCTAssertEqual(l10n.tocDepthTitle(for: 2), "H2’ye Kadar")
        XCTAssertEqual(l10n.tocDepthTitle(for: 3), "H3’e Kadar")
        XCTAssertEqual(l10n.noHeadingsUpTo(3), "H3’e kadar başlık yok")
        XCTAssertEqual(l10n.dateGroupTitle(rawKey: "Yesterday"), "Dün")
        XCTAssertEqual(l10n.fontNotInstalled("CustomFont"), "CustomFont (yüklü değil)")

        l10n.language = .german
        XCTAssertEqual(l10n.importedFiles(1), "1 Datei importiert")
        XCTAssertEqual(l10n.importedFiles(4), "4 Dateien importiert")
        XCTAssertEqual(l10n.tocDepthTitle(for: 6), "Alle Überschriften")
        XCTAssertEqual(l10n.tocDepthTitle(for: 2), "Bis H2")
        XCTAssertEqual(l10n.noHeadingsUpTo(3), "Keine Überschriften bis H3")
        XCTAssertEqual(l10n.dateGroupTitle(rawKey: "Yesterday"), "Gestern")
        XCTAssertEqual(l10n.fontNotInstalled("CustomFont"), "CustomFont (nicht installiert)")
    }

    func testCopiedSummaryFormattingAcrossLanguages() throws {
        let suite = try TemporaryDefaults("ClarityL10nClipboard")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        XCTAssertEqual(
            l10n.copiedSummary(characters: 1, words: 1, locale: Locale(identifier: "en_US")),
            "Copied 1 character"
        )
        XCTAssertEqual(
            l10n.copiedSummary(characters: 1234, words: 210, locale: Locale(identifier: "en_US")),
            "Copied 1,234 characters · 210 words"
        )

        l10n.language = .turkish
        XCTAssertEqual(
            l10n.copiedSummary(characters: 1234, words: 210, locale: Locale(identifier: "tr_TR")),
            "1.234 karakter kopyalandı · 210 kelime"
        )

        l10n.language = .german
        XCTAssertEqual(
            l10n.copiedSummary(characters: 1234, words: 210, locale: Locale(identifier: "de_DE")),
            "1.234 Zeichen kopiert · 210 Wörter"
        )
        XCTAssertEqual(
            l10n.copiedSummary(for: "Hello world", locale: Locale(identifier: "de_DE")),
            "11 Zeichen kopiert · 2 Wörter"
        )
    }

    func testTimestampFormattingUndoMessagesAndTurkishUppercasing() throws {
        let suite = try TemporaryDefaults("ClarityL10nTimestampUndo")
        defer { suite.remove() }
        let l10n = ClarityL10n(defaults: suite.defaults)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_796_126_400) // 2026-12-01 12:00:00 UTC
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!

        XCTAssertEqual(l10n.formatTimestamp(yesterday, relativeTo: now, calendar: calendar), "Yesterday")
        XCTAssertEqual(
            l10n.localizedUndoMessage(kindRawValue: "deleteNote", rawMessage: "Note \u{201C}Quantum\u{201D} deleted."),
            "Note \u{201C}Quantum\u{201D} deleted."
        )

        l10n.language = .turkish
        XCTAssertEqual(l10n.formatTimestamp(yesterday, relativeTo: now, calendar: calendar), "Dün")
        XCTAssertEqual(l10n.uppercased(l10n.dateGroupTitle(rawKey: "Previous 7 Days")), "ÖNCEKİ 7 GÜN")
        XCTAssertEqual(l10n.uppercased(l10n.dateGroupTitle(rawKey: "Older")), "DAHA ESKİ")
        XCTAssertEqual(
            l10n.localizedUndoMessage(kindRawValue: "deleteNote", rawMessage: "Note \u{201C}Quantum\u{201D} deleted."),
            "\u{201C}Quantum\u{201D} silindi"
        )
        XCTAssertEqual(
            l10n.localizedUndoMessage(kindRawValue: "unlinkNote", rawMessage: "Removed \u{201C}README\u{201D} from library."),
            "\u{201C}README\u{201D} kitaplıktan kaldırıldı"
        )
        XCTAssertEqual(l10n.removedFromLibrary("Notes"), "\u{201C}Notes\u{201D} kitaplıktan kaldırıldı")

        l10n.language = .german
        XCTAssertEqual(l10n.formatTimestamp(yesterday, relativeTo: now, calendar: calendar), "Gestern")
        XCTAssertEqual(
            l10n.localizedUndoMessage(kindRawValue: "deleteFolder", rawMessage: "Folder \u{201C}Physics\u{201D} deleted."),
            "\u{201E}Physics\u{201C} gelöscht"
        )
        XCTAssertEqual(
            l10n.localizedUndoMessage(kindRawValue: "unlinkNote", rawMessage: "Removed \u{201C}README\u{201D} from library."),
            "\u{201E}README\u{201C} aus Bibliothek entfernt"
        )
        XCTAssertEqual(l10n.removedFromLibrary("Notes"), "\u{201E}Notes\u{201C} aus Bibliothek entfernt")
        XCTAssertEqual(l10n.localizedUndoMessage(kindRawValue: "deleteNote", rawMessage: "Removed 3 notes from library."), "3 Notizen aus Bibliothek entfernt.")
        XCTAssertEqual(l10n[.unlinkNote], "Verknüpfung aufheben")

        l10n.language = .english
        XCTAssertEqual(l10n[.unlinkNote], "Unlink")
        XCTAssertEqual(l10n.unlinkNotesCount(3), "Unlink 3 Notes")

        l10n.language = .turkish
        XCTAssertEqual(l10n[.unlinkNote], "Bağlantıyı Kopar")
        XCTAssertEqual(l10n.localizedUndoMessage(kindRawValue: "deleteNote", rawMessage: "Removed 3 notes from library."), "3 not kitaplıktan kaldırıldı.")

        // Create PDF & Settings localized labels across EN / TR / DE
        XCTAssertEqual(ClarityL10n.string(for: .createPDF, language: .english), "Create PDF")
        XCTAssertEqual(ClarityL10n.string(for: .createPDF, language: .turkish), "PDF Oluştur")
        XCTAssertEqual(ClarityL10n.string(for: .createPDF, language: .german), "PDF erstellen")
        XCTAssertEqual(ClarityL10n.string(for: .settings, language: .english), "Settings")
        XCTAssertEqual(ClarityL10n.string(for: .settings, language: .turkish), "Ayarlar")
        XCTAssertEqual(ClarityL10n.string(for: .settings, language: .german), "Einstellungen")
        XCTAssertEqual(ClarityL10n.string(for: .settingsShortcutHelp, language: .english), "Settings (⌘,)")
        XCTAssertEqual(ClarityL10n.string(for: .settingsShortcutHelp, language: .turkish), "Ayarlar (⌘,)")
        XCTAssertEqual(ClarityL10n.string(for: .settingsShortcutHelp, language: .german), "Einstellungen (⌘,)")
    }
}
