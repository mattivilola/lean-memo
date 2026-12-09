// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import LeanMemoUI
import Observation

/// What macOS says about the Location and Calendar permissions, and the switches that ask for them. A permission is asked for only
/// when its switch is turned on, never at launch.
@MainActor @Observable
final class ContextAccess {
    private(set) var location: PermissionStatus
    private(set) var calendar: PermissionStatus

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let locationProvider: any LocationProviding
    @ObservationIgnored private let calendarProvider: any CalendarReading

    init(settings: AppSettings, location: any LocationProviding, calendar: any CalendarReading) {
        self.settings = settings
        locationProvider = location
        calendarProvider = calendar
        self.location = PermissionStatus(location.status)
        self.calendar = PermissionStatus(calendar.status)
    }

    /// The person may have changed a permission in System Settings.
    func refresh() {
        location = PermissionStatus(locationProvider.status)
        calendar = PermissionStatus(calendarProvider.status)
    }

    /// Saves the choice, and when it is on asks macOS for the permission. A permission that was refused before stays refused: macOS
    /// asks only once, and the person is sent to System Settings.
    func setSaveLocation(_ isOn: Bool) async {
        settings.saveLocation = isOn
        guard isOn else { return }
        location = PermissionStatus(await locationProvider.requestAccess())
    }

    func setUseCalendar(_ isOn: Bool) async {
        settings.useCalendar = isOn
        guard isOn else { return }
        calendar = PermissionStatus(await calendarProvider.requestAccess())
    }
}
