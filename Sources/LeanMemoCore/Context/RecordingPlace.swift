// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What macOS says about a permission that a switch in the settings asks for.
public enum AccessStatus: Equatable, Sendable {
    case allowed, denied, notAsked
}

/// Where the Mac was when a recording started.
public struct RecordingPlace: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// A short name such as "Valencia, Spain"; nil when macOS could not name the place.
    public var name: String?

    public init(latitude: Double, longitude: Double, name: String?) {
        self.latitude = latitude
        self.longitude = longitude
        self.name = name
    }
}

/// Finds where the Mac is. The real implementation uses Core Location and Apple's place names; tests use a stub.
public protocol LocationProviding: Sendable {
    /// Never shows a prompt.
    var status: AccessStatus { get }
    /// Asks macOS for permission to use the location while the app is in use. macOS prompts only the first time.
    func requestAccess() async -> AccessStatus
    /// One location and the name of the place. Throws when no location is found. It returns or throws promptly when its
    /// task is cancelled.
    func locate() async throws -> RecordingPlace
}
