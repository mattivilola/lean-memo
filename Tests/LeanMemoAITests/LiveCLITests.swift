// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import LeanMemoCore
import Testing
import UniformTypeIdentifiers
@testable import LeanMemoAI

/// Starts the real `codex` and `agy`, so it makes real requests that count against the plan of whoever runs it. It runs only when asked:
/// `LEANMEMO_LIVE_CLI_TESTS=1 swift test --filter LiveCLITests`. A tool that is not installed, or not signed in, is left out.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["LEANMEMO_LIVE_CLI_TESTS"] == "1"))
struct LiveCLITests {
    private let schema = ResponseSchema(
        name: "answer", json: #"{"type":"object","properties":{"answer":{"type":"string"}},"required":["answer"],"additionalProperties":false}"#)

    /// The provider of a tool that is installed and signed in, or nil.
    private func provider(for kind: AIProviderKind) async -> (any LLMProvider)? {
        let tools = SubscriptionTools()
        guard let report = await tools.inspect(kind, chosenPath: nil), case .signedIn = report.signIn else { return nil }
        return tools.provider(for: kind, chosenPath: nil, model: "")
    }

    private func answer(_ data: Data) throws -> String {
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["answer"] as? String)
    }

    /// A white picture with one word in large black letters, as JPEG data.
    private func picture(of word: String) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 640, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 240))
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: CTFontCreateWithName("Helvetica-Bold" as CFString, 110, nil),
            kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1),
        ]
        let text = try #require(CFAttributedStringCreate(nil, word as CFString, attributes as CFDictionary))
        context.textPosition = CGPoint(x: 40, y: 90)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test(arguments: [AIProviderKind.codex, .antigravity]) func aTextRequestGetsAnAnswerInTheSchema(kind: AIProviderKind) async throws {
        guard let provider = await provider(for: kind) else { return }
        let data = try await provider.complete(
            system: "You answer with JSON only.", user: "Put the word pong in the answer field.", images: [], schema: schema)
        #expect(try answer(data).lowercased().contains("pong"))
    }

    @Test(arguments: [AIProviderKind.codex, .antigravity]) func aRequestWithAPictureReadsIt(kind: AIProviderKind) async throws {
        guard let provider = await provider(for: kind) else { return }
        let data = try await provider.complete(
            system: "You answer with JSON only.", user: "What word is written in the picture? Put it in the answer field.",
            images: [try picture(of: "BANANA")], schema: schema)
        #expect(try answer(data).lowercased().contains("banana"))
    }

    @Test(arguments: [AIProviderKind.codex, .antigravity]) func theNotesOfAMeetingAreWritten(kind: AIProviderKind) async throws {
        guard let provider = await provider(for: kind) else { return }
        let input = NotesInput(
            title: "Call", startedAt: Date(timeIntervalSince1970: 1_780_000_000), kind: .meeting, placeName: "Helsinki",
            eventTitle: "Launch planning", attendees: [SessionAttendee(name: "Anna Virtanen", email: "anna@example.com", isOrganizer: true)],
            paragraphs: [
                TranscriptParagraph(
                    id: 1, track: .system, startMs: 2_000, endMs: 9_000,
                    text: "Hi, Anna here from Northwind. Let us settle the launch date for the new app."),
                TranscriptParagraph(
                    id: 2, track: .microphone, startMs: 10_000, endMs: 18_000,
                    text: "I suggest the fifteenth of March. I will write the press release by Friday."),
                TranscriptParagraph(
                    id: 3, track: .system, startMs: 19_000, endMs: 27_000,
                    text: "Agreed, the fifteenth of March it is. Who books the venue is still open."),
            ])
        let notes = try await NotesWriter(provider: provider).write(input)
        #expect(!notes.summary.isEmpty)
        #expect(!notes.topics.isEmpty)
        #expect(notes.decisions.contains { $0.text.localizedCaseInsensitiveContains("March") })
        #expect(notes.actionItems.contains { $0.text.localizedCaseInsensitiveContains("press release") })
        #expect(notes.participants.contains { $0.name.localizedCaseInsensitiveContains("Anna") })
        #expect(notes.companies.contains { $0.localizedCaseInsensitiveContains("Northwind") })
    }

    @Test(arguments: [AIProviderKind.codex, .antigravity]) func aScreenshotIsDescribed(kind: AIProviderKind) async throws {
        guard let provider = await provider(for: kind) else { return }
        let description = try await ScreenshotDescriber(provider: provider).describe(
            jpeg: try picture(of: "BANANA"), meetingTitle: "Launch planning", offsetMs: 65_000, recognizedText: "BANANA")
        #expect(!description.description.isEmpty)
        #expect(description.searchText.localizedCaseInsensitiveContains("banana"))
    }
}
