// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// Whether calls are recorded by themselves, and the line that tells the others.
struct CallsStep: View {
    let state: WelcomeCallsState
    let actions: WelcomeGuideActions
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            WelcomeForm {
                Section {
                    Toggle(t("welcome.calls.auto"), isOn: Binding(get: { state.autoRecord }, set: { actions.setAutoRecord($0) }))
                } footer: {
                    Text(t("welcome.calls.auto.detail"))
                }
                Section {
                    ConsentLineRows(line: state.consentLine, title: nil, copy: actions.copyConsentLine)
                } header: {
                    Text(t("welcome.calls.tell"))
                } footer: {
                    Text(t("welcome.calls.tell.detail"))
                }
            }
            .padding(.top, 8)
        }
    }
}
