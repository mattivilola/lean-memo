// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
@testable import LeanMemoAI
@testable import LeanMemoCore
import Testing
import UniformTypeIdentifiers
@testable import LeanMemo

/// A library in a temporary folder, the AI services on top of it with a model that is a stub, and a switch for whether an AI is connected.
/// Nothing here reaches a real server.
@MainActor
final class AIServicesFixture {
    let store: SessionStore
    let settings: AppSettings
    let queue = AIQueue()
    let descriptions: DescriptionService
    let notesService: NotesService
    let provider: ScriptedProvider
    var isConnected = true
    let root: URL
    private let defaults: UserDefaults
    private let suite: String

    init(provider: ScriptedProvider) throws {
        self.provider = provider
        root = FileManager.default.temporaryDirectory.appending(path: "LeanMemoAITests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "LeanMemoAITests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        settings = AppSettings(defaults: defaults)
        store = SessionStore(database: try AppDatabase.inMemory(), storage: StorageLocation(root: root))
        let source = AISource(model: "gpt-6-luna", host: "api.openai.com", isLocal: false)
        var connected: (@MainActor () -> Bool)?
        let ai: @MainActor () -> ConnectedAI? = { connected?() == true ? ConnectedAI(provider: provider, source: source) : nil }
        descriptions = DescriptionService(settings: settings, ai: ai, queue: queue)
        notesService = NotesService(settings: settings, ai: ai, queue: queue, descriptions: descriptions)
        connected = { [unowned self] in isConnected }
    }

    func cleanUp() {
        notesService.setStore(nil)
        descriptions.setStore(nil)
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    /// A meeting that has not been transcribed yet.
    func session(_ title: String, at offset: TimeInterval = 0) throws -> Int64 {
        let session = try store.createSession(
            kind: .meeting, appID: "zoom", appName: "Zoom", title: title,
            startedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset), calendar: .current)
        let id = try #require(session.id)
        try store.finishSession(id: id, endedAt: Date(timeIntervalSince1970: 1_796_738_400 + offset + 60))
        try store.setTranscriptStatus(.pending, for: id)
        return id
    }

    func transcribe(_ id: Int64) throws {
        let segments = [
            Segment(sessionID: id, track: .system, startMs: 0, endMs: 4_000, text: "Pricing is settled.", language: "en"),
            Segment(sessionID: id, track: .microphone, startMs: 10_000, endMs: 14_000, text: "I own the video.", language: "en"),
        ]
        try store.saveTranscript(for: id, segments: segments, language: "en", model: "m")
    }

    /// A screenshot with its text read, and a picture in its file unless `hasFile` is false. `sessionID` nil is a screenshot with no recording.
    @discardableResult
    func screenshot(in sessionID: Int64?, seconds: Int = 5, text: String? = "Launch checklist", hasFile: Bool = true) throws -> Int64 {
        let folder = try sessionID.flatMap { try store.session(id: $0)?.folderPath } ?? "Screenshots"
        let relativePath = "\(folder)/shot-\(UUID().uuidString).png"
        if hasFile {
            let url = store.storage.url(forRelativePath: relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeTestPicture(to: url)
        }
        let inserted = try store.insertScreenshot(
            Screenshot(
                sessionID: sessionID, takenAt: Date(timeIntervalSince1970: 1_796_738_400 + TimeInterval(seconds)),
                offsetMs: sessionID == nil ? nil : seconds * 1_000, relativePath: relativePath, width: 64, height: 40, displayName: "Display",
                text: text, textStatus: text == nil ? .pending : .done))
        return try #require(inserted.id)
    }

    /// Starts following the library and waits until the notes service has looked at it once.
    func follow() async -> Bool {
        descriptions.setStore(store)
        notesService.setStore(store)
        return await eventually { notesService.statuses != nil }
    }
}

extension ScriptedProvider {
    /// A model that answers notes and screenshot descriptions with valid answers.
    convenience init(delay: Duration = .zero, failingDescriptionsWith failure: AIError? = nil) {
        self.init(delay: delay) { schema in
            if schema == "screenshot_description" {
                if let failure { throw failure }
                return descriptionJSON
            }
            return notesJSON
        }
    }
}

/// Waits up to four seconds for `condition` to hold.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

/// A small PNG, for tests that need a picture in a file.
func writeTestPicture(to url: URL) throws {
    guard let context = CGContext(
        data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
}
