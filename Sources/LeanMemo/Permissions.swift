// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AVFoundation
import LeanMemoCore
import LeanMemoUI

extension PermissionStatus {
    init(_ access: AccessStatus) {
        switch access {
        case .allowed: self = .allowed
        case .denied: self = .denied
        case .notAsked: self = .notAsked
        }
    }

    /// What macOS says about microphone access.
    static var microphone: PermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }
}
