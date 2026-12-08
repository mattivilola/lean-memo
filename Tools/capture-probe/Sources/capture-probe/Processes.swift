// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCapture
import LeanMemoCore

@MainActor
func describe(_ clients: Set<AudioClient>) -> String {
    guard !clients.isEmpty else { return "no process is using a microphone" }
    return clients.sorted { $0.pid < $1.pid }
        .map { "pid \($0.pid)  \($0.bundleID ?? "(no bundle id)")" }
        .joined(separator: "\n")
}

/// Prints the microphone clients as Lean Memo sees them; with `watch`, prints every change until interrupted.
@MainActor
func showProcesses(watch: Bool) async throws {
    let monitor = AudioProcessMonitor { clients in
        if watch { print("\(timestamp()) microphone clients changed:\n\(describe(clients))") }
    }
    monitor.start()
    if watch {
        while true { try await Task.sleep(for: .seconds(3600)) }
    }
    print(describe(monitor.micClients))
    monitor.stop()
}

func timestamp() -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter.string(from: Date())
}
