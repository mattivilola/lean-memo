// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The speech model download, and the language of the calls. The download goes on when the person moves on.
struct ModelStep: View {
    let state: TranscriptionPaneState
    let actions: TranscriptionPaneActions
    @Environment(\.locale) private var locale
    private let t = Strings()

    var body: some View {
        StepContainer(alignment: .top) {
            VStack(spacing: 4) {
                StepIntro(text: t("welcome.model.intro", WholeMegabytes.string(state.modelBytes, locale: locale)))
                    .padding(.top, 12)
                WelcomeForm {
                    SpeechModelSection(state: state, actions: actions, showsHint: false, canDelete: false)
                    LanguageSection(language: state.language, setLanguage: actions.setLanguage)
                }
            }
        }
    }
}
