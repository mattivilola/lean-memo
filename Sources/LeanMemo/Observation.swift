// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Observation

/// Calls `apply` with the current value and again after every change to what `read` observes.
@MainActor
func observeChanges<Value>(of read: @escaping @MainActor () -> Value, apply: @escaping @MainActor (Value) -> Void) {
    let value = withObservationTracking {
        read()
    } onChange: {
        Task { @MainActor in observeChanges(of: read, apply: apply) }
    }
    apply(value)
}
