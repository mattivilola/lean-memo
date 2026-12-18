// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import UniformTypeIdentifiers

extension ScreenshotViewer {
    func makePreviewMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: L10n.string("screenshots.copyImage"), action: #selector(copyImage), keyEquivalent: "c").target = self
        menu.addItem(withTitle: L10n.string("screenshots.saveAs"), action: #selector(saveImage), keyEquivalent: "s").target = self
        return menu
    }

    /// The button, shortcut and menu all copy the full-size image that is on screen.
    @objc func copyImage() {
        guard let image = imageView.image else { return }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([image]) else { NSSound.beep(); return }
        copyButton.title = L10n.string("detail.copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copyButton.title = L10n.string("screenshots.copyImage")
        }
    }

    @objc func saveImage() {
        guard let source = currentURL, imageView.image != nil, attachedSheet == nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = source.lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: source.pathExtension) ?? .image]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: self) { response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                try Self.saveOriginal(source, to: destination)
            } catch {
                NSApp.presentError(error)
            }
        }
    }

    static func saveOriginal(_ source: URL, to destination: URL) throws {
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        try Data(contentsOf: source).write(to: destination, options: .atomic)
    }
}
