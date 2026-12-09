// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Why a call to the connected AI did not give an answer. Each case has its own message for the person.
public enum AIError: Error, Equatable, Sendable {
    /// The address is not `https`, or `http` on this Mac.
    case invalidAddress
    /// The server did not accept the API key (401).
    case unauthorized
    /// There is no such model, or the address is wrong (404).
    case notFound
    /// A rate limit, or no credit left (429).
    case rateLimited
    case offline
    case timedOut
    /// The model declined to answer.
    case declined
    /// The answer was cut off before it was complete.
    case cutOff
    /// The answer is not the JSON that was asked for.
    case badAnswer
    /// The transcript is longer than what is sent in one request.
    case tooLong
    /// The API key could not be kept in the Keychain.
    case keyNotSaved
    /// The server lists its models, and this one is not among them.
    case modelNotListed(String)
    /// The subscription tool is not installed where Lean Memo looks, or could not be started.
    case toolNotFound(AIProviderKind)
    /// The subscription tool is not signed in to the person's account.
    case notSignedIn(AIProviderKind)
    /// The subscription tool ended without an answer, with its own words for why when it gave any.
    case toolFailed(AIProviderKind, message: String?)
    /// Any other status, with the server's own message when it gave one.
    case unexpected(status: Int, message: String?)
}
