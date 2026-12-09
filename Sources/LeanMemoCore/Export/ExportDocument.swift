// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// A recording's notes and transcript as blocks of text, which can be written as Markdown, as plain text or as HTML.
public struct ExportDocument: Equatable, Sendable {
    /// A piece of text, bold or not.
    public struct Run: Equatable, Sendable {
        public var text: String
        public var isBold: Bool

        public init(_ text: String, isBold: Bool = false) {
            self.text = text
            self.isBold = isBold
        }
    }

    public enum Block: Equatable, Sendable {
        case title(String)
        case heading(String)
        /// A line that names the block under it, such as the speaker above what was said.
        case label([Run])
        case paragraph([Run])
        case list([[Run]])
    }

    public var blocks: [Block]

    public init(blocks: [Block]) {
        self.blocks = blocks
    }

    /// Blocks separated by an empty line; `#` and `##` for the title and the headings, `**` around bold text and `- ` for list items.
    public var markdown: String {
        let rendered = blocks.map { block -> String in
            switch block {
            case .title(let text): "# \(text)"
            case .heading(let text): "## \(text)"
            case .label(let runs), .paragraph(let runs): Self.markdown(runs)
            case .list(let items): items.map { "- " + Self.markdown($0) }.joined(separator: "\n")
            }
        }
        return rendered.joined(separator: "\n\n") + "\n"
    }

    /// The same text without the markers. The title, the headings and the labels sit right above what belongs to them.
    public var plainText: String {
        var text = ""
        for block in blocks {
            switch block {
            case .title(let line), .heading(let line): text += line + "\n"
            case .label(let runs): text += Self.plain(runs) + "\n"
            case .paragraph(let runs): text += Self.plain(runs) + "\n\n"
            case .list(let items): text += items.map { "- " + Self.plain($0) }.joined(separator: "\n") + "\n\n"
            }
        }
        if text.hasSuffix("\n\n") { text.removeLast() }
        return text
    }

    /// A fragment that formatted-text apps paste with headings and lists: `<h1>`, `<h2>`, `<p>` and `<ul>`.
    public var html: String {
        let rendered = blocks.map { block -> String in
            switch block {
            case .title(let text): "<h1>\(Self.escape(text))</h1>"
            case .heading(let text): "<h2>\(Self.escape(text))</h2>"
            case .label(let runs), .paragraph(let runs): "<p>\(Self.html(runs))</p>"
            case .list(let items): "<ul>" + items.map { "<li>\(Self.html($0))</li>" }.joined() + "</ul>"
            }
        }
        return "<meta charset=\"utf-8\">" + rendered.joined()
    }

    private static func markdown(_ runs: [Run]) -> String {
        runs.map { $0.isBold ? "**\($0.text)**" : $0.text }.joined()
    }

    private static func plain(_ runs: [Run]) -> String {
        runs.map(\.text).joined()
    }

    private static func html(_ runs: [Run]) -> String {
        runs.map { $0.isBold ? "<strong>\(escape($0.text))</strong>" : escape($0.text) }.joined()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
