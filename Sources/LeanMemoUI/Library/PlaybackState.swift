// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Observation

/// What the player is doing right now. The app updates it only while the Library window is visible.
@MainActor @Observable
public final class PlaybackState {
    public enum Balance: String, CaseIterable, Sendable {
        case both, me, others
    }

    public static let speeds: [Double] = [0.75, 1, 1.25, 1.5, 2]

    /// The session whose audio the player holds, or nil.
    public private(set) var sessionID: Int64?
    public private(set) var isPlaying: Bool
    public private(set) var position: TimeInterval
    public private(set) var duration: TimeInterval
    public private(set) var speed: Double
    public private(set) var balance: Balance
    /// The paragraph being played, or nil before anything was played. Changes only when playback moves to another paragraph.
    public private(set) var currentParagraphID: Int64?

    @ObservationIgnored private var paragraphStarts: [Int] = []
    @ObservationIgnored private var paragraphIDs: [Int64] = []

    public init(
        sessionID: Int64? = nil, isPlaying: Bool = false, position: TimeInterval = 0, duration: TimeInterval = 0, speed: Double = 1,
        balance: Balance = .both, paragraphs: [TranscriptParagraph] = []
    ) {
        self.sessionID = sessionID
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.speed = speed
        self.balance = balance
        setParagraphs(paragraphs)
    }

    /// The transcript the playhead is followed through. Call it whenever the selected transcript changes.
    public func setParagraphs(_ paragraphs: [TranscriptParagraph]) {
        paragraphStarts = paragraphs.map(\.startMs)
        paragraphIDs = paragraphs.map(\.id)
        currentParagraphID = currentParagraph()
    }

    public func update(sessionID: Int64?, isPlaying: Bool, position: TimeInterval, duration: TimeInterval) {
        if self.sessionID != sessionID { self.sessionID = sessionID }
        if self.isPlaying != isPlaying { self.isPlaying = isPlaying }
        if self.position != position { self.position = position }
        if self.duration != duration { self.duration = duration }
        let current = currentParagraph()
        if currentParagraphID != current { currentParagraphID = current }
    }

    public func setSpeed(_ speed: Double) {
        if self.speed != speed { self.speed = speed }
    }

    public func setBalance(_ balance: Balance) {
        if self.balance != balance { self.balance = balance }
    }

    /// The last paragraph that starts at or before the playhead; nil until playback has started.
    private func currentParagraph() -> Int64? {
        guard sessionID != nil, isPlaying || position > 0, let first = paragraphStarts.first else { return nil }
        let milliseconds = Int(position * 1000)
        guard milliseconds >= first else { return paragraphIDs[0] }
        var (low, high) = (0, paragraphStarts.count)
        while low < high {
            let middle = (low + high) / 2
            if paragraphStarts[middle] <= milliseconds { low = middle + 1 } else { high = middle }
        }
        return paragraphIDs[low - 1]
    }
}
