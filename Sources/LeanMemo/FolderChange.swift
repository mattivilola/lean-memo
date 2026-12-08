// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import LeanMemoUI
import Observation

/// What the folder change asks the person; the app shows panels and alerts, tests answer directly.
@MainActor
protocol FolderPrompts {
    func chooseFolder(startingAt: URL) async -> URL?
    func confirmCloudFolder() async -> Bool
    func confirmExistingLibrary() async -> Bool
    func reportFailure(_ message: String)
}

/// Moves the library to another recordings folder, or switches to a library that already lives there.
@MainActor @Observable
final class FolderChange {
    typealias Mover = @Sendable (StorageLocation, StorageLocation) throws -> Void

    private(set) var isBusy = false
    private(set) var isMoving = false

    @ObservationIgnored private let library: Library
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let prompts: any FolderPrompts
    @ObservationIgnored private let isCaptureIdle: () -> Bool
    @ObservationIgnored private let settle: () async -> Void
    @ObservationIgnored private let isCloudSynced: (URL) -> Bool
    @ObservationIgnored private let mover: Mover

    init(
        library: Library, settings: AppSettings, prompts: any FolderPrompts, isCaptureIdle: @escaping () -> Bool,
        settle: @escaping () async -> Void, isCloudSynced: @escaping (URL) -> Bool = { StorageLocation.isCloudSynced($0) },
        mover: @escaping Mover = { try StorageLocation.moveContents(from: $0, to: $1, fileManager: .default) }
    ) {
        self.library = library
        self.settings = settings
        self.prompts = prompts
        self.isCaptureIdle = isCaptureIdle
        self.settle = settle
        self.isCloudSynced = isCloudSynced
        self.mover = mover
    }

    var canStart: Bool { isCaptureIdle() && !isBusy }

    func run() async {
        guard canStart else { return }
        isBusy = true
        defer { isBusy = false }
        guard let chosen = await prompts.chooseFolder(startingAt: library.storage.root) else { return }
        let target = StorageLocation(root: chosen)
        guard Self.path(of: chosen) != Self.path(of: library.storage.root) else { return }
        if isCloudSynced(chosen), !(await prompts.confirmCloudFolder()) { return }
        let hasLibrary = FileManager.default.fileExists(atPath: target.databaseURL.path)
        if hasLibrary, !(await prompts.confirmExistingLibrary()) { return }
        await settle()
        guard isCaptureIdle() else { return }
        if hasLibrary {
            switchLibrary(to: target)
        } else {
            await move(to: target)
        }
    }

    /// Uses the library that already lives in the target folder; the current one stays where it is.
    private func switchLibrary(to target: StorageLocation) {
        let previous = library.storage
        do {
            try library.close()
        } catch {
            AppLog.app.error("closing the library failed: \(String(describing: error), privacy: .public)")
            library.open(at: previous.root)
            prompts.reportFailure(Self.message(for: error))
            return
        }
        library.open(at: target.root)
        guard library.store != nil else {
            library.open(at: previous.root)
            prompts.reportFailure(L10n.string("folder.error.open"))
            return
        }
        settings.storageRootPath = target.root.path
    }

    private func move(to target: StorageLocation) async {
        let source = library.storage
        isMoving = true
        defer { isMoving = false }
        do {
            try library.close()
            let mover = mover
            try await Task.detached { try mover(source, target) }.value
        } catch {
            AppLog.app.error("moving the library failed: \(String(describing: error), privacy: .public)")
            library.open(at: source.root)
            prompts.reportFailure(Self.message(for: error))
            return
        }
        settings.storageRootPath = target.root.path
        library.open(at: target.root)
    }

    private static func path(of url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    static func message(for error: any Error) -> String {
        switch error as? StorageError {
        case .destinationNotEmpty:
            return L10n.string("folder.error.notEmpty")
        case .destinationInsideSource:
            return L10n.string("folder.error.inside")
        case .moveFailed(let item, let stranded, let reason):
            var text = L10n.string("folder.error.move", item, reason)
            if !stranded.isEmpty { text += " " + L10n.string("folder.error.stranded", stranded.joined(separator: ", ")) }
            return text
        case .sameLocation, nil:
            return error.localizedDescription
        }
    }
}

/// The real panel and alerts.
@MainActor
struct FolderAlerts: FolderPrompts {
    func chooseFolder(startingAt url: URL) async -> URL? {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.string("folder.choose")
        panel.directoryURL = url
        return panel.runModal() == .OK ? panel.url : nil
    }

    func confirmCloudFolder() async -> Bool {
        confirm(title: "folder.cloud.title", message: "folder.cloud.message", accept: "folder.cloud.use")
    }

    func confirmExistingLibrary() async -> Bool {
        confirm(title: "folder.exists.title", message: "folder.exists.message", accept: "folder.exists.use")
    }

    func reportFailure(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("folder.failed.title")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.string("action.close"))
        NSApp.activate()
        alert.runModal()
    }

    /// Cancel is the first button, so it is the default.
    private func confirm(title: String, message: String, accept: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string(title)
        alert.informativeText = L10n.string(message)
        alert.addButton(withTitle: L10n.string("action.cancel"))
        alert.addButton(withTitle: L10n.string(accept))
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}
