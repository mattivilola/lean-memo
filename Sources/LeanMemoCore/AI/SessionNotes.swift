// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

/// What the AI wrote about a meeting. A point's `startMs` is where in the recording it comes from, if the AI could tell. Notes written
/// before the full template existed have no title, participants, topics, companies or place, and decode with those empty.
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
        /// The date or deadline as it was said, such as "by Friday".
        public var due: String?
        public var startMs: Int?

        public init(text: String, owner: String?, due: String? = nil, startMs: Int?) {
            self.text = text
            self.owner = owner
            self.due = due
            self.startMs = startMs
        }
    }

    public struct Participant: Codable, Equatable, Sendable {
        public var name: String
        /// The company or role, when it is known.
        public var detail: String?

        public init(name: String, detail: String?) {
            self.name = name
            self.detail = detail
        }
    }

    public struct Topic: Codable, Equatable, Sendable {
        public var title: String
        public var summary: String
        public var startMs: Int?

        public init(title: String, summary: String, startMs: Int?) {
            self.title = title
            self.summary = summary
            self.startMs = startMs
        }
    }

    /// A short title for the recording, when its content gives one.
    public var title: String?
    public var summary: String
    public var participants: [Participant]
    public var topics: [Topic]
    public var decisions: [Point]
    public var actionItems: [ActionItem]
    public var openQuestions: [Point]
    /// The companies and products that were mentioned.
    public var companies: [String]
    /// The place of the meeting when the conversation or a screenshot says it.
    public var placeMentioned: String?

    public init(
        title: String? = nil, summary: String, participants: [Participant] = [], topics: [Topic] = [], decisions: [Point],
        actionItems: [ActionItem], openQuestions: [Point], companies: [String] = [], placeMentioned: String? = nil
    ) {
        self.title = title
        self.summary = summary
        self.participants = participants
        self.topics = topics
        self.decisions = decisions
        self.actionItems = actionItems
        self.openQuestions = openQuestions
        self.companies = companies
        self.placeMentioned = placeMentioned
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        participants = try container.decodeIfPresent([Participant].self, forKey: .participants) ?? []
        topics = try container.decodeIfPresent([Topic].self, forKey: .topics) ?? []
        decisions = try container.decode([Point].self, forKey: .decisions)
        actionItems = try container.decode([ActionItem].self, forKey: .actionItems)
        openQuestions = try container.decode([Point].self, forKey: .openQuestions)
        companies = try container.decodeIfPresent([String].self, forKey: .companies) ?? []
        placeMentioned = try container.decodeIfPresent(String.self, forKey: .placeMentioned)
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
