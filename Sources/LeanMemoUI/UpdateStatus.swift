// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the menu-bar views know about updates.
public struct UpdateStatus: Equatable, Sendable {
    /// This build has an updater. A community build does not.
    public var canCheck: Bool
    /// The version of an update that is waiting for the person to look at it.
    public var availableVersion: String?

    public init(canCheck: Bool, availableVersion: String? = nil) {
        self.canCheck = canCheck
        self.availableVersion = availableVersion
    }
}

/// The setting for checking automatically, as the General pane shows it.
public struct AutomaticUpdatesState: Equatable, Sendable {
    /// False in a build without an updater: the toggle is off and disabled, and a line says why.
    public var isAvailable: Bool
    public var isOn: Bool

    public init(isAvailable: Bool, isOn: Bool) {
        self.isAvailable = isAvailable
        self.isOn = isOn
    }
}
