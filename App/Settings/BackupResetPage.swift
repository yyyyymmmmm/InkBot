// Settings › Data Management. Session import is separate from importing preferences.

import SwiftUI
import UIKit

enum BackupResetPage {
    static var title: String { String(localized: "Data Management") }

    static func make(model: SettingsRootModel, actions: SettingsFileActions) -> UIViewController {
        let page = SettingsPageController(title: title, BackupResetPageView(model: model, actions: actions))
        page.view.accessibilityIdentifier = "settings.backup-reset-page"
        return page
    }
}

struct BackupResetPageView: View {
    @Bindable var model: SettingsRootModel
    let actions: SettingsFileActions

    var body: some View {
        InkBotSettingsList {
            BackupResetSection(model: model, actions: actions)
        }
        .accessibilityIdentifier("settings.backup-reset-list")
        .onAppear { actions.backupPageVisible = true }
        .onDisappear { actions.backupPageVisible = false }
    }
}

/// Export, Import, and Reset to Defaults (shared by iPhone's BackupResetPage and Mac's Hermes category).
struct BackupResetSection: View {
    @Bindable var model: SettingsRootModel
    let actions: SettingsFileActions
    var headerTitle: String? = nil

    var body: some View {
        Section {
            if DeviceWord.isMac {
                let fileButtons = HStack(spacing: dp(10)) {
                    Button("Export Settings…") { actions.export() }
                        .accessibilityIdentifier("settings.export")
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { actions.exportAnchor = $0 }
                    Button("Import Settings…") { actions.pickImport() }
                        .accessibilityIdentifier("settings.import")
                }
                let resetButton = Button("Reset to Defaults…", role: .destructive) { actions.confirmReset() }
                    .disabled(model.resetting)
                    .accessibilityIdentifier("settings.reset")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: dp(10)) { fileButtons; resetButton }.fixedSize()
                    VStack(alignment: .leading, spacing: dp(8)) { fileButtons; resetButton }.fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .inkBotMacBordered()
            } else {
                SettingsToolLink(id: "import-sessions", router: actions.router)
                Button { actions.export() } label: {
                    SettingsRowLabel(title: String(localized: "Export Settings…"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("settings.export")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { actions.exportAnchor = $0 }
                Button { actions.pickImport() } label: {
                    SettingsRowLabel(title: String(localized: "Import Settings…"), systemImage: "square.and.arrow.down")
                }
                .accessibilityIdentifier("settings.import")
            }
        } header: {
            if let headerTitle { InkBotSectionLabel { Text(headerTitle) } }
        } footer: { InkBotSectionFooter {
            if let status = model.fileStatus {
                Text(status).foregroundStyle(Color.inkBotLabel).accessibilityIdentifier("settings.file-status")
            }
        } }
        if !DeviceWord.isMac {
            Section {
                Button("Reset to Defaults…", role: .destructive) { actions.confirmReset() }
                    .disabled(model.resetting)
                    .accessibilityIdentifier("settings.reset")
            }
        }
    }
}
