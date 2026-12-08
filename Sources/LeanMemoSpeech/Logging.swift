// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import os

/// State transitions and errors only; never transcript text, prompts or file contents.
public enum SpeechLog {
    public static let worker = Logger(subsystem: AppIdentity.bundleIdentifier, category: "worker")
    public static let queue = Logger(subsystem: AppIdentity.bundleIdentifier, category: "queue")
}
