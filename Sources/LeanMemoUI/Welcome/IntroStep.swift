// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// What Lean Memo is, in three points.
struct IntroStep: View {
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .center) {
            VStack(alignment: .leading, spacing: 26) {
                WelcomePoint(symbol: "waveform", title: t("welcome.intro.record.title"), detail: t("welcome.intro.record.detail"))
                WelcomePoint(symbol: "captions.bubble", title: t("welcome.intro.text.title"), detail: t("welcome.intro.text.detail"))
                WelcomePoint(symbol: "lock", title: t("welcome.intro.private.title"), detail: t("welcome.intro.private.detail"))
            }
            .frame(width: 460, alignment: .leading)
        }
    }
}
