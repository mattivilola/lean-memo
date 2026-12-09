// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

/// What the AI wrote about a meeting. A point's `startMs` is where in the recording it comes from, if the AI could tell.
public struct NotesContent: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var text: String
        public var startMs: Int?

        public init(text: String, startMs: Int?) {
            self.text = text
            self.startMs = startMs
        }
    }

    public struct ActionItem: Codable, Equatable, Sendable {
        public var text: String
        /// Nil unless the transcript says who.
        public var owner: String?
        public var startMs: Int?

        public init(text: String, owner: String?, startMs: Int?) {
            self.text = text
            self.owner = owner
            self.startMs = startMs
        }
    }

    public var summary: String
    public var decisions: [Point]
    public var actionItems: [ActionItem]
    public var openQuestions: [Point]

    public init(summary: String, decisions: [Point], actionItems: [ActionItem], openQuestions: [Point]) {
        self.summary = summary
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
    }
}

/// The notes of one meeting with where they were written: the model and the server that received the text.
public struct SessionNotes: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "note"

    public var sessionID: Int64
    public var content: NotesContent
    public var model: String
    public var endpointHost: String
    public var isLocal: Bool
    public var createdAt: Date

    public init(sessionID: Int64, content: NotesContent, model: String, endpointHost: String, isLocal: Bool, createdAt: Date) {
        self.sessionID = sessionID
        self.content = content
        self.model = model
        self.endpointHost = endpointHost
        self.isLocal = isLocal
        self.createdAt = createdAt
    }

    public var source: AISource {
        AISource(model: model, host: endpointHost, isLocal: isLocal)
    }
}
