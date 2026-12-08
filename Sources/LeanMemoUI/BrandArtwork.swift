// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The brand images the views show. The app supplies them from its bundle.
public struct BrandArtwork {
    public var appIcon: Image
    /// A template image, tinted by the view.
    public var symbol: Image

    public init(appIcon: Image, symbol: Image) {
        self.appIcon = appIcon
        self.symbol = symbol
    }
}

extension EnvironmentValues {
    @Entry public var brandArtwork: BrandArtwork?
}
