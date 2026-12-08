// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The licence, shown only in the official build while there is none. After activating it shows what is licensed.
struct LicenseStep: View {
    let state: LicensePaneState
    let actions: LicensePaneActions
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            VStack(spacing: 4) {
                if state.form == .unlicensed {
                    StepIntro(text: t("welcome.license.intro")).padding(.top, 12)
                }
                WelcomeForm {
                    LicenseSections(state: state, actions: actions)
                }
                .padding(.top, state.form == .unlicensed ? 0 : 8)
            }
        }
    }
}
