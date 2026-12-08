// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// Where the files go, that they are not encrypted, and whether FileVault protects the disk.
struct FolderStep: View {
    let state: WelcomeFolderState
    let actions: WelcomeGuideActions
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            WelcomeForm {
                FolderSection(
                    folderPath: state.folderPath, isCloudSynced: state.isCloudSynced, canChange: state.canChangeFolder,
                    isMoving: state.isMoving, change: actions.changeFolder, showInFinder: actions.showFolderInFinder)
                fileVault
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var fileVault: some View {
        switch state.fileVault {
        case .unknown:
            EmptyView()
        case .on:
            Section {
                Label {
                    Text(t("welcome.folder.fileVault.on"))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                }
            }
        case .off:
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Label {
                        Text(t("welcome.folder.fileVault.off")).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                    }
                    Spacer(minLength: 8)
                    Button(t("welcome.permissions.openSettings"), action: actions.openFileVaultSettings).secondaryButton()
                }
            }
        }
    }
}
