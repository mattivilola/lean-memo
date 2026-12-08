// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

public enum ConsentLanguage: String, CaseIterable, Sendable {
    case english, finnish, spanish
}

public enum ConsentLine {
    public static func text(for language: ConsentLanguage) -> String {
        switch language {
        case .english: "Heads-up: I'm keeping a private local transcript of this call for my own notes."
        case .finnish: "Tiedoksi: tallennan tästä puhelusta yksityisen, paikallisen litteraatin omia muistiinpanojani varten."
        case .spanish: "Aviso: guardo una transcripción privada y local de esta llamada para mis propias notas."
        }
    }
}
