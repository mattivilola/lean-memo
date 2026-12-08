// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The speech model the app downloads: the recognition model and the voice-activity model that goes with it.
public struct SpeechModelCatalog: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public var name: String
        public var bytes: Int64
        /// Lower-case hexadecimal.
        public var sha256: String
        public var url: URL

        public init(name: String, bytes: Int64, sha256: String, url: URL) {
            self.name = name
            self.bytes = bytes
            self.sha256 = sha256
            self.url = url
        }
    }

    /// The name the person sees.
    public var displayName: String
    public var recognition: File
    public var voiceActivity: File

    public init(displayName: String, recognition: File, voiceActivity: File) {
        self.displayName = displayName
        self.recognition = recognition
        self.voiceActivity = voiceActivity
    }

    /// The small file first, so a broken connection shows up before the large download starts.
    public var files: [File] { [voiceActivity, recognition] }

    public var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    private static let releasePath = "/mattivilola/lean-memo-models/releases/download/models-1/"

    private static func file(_ name: String, bytes: Int64, sha256: String) -> File {
        let url = NetworkDestination.gitHub.url(path: releasePath + name) ?? URL(filePath: "/")
        return File(name: name, bytes: bytes, sha256: sha256, url: url)
    }

    public static let standard = SpeechModelCatalog(
        displayName: "Whisper large-v3 turbo",
        recognition: file("ggml-large-v3-turbo-q8_0.bin", bytes: 874_188_075, sha256: "317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1"),
        voiceActivity: file("ggml-silero-v5.1.2.bin", bytes: 885_098, sha256: "29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf")
    )

    /// The folder for the model files. It is deliberately outside the recordings folder, so models are never moved,
    /// synced or counted as recordings. `override` replaces it for tests and manual runs.
    public static func installDirectory(override: String? = nil) -> URL {
        if let override { return URL(filePath: override, directoryHint: .isDirectory) }
        return URL.applicationSupportDirectory
            .appending(path: AppIdentity.bundleIdentifier, directoryHint: .isDirectory)
            .appending(path: "Models", directoryHint: .isDirectory)
    }
}
