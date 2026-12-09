// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore

extension Strings {
    /// What to tell the person about a failed call to the AI.
    func message(for error: AIError) -> String {
        switch error {
        case .invalidAddress: self("ai.error.invalidAddress")
        case .unauthorized: self("ai.error.unauthorized")
        case .notFound: self("ai.error.notFound")
        case .rateLimited: self("ai.error.rateLimited")
        case .offline: self("ai.error.offline")
        case .timedOut: self("ai.error.timedOut")
        case .declined: self("ai.error.declined")
        case .cutOff: self("ai.error.cutOff")
        case .badAnswer: self("ai.error.badAnswer")
        case .tooLong: self("ai.error.tooLong")
        case .keyNotSaved: self("ai.error.keyNotSaved")
        case .toolNotFound(let kind): self("ai.error.toolNotFound", kind.toolName)
        case .notSignedIn(.codex): self("ai.error.notSignedIn.codex")
        case .notSignedIn(.antigravity): self("ai.error.notSignedIn.antigravity")
        case .notSignedIn(.server): self("ai.error.unauthorized")
        case .toolFailed(let kind, let message?): self("ai.error.toolFailedMessage", kind.toolName, message)
        case .toolFailed(let kind, nil): self("ai.error.toolFailed", kind.toolName)
        case .modelNotListed(let model): self("ai.error.modelNotListed", model)
        case .unexpected(let status, let message?): self("ai.error.statusMessage", status, message)
        case .unexpected(let status, nil): self("ai.error.status", status)
        }
    }
}
