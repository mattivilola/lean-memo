// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore

public enum WelcomeStep: String, CaseIterable, Sendable {
    case intro, visibility, permissions, folder, model, calls, finishing, license, ready

    var titleKey: String { "welcome.\(rawValue).title" }
}

/// The steps of the welcome guide for one opening of the guide, and the one it is on.
public struct WelcomeFlow: Equatable, Sendable {
    public let steps: [WelcomeStep]
    public private(set) var index: Int

    /// The licence step exists only in the official build while there is no licence. It stays for the whole opening, so
    /// that activating a licence in the guide does not move the other steps. The flow starts on `step`, or on the step
    /// after it when `step` is no longer one of the steps (the licence step once a licence is active), and on the first
    /// step when there is none.
    public init(flavor: BuildFlavor, license: LicenseManager.Status, resumingAt step: WelcomeStep? = nil) {
        let needsLicense = flavor == .official && license == .unlicensed
        let steps = WelcomeStep.allCases.filter { $0 != .license || needsLicense }
        let resumed = step.flatMap { saved in WelcomeStep.allCases.drop { $0 != saved }.first(where: steps.contains) }
        self.init(steps: steps, index: resumed.flatMap(steps.firstIndex(of:)) ?? 0)
    }

    init(steps: [WelcomeStep], index: Int) {
        self.steps = steps
        self.index = min(max(index, 0), steps.count - 1)
    }

    public var current: WelcomeStep { steps[index] }
    public var isFirst: Bool { index == 0 }
    public var isLast: Bool { index == steps.count - 1 }

    public mutating func advance() {
        if !isLast { index += 1 }
    }

    public mutating func retreat() {
        if !isFirst { index -= 1 }
    }
}
