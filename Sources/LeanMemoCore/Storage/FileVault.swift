// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// What a finished command line tool left behind.
public struct ProcessOutput: Equatable, Sendable {
    public var status: Int32
    public var text: String

    public init(status: Int32, text: String) {
        self.status = status
        self.text = text
    }
}

/// Runs a command line tool and waits for it. Tests use a fake.
public protocol ProcessRunning: Sendable {
    func run(_ executable: String, arguments: [String]) throws -> ProcessOutput
}

public struct SystemProcessRunner: ProcessRunning {
    public init() {}

    public func run(_ executable: String, arguments: [String]) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return ProcessOutput(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }
}

/// Whether FileVault encrypts the startup disk, which is where recordings are kept unless the person moves them.
public protocol FileVaultReading: Sendable {
    /// Nil when macOS does not say, so that nothing wrong is claimed.
    func isOn() async -> Bool?
}

public struct FileVaultReader: FileVaultReading {
    private let runner: any ProcessRunning

    public init(runner: any ProcessRunning = SystemProcessRunner()) {
        self.runner = runner
    }

    /// `fdesetup isactive` prints `true` and exits with 0 when FileVault is on, and prints `false` and exits with 1 when it is off.
    /// Any other result is a failure.
    public func isOn() async -> Bool? {
        let runner = runner
        return await Task.detached(priority: .utility) {
            guard let output = try? runner.run("/usr/bin/fdesetup", arguments: ["isactive"]) else { return nil }
            switch (output.status, output.text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            case (0, "true"): return true
            case (1, "false"): return false
            default: return nil
            }
        }.value
    }
}
