// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Where a screenshot goes: into the folder of the session being recorded, otherwise into `Screenshots/<month>`.
public struct ScreenshotPlan: Equatable, Sendable {
    /// The session being recorded.
    public struct ActiveSession: Equatable, Sendable {
        public var id: Int64
        /// The session folder, relative to the storage root.
        public var folderPath: String
        public var startedAt: Date

        public init(id: Int64, folderPath: String, startedAt: Date) {
            self.id = id
            self.folderPath = folderPath
            self.startedAt = startedAt
        }
    }

    public var sessionID: Int64?
    /// The file, relative to the storage root.
    public var relativePath: String
    /// Milliseconds from the start of the session; nil outside a recording.
    public var offsetMs: Int?

    /// The folder the file goes into, relative to the storage root.
    public static func directory(now: Date, session: ActiveSession?, calendar: Calendar) -> String {
        if let session { return session.folderPath }
        let parts = calendar.dateComponents([.year, .month], from: now)
        return "\(StorageLocation.screenshotsName)/" + String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// - Parameter existingNames: The file names already in `directory(now:session:calendar:)`. A name that is taken gets
    ///   a counter: `-2`, `-3` and so on.
    public static func make(now: Date, session: ActiveSession?, existingNames: Set<String>, calendar: Calendar) -> ScreenshotPlan {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let time = String(format: "%02d%02d%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let stem = session != nil
            ? "screenshot-\(time)"
            : String(format: "%04d-%02d-%02d ", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0) + time
        var name = "\(stem).heic"
        var counter = 2
        while existingNames.contains(name) {
            name = "\(stem)-\(counter).heic"
            counter += 1
        }
        return ScreenshotPlan(
            sessionID: session?.id,
            relativePath: directory(now: now, session: session, calendar: calendar) + "/" + name,
            offsetMs: session.map { max(Int((now.timeIntervalSince($0.startedAt) * 1000).rounded()), 0) })
    }
}
