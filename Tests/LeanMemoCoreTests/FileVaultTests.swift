// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Testing
@testable import LeanMemoCore

private struct FakeRunner: ProcessRunning {
    struct Failure: Error {}

    var result: Result<ProcessOutput, Failure>

    func run(_ executable: String, arguments: [String]) throws -> ProcessOutput {
        #expect(executable == "/usr/bin/fdesetup")
        #expect(arguments == ["isactive"])
        return try result.get()
    }
}

@Suite struct FileVaultTests {
    private func isOn(_ result: Result<ProcessOutput, FakeRunner.Failure>) async -> Bool? {
        await FileVaultReader(runner: FakeRunner(result: result)).isOn()
    }

    @Test func exitStatusZeroMeansOn() async {
        #expect(await isOn(.success(ProcessOutput(status: 0, text: "true\n"))) == true)
    }

    @Test func exitStatusOneMeansOff() async {
        #expect(await isOn(.success(ProcessOutput(status: 1, text: "false\n"))) == false)
    }

    @Test func anythingElseSaysNothing() async {
        #expect(await isOn(.success(ProcessOutput(status: 0, text: ""))) == nil)
        #expect(await isOn(.success(ProcessOutput(status: 0, text: "false"))) == nil)
        #expect(await isOn(.success(ProcessOutput(status: 1, text: "true"))) == nil)
        #expect(await isOn(.success(ProcessOutput(status: 255, text: "Error: could not read FileVault state"))) == nil)
        #expect(await isOn(.failure(FakeRunner.Failure())) == nil)
    }

    @Test func theRealToolAnswersOrSaysNothing() async {
        // The answer depends on the Mac that runs the test; the call must finish without a crash either way.
        _ = await FileVaultReader().isOn()
    }
}
