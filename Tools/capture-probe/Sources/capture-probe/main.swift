// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func number(_ name: String) -> Double? { option(name).flatMap { Double($0) } }

let usage = """
    usage: capture-probe processes [--watch]
           capture-probe hold-mic --seconds N
           capture-probe record --seconds N --out PATH [--mute-at S] [--pause-at S --resume-at S]
    """

do {
    switch arguments.first {
    case "processes":
        try await showProcesses(watch: arguments.contains("--watch"))
    case "hold-mic":
        try holdMicrophone(seconds: number("--seconds") ?? 10)
    case "record":
        guard let seconds = number("--seconds"), let out = option("--out") else {
            print(usage)
            exit(2)
        }
        try await record(
            RecordOptions(
                seconds: seconds, output: URL(fileURLWithPath: out), muteAt: number("--mute-at"),
                pauseAt: number("--pause-at"), resumeAt: number("--resume-at")))
    default:
        print(usage)
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
