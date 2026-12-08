// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import SwiftUI
@testable import LeanMemoUI

/// The brand images from the repository's `branding` folder, for rendering views outside the app.
@MainActor let testArtwork: BrandArtwork? = {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard let icon = NSImage(contentsOf: root.appending(path: "branding/approved/crt-family/lean-memo/icon-256.png")),
        let glyph = NSImage(contentsOf: root.appending(path: "branding/approved/menubar/idle.pdf"))
    else { return nil }
    return BrandArtwork(appIcon: Image(nsImage: icon), symbol: Image(nsImage: glyph))
}()
