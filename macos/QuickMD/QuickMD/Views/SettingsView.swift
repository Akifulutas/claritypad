import SwiftUI
import UniformTypeIdentifiers

/// Settings window (⌘,): general behaviour, library & reading preferences, and document fonts.
struct SettingsView: View {
    /// Remembered by identifier (`SettingsTab`). Map removed tabs cleanly to `.general`.
    @AppStorage(SettingsTab.defaultsKey) private var selectedTab: SettingsTab = SettingsTab.initial(in: .standard)
    @ObservedObject private var l10n = ClarityL10n.shared

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsView()
                .tabItem { Label(l10n[.settingsGeneral], systemImage: "gearshape") }
                .tag(SettingsTab.general)
            FontPickerView()
                .tabItem { Label(l10n[.settingsFonts], systemImage: "textformat") }
                .tag(SettingsTab.fonts)
        }
        .onAppear {
            if selectedTab == .themes || selectedTab == .editor {
                selectedTab = .general
            }
        }
    }
}

// MARK: - General

/// Settings → General: interface language, local library folder management,
/// and Reader/Split & math options.
struct GeneralSettingsView: View {
    @ObservedObject private var library = LibraryStore.shared
    @ObservedObject private var l10n = ClarityL10n.shared

    private var syncScrollBinding: Binding<Bool> {
        Binding(
            get: { library.index.ui.syncScrollEnabled },
            set: { newValue in
                if library.index.ui.syncScrollEnabled != newValue {
                    library.toggleSyncScroll()
                }
            }
        )
    }

    private var mathAlignmentBinding: Binding<LibraryMathAlignMode> {
        Binding(
            get: { library.index.ui.mathAlignMode },
            set: { newValue in
                if library.index.ui.mathAlignMode != newValue {
                    library.cycleMathAlignment()
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    Picker(l10n[.appLanguage], selection: $l10n.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.displayName).tag(language)
                        }
                    }
                } header: {
                    sectionHeader(l10n[.language])
                } footer: {
                    sectionFooter(l10n[.languageFooter])
                }

                Section {
                    LabeledContent(l10n[.libraryFolder]) {
                        Text(library.rootDisplayPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    HStack(spacing: 8) {
                        Button(l10n[.chooseFolder]) {
                            _ = library.chooseLocalRootFolder()
                        }
                        Button(l10n[.importFolder]) {
                            importFolder()
                        }
                        Button(l10n[.reload]) {
                            library.reloadFromDisk()
                        }
                        Button(l10n[.revealInFinder]) {
                            library.revealRootFolderInFinder()
                        }
                    }
                    .controlSize(.small)
                } header: {
                    sectionHeader(l10n[.localLibrary])
                }

                Section {
                    Toggle(l10n[.syncScrollInSplitView], isOn: syncScrollBinding)
                    Picker(l10n[.displayMathAlignment], selection: mathAlignmentBinding) {
                        Text(l10n[.alignCenter]).tag(LibraryMathAlignMode.center)
                        Text(l10n[.alignLeft]).tag(LibraryMathAlignMode.left)
                    }
                } header: {
                    sectionHeader(l10n[.readerAndMath])
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 450, height: 345)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(.secondary)
    }

    private func sectionFooter(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundColor(.secondary)
    }

    private func importFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = l10n[.importPrompt]
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            let targetId = library.activeTargetFolderId()
            Task {
                _ = await library.importURLs(panel.urls, intoFolderId: targetId, selectLastImported: true)
            }
        }
    }
}
