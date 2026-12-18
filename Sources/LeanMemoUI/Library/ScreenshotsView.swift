// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import QuickLook
import SwiftUI

/// The Screenshots tab of a recording: one card per screenshot, in the order they were taken.
struct ScreenshotsView: View {
    /// How long the screenshot a citation pointed to stays marked.
    private static let markDuration: Duration = .seconds(2)

    let state: ScreenshotsState
    /// The screenshot to show, when a citation asked for one.
    let reveal: ScreenshotReveal?
    let actions: LibraryActions
    @State private var markedNumber: Int?
    @State private var previewedURL: URL?
    @State private var viewer: ScreenshotViewer?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    var body: some View {
        if state.cards.isEmpty {
            Placeholder(
                symbol: "camera", title: t("screenshots.none.title"), message: t("screenshots.none.message"),
                buttonTitle: t("screenshots.openRecordingSettings"), button: actions.showRecordingSettings)
        } else {
            let urls = state.cards.map(\.url)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(state.cards) { card in
                            ScreenshotCardView(
                                card: card, canDescribe: state.canDescribe, isMarked: isMarked(card), actions: actions,
                                preview: { showViewer(card.url, in: urls) }, quickLook: { previewedURL = card.url })
                                .id(card.id)
                        }
                    }
                    .padding(20)
                }
                .quickLookPreview($previewedURL, in: urls)
                .onChange(of: urls) { _, files in viewer?.updateFiles(files) }
                .onDisappear {
                    viewer?.close()
                    viewer = nil
                }
                .task {
                    // The cards have not been laid out when the tab appears, so the screenshot asked for is scrolled to a moment later.
                    await Task.yield()
                    if let reveal { show(reveal, proxy, animated: false) }
                }
                .onChange(of: reveal) { _, reveal in
                    if let reveal { show(reveal, proxy, animated: true) }
                }
                .task(id: markedNumber) {
                    guard markedNumber != nil else { return }
                    try? await Task.sleep(for: Self.markDuration)
                    guard !Task.isCancelled else { return }
                    markedNumber = nil
                }
            }
        }
    }

    private func showViewer(_ url: URL, in files: [URL]) {
        let window = viewer ?? ScreenshotViewer()
        viewer = window
        window.display(url, in: files)
        window.makeKeyAndOrderFront(nil)
    }

    /// A card that matches the search, or that a citation pointed to, is marked the way the transcript marks a match.
    private func isMarked(_ card: ScreenshotCard) -> Bool {
        card.isMatch || (markedNumber != nil && card.id == reveal?.screenshotID)
    }

    private func show(_ reveal: ScreenshotReveal, _ proxy: ScrollViewProxy, animated: Bool) {
        guard state.cards.contains(where: { $0.id == reveal.screenshotID }) else { return }
        markedNumber = reveal.number
        if reduceMotion || !animated {
            proxy.scrollTo(reveal.screenshotID, anchor: .center)
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(reveal.screenshotID, anchor: .center) }
        }
    }
}

private struct ScreenshotCardView: View {
    let card: ScreenshotCard
    let canDescribe: Bool
    let isMarked: Bool
    let actions: LibraryActions
    let preview: () -> Void
    let quickLook: () -> Void
    @State private var isExpanded = false
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.colorSchemeContrast) private var contrast
    private let t = Strings()

    private var screenshot: Screenshot { card.screenshot }
    private var id: Int64 { card.id }
    private var offsetMs: Int { screenshot.offsetMs ?? 0 }
    private var time: String { ClockTime.string(milliseconds: offsetMs) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ScreenshotThumbnail(
                url: card.url, pixelSize: CGSize(width: screenshot.width, height: screenshot.height), preview: preview)
            VStack(alignment: .leading, spacing: 8) {
                header
                if let description = screenshot.description {
                    described(description)
                }
                activity
                if let text = recognisedText {
                    DisclosureGroup(t("screenshots.textOnScreen")) {
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                    .font(.callout)
                }
                if let provenance {
                    Text(provenance)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(border, lineWidth: isMarked ? 1.5 : 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAction(named: t("notes.showInTranscript", time)) { actions.revealInTranscript(offsetMs) }
        .accessibilityAction(named: t("screenshots.view"), preview)
        .accessibilityAction(named: t("screenshots.quickLook"), quickLook)
        .accessibilityAction(named: t("screenshots.open")) { actions.openScreenshot(id) }
        .accessibilityAction(named: t("row.showInFinder")) { actions.showScreenshotInFinder(id) }
        .accessibilityActions {
            if canDescribe, card.activity != .describing {
                Button(describeTitle) { actions.describeScreenshot(id) }
            }
            if screenshot.description != nil {
                Button(t("screenshots.copyDescription")) { copyDescription() }
            }
        }
    }

    private var background: Color {
        isMarked ? BrandColor.accent.opacity(contrast == .increased ? 0.14 : 0.07) : Color.primary.opacity(0.04)
    }

    private var border: Color {
        isMarked ? BrandColor.accent.opacity(contrast == .increased ? 0.9 : 0.6) : Color.primary.opacity(contrast == .increased ? 0.3 : 0.1)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SourceChip(title: time, accessibilityLabel: t("notes.showInTranscript", time)) { actions.revealInTranscript(offsetMs) }
            Text(t("screenshots.origin.\(screenshot.origin.rawValue)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Menu {
                Button(t("screenshots.view"), systemImage: "photo", action: preview)
                Button(t("screenshots.quickLook"), systemImage: "eye", action: quickLook)
                Button(t("screenshots.open"), systemImage: "arrow.up.forward.app") { actions.openScreenshot(id) }
                Button(t("row.showInFinder"), systemImage: "folder") { actions.showScreenshotInFinder(id) }
                if canDescribe, card.activity != .describing {
                    Button(describeTitle, systemImage: "sparkles") { actions.describeScreenshot(id) }
                }
                if screenshot.description != nil {
                    Button(t("screenshots.copyDescription"), systemImage: "doc.on.doc", action: copyDescription)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(t("action.more"))
            .help(t("action.more"))
        }
    }

    private var describeTitle: String {
        screenshot.description == nil ? t("screenshots.describe") : t("screenshots.describeAgain")
    }

    @ViewBuilder private func described(_ description: ScreenshotDescription) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titleLine(description))
                .fontWeight(.medium)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            LimitedText(text: description.description, lineLimit: 4, isExpanded: $isExpanded)
            if let line = peopleLine(description) {
                Text(line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var activity: some View {
        switch card.activity {
        case .describing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(t("screenshots.describing")).font(.callout).foregroundStyle(.secondary)
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(t.message(for: error)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
                .font(.callout)
                if canDescribe {
                    Button(t("notes.retry")) { actions.describeScreenshot(id) }.secondaryButton().controlSize(.small)
                }
            }
        case nil:
            EmptyView()
        }
    }

    /// The description's title and the kind of picture: "Q3 plan · Slide".
    private func titleLine(_ description: ScreenshotDescription) -> String {
        let kind = t(description.kind.localizationKey)
        return [description.title, kind].compactMap { $0 }.joined(separator: " · ")
    }

    private func peopleLine(_ description: ScreenshotDescription) -> String? {
        let names = description.people + description.companies
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    private var recognisedText: String? {
        let text = screenshot.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    /// "AI-generated by gpt-6-luna", and where the picture was sent unless that was this Mac.
    private var provenance: String? {
        guard let source = screenshot.descriptionSource else { return nil }
        var parts = [t("ai.generated", source.model)]
        if !source.isLocal { parts.append(t("ai.sentTo", source.host)) }
        return parts.joined(separator: " · ")
    }

    private var accessibilityLabel: String {
        var parts = [time, t("screenshots.origin.\(screenshot.origin.rawValue)")]
        if let description = screenshot.description {
            parts += [titleLine(description), description.description]
        } else if let text = recognisedText {
            parts.append(text)
        }
        return parts.joined(separator: ", ")
    }

    private func copyDescription() {
        guard let description = screenshot.description else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(description.description, forType: .string)
    }
}

/// Text that stops after a number of lines, with "Show more" under it that opens the rest in place while there is more to show.
private struct LimitedText: View {
    private struct FullHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private struct ShownHeight: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    let text: String
    let lineLimit: Int
    @Binding var isExpanded: Bool
    @State private var isCut = false
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text)
                .lineLimit(isExpanded ? nil : lineLimit)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { Color.clear.preference(key: ShownHeight.self, value: $0.size.height) })
                .background(
                    // The same text without a limit, only to learn how tall it would be.
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .background(GeometryReader { Color.clear.preference(key: FullHeight.self, value: $0.size.height) }))
            if isCut, !isExpanded {
                Button(t("screenshots.showMore")) { isExpanded = true }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(BrandColor.accent)
            }
        }
        .onPreferenceChange(FullHeight.self) { fullHeight = $0; update() }
        .onPreferenceChange(ShownHeight.self) { shownHeight = $0; update() }
    }

    private func update() {
        isCut = fullHeight > shownHeight + 1
    }
}
