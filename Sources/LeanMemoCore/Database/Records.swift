// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import GRDB

public struct Session: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case meeting, note }
    public enum Status: String, Codable, Sendable { case recording, done, interrupted }

    public static let databaseTableName = "session"

    public var id: Int64?
    public var kind: Kind
    public var appID: String?
    public var appName: String?
    public var title: String
    public var startedAt: Date
    public var endedAt: Date?
    public var status: Status
    public var folderPath: String
    public var audioFile: String?
    public var consentLineCopied: Bool

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct SessionMarker: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case pause, mute }

    public static let databaseTableName = "session_marker"

    public var id: Int64?
    public var sessionID: Int64
    public var kind: Kind
    public var startMs: Int
    public var endMs: Int?

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}

public struct Exclusion: Codable, FetchableRecord, MutablePersistableRecord, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable { case app }

    public static let databaseTableName = "exclusion"

    public var id: Int64?
    public var kind: Kind
    public var pattern: String

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
