// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import os

/// State transitions and errors only; never titles, file contents or transcripts.
public enum AppLog {
    public static let app = Logger(subsystem: AppIdentity.bundleIdentifier, category: "app")
}
