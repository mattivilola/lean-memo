// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation

public enum ScreenshotEvent: Sendable {
    /// A picture was taken of this display; the app flashes it.
    case flash(displayID: UInt32)
    /// The picture is saved. `sessionTitle` is nil outside a recording.
    case saved(Screenshot, sessionTitle: String?, image: CGImage)
    /// A recording is paused, so nothing was captured.
    case paused
    case permissionNeeded
    case failed
}

/// Takes a screenshot of the display under the pointer, saves it in the library and reads its text in the background.
@MainActor
public final class ScreenshotService {
    /// Called for everything the person should see.
    public var onEvent: @MainActor (ScreenshotEvent) -> Void = { _ in }
    /// Called with the id of a screenshot that was just taken, once its text has been read or could not be. Not called for the
    /// screenshots whose text is read again at launch.
    public var onTextRead: @MainActor (Int64) -> Void = { _ in }

    private var store: SessionStore?
    private let capturer: any ScreenCapturing
    private let recognizer: any TextRecognizing
    private let activeSession: @MainActor () -> Session?
    private let isPaused: @MainActor () -> Bool
    private let now: @MainActor () -> Date
    private let calendar: Calendar
    private let fileManager: FileManager
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var recognizing: Set<Int64> = []

    /// A nil `store` means the storage location could not be opened; screenshots are then refused.
    public init(
        store: SessionStore?,
        capturer: any ScreenCapturing,
        recognizer: any TextRecognizing,
        activeSession: @escaping @MainActor () -> Session?,
        isPaused: @escaping @MainActor () -> Bool,
        now: @escaping @MainActor () -> Date,
        calendar: Calendar,
        fileManager: FileManager = .default
    ) {
        self.store = store
        self.capturer = capturer
        self.recognizer = recognizer
        self.activeSession = activeSession
        self.isPaused = isPaused
        self.now = now
        self.calendar = calendar
        self.fileManager = fileManager
    }

    /// Call once at launch: screenshots whose text was not read before the last quit are read now.
    public func start() {
        resumeTextRecognition()
    }

    /// Switches to another library, or to none when the storage location is unavailable.
    public func setStore(_ store: SessionStore?) {
        self.store = store
        resumeTextRecognition()
    }

    public var isPermitted: Bool { capturer.isPermitted }

    public func requestPermission() {
        capturer.requestPermission()
    }

    /// Resolves when every text recognition has finished.
    public func idle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    /// Takes a screenshot of the display that contains `point` (Core Graphics global coordinates).
    public func take(at point: CGPoint) async {
        await take(at: point, origin: .manual, requiring: nil) { [self] in onEvent($0) }
    }

    /// Takes a screenshot of the display that contains `point` for the recording `sessionID`, as Lean Memo's own doing: nothing is
    /// flashed or shown. Returns nil when nothing was saved, for example because the recording is paused or has ended, or the
    /// capture failed; the reason is logged.
    public func takeAutomatically(at point: CGPoint, origin: Screenshot.Origin, forSession sessionID: Int64) async -> Screenshot? {
        var saved: Screenshot?
        await take(at: point, origin: origin, requiring: sessionID) { event in
            if case .saved(let screenshot, _, _) = event { saved = screenshot }
        }
        return saved
    }

    /// `report` is given everything the person would be told. A screenshot that `requiring` names a recording for is not taken
    /// when another recording, or none, is running by the time the picture is ready.
    private func take(at point: CGPoint, origin: Screenshot.Origin, requiring sessionID: Int64?, report: (ScreenshotEvent) -> Void) async {
        guard !isPaused() else { return report(.paused) }
        guard store != nil else { return report(.failed) }
        guard capturer.isPermitted else { return report(.permissionNeeded) }
        let screen: CapturedScreen
        do {
            screen = try await capturer.capture(displayAt: point)
        } catch {
            AppLog.app.error("could not capture the screen: \(String(describing: error), privacy: .public)")
            return report(.failed)
        }
        // The recording may have been paused, or the library closed, while the picture was taken.
        guard !isPaused() else { return report(.paused) }
        guard let store else { return report(.failed) }
        let takenAt = now()
        let session = activeSession()
        guard sessionID == nil || session?.id == sessionID else { return report(.failed) }
        report(.flash(displayID: screen.displayID))
        do {
            let data = try await ScreenshotEncoding.heicData(for: screen.image)
            let screenshot = try save(data, of: screen, origin: origin, takenAt: takenAt, session: session, in: store)
            report(.saved(screenshot, sessionTitle: session?.title, image: screen.image))
            recognizeText(of: screenshot, image: screen.image, in: store)
        } catch {
            AppLog.app.error("could not save the screenshot: \(String(describing: error), privacy: .public)")
            report(.failed)
        }
    }

    /// Writes the file and its row, or neither.
    private func save(_ data: Data, of screen: CapturedScreen, origin: Screenshot.Origin, takenAt: Date, session: Session?, in store: SessionStore) throws -> Screenshot {
        let active = session.flatMap { session in
            session.id.map { ScreenshotPlan.ActiveSession(id: $0, folderPath: session.folderPath, startedAt: session.startedAt) }
        }
        let directory = store.storage.url(forRelativePath: ScreenshotPlan.directory(now: takenAt, session: active, calendar: calendar))
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let plan = ScreenshotPlan.make(
            now: takenAt, session: active, existingNames: Set((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []),
            calendar: calendar)
        let file = store.storage.url(forRelativePath: plan.relativePath)
        try data.write(to: file, options: .atomic)
        do {
            return try store.insertScreenshot(
                Screenshot(
                    sessionID: plan.sessionID, takenAt: takenAt, offsetMs: plan.offsetMs, relativePath: plan.relativePath,
                    width: screen.image.width, height: screen.image.height, displayName: screen.displayName, text: nil,
                    textStatus: .pending, origin: origin))
        } catch {
            try? fileManager.removeItem(at: file)
            throw error
        }
    }

    // MARK: Text recognition

    private func recognizeText(of screenshot: Screenshot, image: CGImage, in store: SessionStore) {
        guard let id = screenshot.id else { return }
        recognizing.insert(id)
        track { [self] in
            await read(image, of: id, in: store)
            onTextRead(id)
        }
    }

    private func resumeTextRecognition() {
        guard let store else { return }
        let pending: [Screenshot]
        do {
            pending = try store.screenshotsAwaitingText().filter { $0.id.map { !recognizing.contains($0) } ?? false }
        } catch {
            AppLog.app.error("could not list the screenshots awaiting text: \(String(describing: error), privacy: .public)")
            return
        }
        guard !pending.isEmpty else { return }
        recognizing.formUnion(pending.compactMap(\.id))
        track { [self] in
            for screenshot in pending {
                guard let id = screenshot.id else { continue }
                do {
                    let image = try await ScreenshotEncoding.image(at: store.storage.url(forRelativePath: screenshot.relativePath))
                    await read(image, of: id, in: store)
                } catch {
                    AppLog.app.error("could not open a screenshot to read its text: \(String(describing: error), privacy: .public)")
                    fail(id, in: store)
                    recognizing.remove(id)
                }
            }
        }
    }

    private func read(_ image: CGImage, of id: Int64, in store: SessionStore) async {
        defer { recognizing.remove(id) }
        do {
            try store.saveScreenshotText(try await recognizer.recognizeText(in: image), for: id)
        } catch {
            AppLog.app.error("could not read the text of a screenshot: \(String(describing: error), privacy: .public)")
            fail(id, in: store)
        }
    }

    private func fail(_ id: Int64, in store: SessionStore) {
        do {
            try store.failScreenshotText(for: id)
        } catch {
            AppLog.app.error("could not save a screenshot's text status: \(String(describing: error), privacy: .public)")
        }
    }

    private func track(_ work: @escaping @MainActor () async -> Void) {
        let id = UUID()
        tasks[id] = Task { [self] in
            await work()
            tasks[id] = nil
        }
    }
}
