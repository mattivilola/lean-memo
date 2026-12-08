// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Observation

/// Owns the licence state of this Mac. The licence is enforced only in the official build; in the community build the
/// manager is `.community` and never touches the store or the network.
///
/// Nothing here runs in the background: the only network calls are the ones `activate` and `check` make when called.
@MainActor @Observable
public final class LicenseManager {
    public enum Details: Equatable, Sendable {
        case polar(maskedKey: String, activatedAt: Date)
        case file(licenseID: String, email: String)
    }

    public enum Status: Equatable, Sendable {
        case community
        case unlicensed
        case licensed(Details)

        /// Whether the app may record.
        public var allowsRecording: Bool {
            switch self {
            case .community, .licensed: true
            case .unlicensed: false
            }
        }
    }

    public private(set) var status: Status

    private let flavor: BuildFlavor
    private let store: any LicenseStore
    private let client: PolarLicenseClient
    private let fileVerifier: LicenseFile
    private let deviceName: @MainActor () -> String
    private let now: @MainActor () -> Date
    @ObservationIgnored private var stored: StoredLicense?

    /// Loads the stored licence without any network call.
    public init(
        flavor: BuildFlavor,
        store: any LicenseStore,
        client: PolarLicenseClient,
        fileVerifier: LicenseFile = .production,
        deviceName: @escaping @MainActor () -> String = { Host.current().localizedName ?? "" },
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.flavor = flavor
        self.store = store
        self.client = client
        self.fileVerifier = fileVerifier
        self.deviceName = deviceName
        self.now = now
        status = .community
        guard flavor == .official else { return }
        do {
            stored = try store.load()
        } catch {
            AppLog.app.error("Could not read the licence from the keychain.")
        }
        status = statusFor(stored)
    }

    /// Activates the key with Polar, stores the activation and unlocks recording. Does nothing in the community build.
    public func activate(key: String) async throws {
        guard flavor == .official else { return }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw LicenseError.keyNotFound }
        let name = deviceName().trimmingCharacters(in: .whitespacesAndNewlines)
        let activationID = try await client.activate(key: key, label: name.isEmpty ? "Mac" : name)
        try adopt(.polar(key: key, activationID: activationID, activatedAt: now()))
    }

    /// Verifies and stores an offline licence file. Makes no network call. Does nothing in the community build.
    public func importFile(at url: URL) throws {
        guard flavor == .official else { return }
        guard let contents = try? Self.readLicenseFile(at: url) else { throw LicenseFileError() }
        _ = try fileVerifier.verify(contents)
        try adopt(.file(contents))
    }

    /// Asks Polar whether a licence activated by key is still granted. If not, the licence is removed. If Polar cannot be
    /// reached or answers unexpectedly the status is unchanged and the error is thrown. Does nothing for other licences.
    public func check() async throws {
        guard flavor == .official, let license = stored, case let .polar(key, activationID, _) = license else { return }
        do {
            try await client.validate(key: key, activationID: activationID)
        } catch LicenseError.notGranted {
            // The licence may have been replaced while Polar was answering.
            guard stored == license else { return }
            try store.remove()
            stored = nil
            status = .unlicensed
        }
    }

    private func adopt(_ license: StoredLicense) throws {
        try store.save(license)
        stored = license
        status = statusFor(license)
    }

    private func statusFor(_ license: StoredLicense?) -> Status {
        switch license {
        case nil:
            return .unlicensed
        case let .polar(key, _, activatedAt)?:
            return .licensed(.polar(maskedKey: Self.mask(key), activatedAt: activatedAt))
        case let .file(contents)?:
            guard let details = try? fileVerifier.verify(contents) else {
                AppLog.app.error("The stored licence file is no longer valid.")
                return .unlicensed
            }
            return .licensed(.file(licenseID: details.licenseID, email: details.email))
        }
    }

    /// Keeps the prefix and the last four characters, for example `LMEMO-…C3D4`.
    static func mask(_ key: String) -> String {
        let prefix = key.firstIndex(of: "-").map { String(key[...$0]) } ?? ""
        return key.count > 4 + prefix.count ? prefix + "…" + key.suffix(4) : prefix + "…"
    }

    private static func readLicenseFile(at url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: LicenseFile.maximumSize + 1) ?? Data()
    }
}
