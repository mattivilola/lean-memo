// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// Opening at login, updates, and the shortcuts that work in every app.
struct FinishingStep: View {
    let state: WelcomeGuideState
    let actions: WelcomeGuideActions
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            WelcomeForm {
                Section {
                    OpenAtLoginRows(
                        state: state.openAtLogin, setOpenAtLogin: actions.setOpenAtLogin,
                        openLoginItemsSettings: actions.openLoginItemsSettings)
                    if state.updates.isAvailable {
                        AutomaticUpdatesRows(state: state.updates, setAutomaticUpdates: actions.setAutomaticUpdates)
                    }
                }
                Section(t("welcome.finishing.shortcuts")) {
                    ForEach(state.shortcuts, id: \.action) { shortcut in
                        LabeledContent(t(shortcut.action.titleKey)) {
                            Text(shortcut.display ?? t("welcome.finishing.unavailable")).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Spacer()
                        Button(t("welcome.finishing.change"), action: actions.showShortcutSettings).secondaryButton()
                    }
                }
            }
            .padding(.top, 8)
        }
    }
}
