// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import LeanMemoUI
import Testing
@testable import LeanMemo

@MainActor
private final class Harness {
    let root: URL
    let library: Library
    let model: StorageModel
    let now = Date(timeIntervalSince1970: 1_796_738_400)

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = Library(root: root)
        library.open(at: root)
        let now = now
        model = StorageModel(library: library, now: { now })
    }

    func cleanUp() {
        try? library.close()
        try? FileManager.default.removeItem(at: root)
    }

    /// A finished recording that ended `daysAgo` days before `now`, with a 20 kB audio file.
    @discardableResult
    func addRecording(daysAgo: Double) throws -> Session {
        let store = try #require(library.store)
        let ended = now.addingTimeInterval(-daysAgo * 86_400)
        let session = try store.createSession(
            kind: .note, appID: nil, appName: nil, title: "Note", startedAt: ended.addingTimeInterval(-60), calendar: .current)
        let id = try #require(session.id)
        try Data(repeating: 1, count: 20_000).write(to: library.storage.url(forRelativePath: session.folderPath).appending(path: "audio.m4a"))
        try store.setAudioFile("audio.m4a", for: id)
        try store.finishSession(id: id, endedAt: ended)
        return session
    }

    /// Waits until the model has nothing in flight.
    func settle() async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while model.isMeasuring || model.isCleaning || model.preview == nil {
            try #require(ContinuousClock.now < deadline, "the storage model did not settle")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

@MainActor
@Suite struct StorageModelTests {
    @Test func appearingMeasuresTheFolderAndPreparesTheCleanUp() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addRecording(daysAgo: 100)
        try harness.addRecording(daysAgo: 1)
        #expect(harness.model.usage == nil)
        harness.model.appeared()
        #expect(harness.model.isMeasuring)
        #expect(harness.model.preview == nil)
        try await harness.settle()
        let usage = try #require(harness.model.usage)
        #expect(usage.audioBytes >= 40_000)
        #expect(usage.databaseBytes > 0)
        let preview = try #require(harness.model.preview)
        #expect(preview.count == 1)
        #expect(preview.audioBytes >= 20_000)
    }

    @Test func changingTheAgeUpdatesThePreview() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addRecording(daysAgo: 100)
        try harness.addRecording(daysAgo: 10)
        harness.model.appeared()
        try await harness.settle()
        harness.model.setAge(.days7)
        #expect(harness.model.preview == nil)
        try await harness.settle()
        #expect(harness.model.preview?.count == 2)
        harness.model.setAge(.year)
        try await harness.settle()
        #expect(harness.model.preview?.count == 0)
    }

    @Test func cleaningUpFreesSpaceReportsTheOutcomeAndMeasuresAgain() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        let old = try harness.addRecording(daysAgo: 100)
        let recent = try harness.addRecording(daysAgo: 1)
        harness.model.appeared()
        try await harness.settle()
        let before = try #require(harness.model.usage).audioBytes
        harness.model.cleanUp(.filesOnly)
        #expect(harness.model.isCleaning)
        try await harness.settle()
        let outcome = try #require(harness.model.outcome)
        #expect(outcome.cleaned == 1)
        #expect(outcome.failed == 0)
        #expect(outcome.freedBytes >= 20_000)
        #expect(try #require(harness.model.usage).audioBytes == before - outcome.freedBytes)
        #expect(harness.model.preview?.count == 1)
        let store = try #require(harness.library.store)
        #expect(try store.session(id: try #require(old.id))?.audioFile == nil)
        #expect(try store.session(id: try #require(recent.id))?.audioFile == "audio.m4a")
    }

    @Test func cleaningUpEverythingRemovesTheRecordings() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addRecording(daysAgo: 100)
        harness.model.setAge(.all)
        harness.model.appeared()
        try await harness.settle()
        harness.model.cleanUp(.everything)
        try await harness.settle()
        #expect(harness.model.outcome?.cleaned == 1)
        #expect(try #require(harness.library.store).allSessions().isEmpty)
        #expect(harness.model.preview?.count == 0)
    }

    @Test func nothingHappensWithoutAPreparedCleanUp() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        harness.model.cleanUp(.everything)
        #expect(!harness.model.isCleaning)
        #expect(harness.model.outcome == nil)
    }

    @Test func leavingThePaneStopsTheMeasurement() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        harness.model.appeared()
        harness.model.disappeared()
        #expect(!harness.model.isMeasuring)
        try await Task.sleep(for: .milliseconds(100))
        #expect(harness.model.usage == nil)
        #expect(!harness.model.isMeasuring)
    }

    @Test func aNewFolderStartsWithoutTheOldNumbers() async throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        try harness.addRecording(daysAgo: 100)
        harness.model.appeared()
        try await harness.settle()
        #expect(harness.model.usage != nil)
        let other = harness.root.appending(path: "other", directoryHint: .isDirectory)
        try harness.library.close()
        harness.library.open(at: other)
        harness.model.appeared()
        #expect(harness.model.usage == nil)
        try await harness.settle()
        #expect(try #require(harness.model.usage).audioBytes == 0)
        #expect(harness.model.preview?.count == 0)
    }

    @Test func theStateCarriesTheRetentionRule() throws {
        let harness = try Harness()
        defer { harness.cleanUp() }
        let state = harness.model.state(retention: .days30)
        #expect(state.retention == .days30)
        #expect(state.age == .days90)
    }
}
