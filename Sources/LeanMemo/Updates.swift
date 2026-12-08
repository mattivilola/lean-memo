// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import Observation
import Sparkle

/// Holds an update's relaunch back while a recording is under way and lets it go when the capture ends.
@MainActor
final class RelaunchGate {
    private var held: (() -> Void)?

    /// True when the relaunch must wait; `proceed` then runs once `captureDidChange` reports that the capture is over.
    func postpone(isCapturing: Bool, until proceed: @escaping () -> Void) -> Bool {
        guard isCapturing else { return false }
        held = proceed
        return true
    }

    func captureDidChange(isCapturing: Bool) {
        guard !isCapturing, let proceed = held else { return }
        held = nil
        proceed()
    }
}

/// Sparkle owns scheduling, validation, downloading and installation; this is the menu-bar app's side of it.
/// Only the official build whose bundle carries a Sparkle public key has an updater: a community build never
/// contacts the update feed. Updates are quiet: a scheduled check that finds one only sets `availableVersion`,
/// and an update never relaunches the app while a recording is under way.
@MainActor @Observable
final class Updates: NSObject {
    /// The version of an update that is waiting for the person to look at it.
    private(set) var availableVersion: String?

    @ObservationIgnored private let isCapturing: @MainActor () -> Bool
    @ObservationIgnored private let gate = RelaunchGate()
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var started = false

    /// Whether this build has an updater at all.
    var isAvailable: Bool { controller != nil }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    init(isCapturing: @escaping @MainActor () -> Bool, flavor: BuildFlavor = .current, bundle: Bundle = .main) {
        self.isCapturing = isCapturing
        super.init()
        guard Self.hasUpdater(flavor: flavor, publicKey: bundle.object(forInfoDictionaryKey: "SUPublicEDKey")) else { return }
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    /// Sparkle is active exactly when the build is official and its bundle carries a public key to verify updates against.
    nonisolated static func hasUpdater(flavor: BuildFlavor, publicKey: Any?) -> Bool {
        guard flavor == .official, let key = publicKey as? String else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Starts Sparkle once, off the launch path. Its scheduler then checks once a day when automatic checks are on.
    func start() {
        guard let updater = controller?.updater, !started else { return }
        started = true
        do {
            try updater.start()
        } catch {
            AppLog.app.error("the updater could not start: \(String(describing: error), privacy: .public)")
        }
    }

    /// Opens Sparkle's update window: it checks now, or shows the update that is already waiting.
    func checkForUpdates() {
        start()
        controller?.checkForUpdates(nil)
    }

    /// Call whenever a recording starts or ends, so a held relaunch can go ahead.
    func captureDidChange(isCapturing: Bool) {
        gate.captureDidChange(isCapturing: isCapturing)
    }
}

extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        gate.postpone(isCapturing: isCapturing(), until: installHandler)
    }

    /// An update was downloaded in the background and installs when the app quits. Sparkle keeps the responsibility
    /// for reminding the person, which comes back through the user driver below.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        availableVersion = item.displayVersionString
        return false
    }
}

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// A scheduled check never opens a window by itself; the popover shows a row instead.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        availableVersion = handleShowingUpdate ? nil : update.displayVersionString
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
