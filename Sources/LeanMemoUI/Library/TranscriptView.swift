// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI

/// The transcript as paragraphs in a lazy list. Clicking one plays from its start; while playing, the list follows the playhead.
struct TranscriptView: View {
    /// After the person scrolls by hand, the list leaves the scroll position alone this long.
    private static let manualScrollPause: Duration = .seconds(5)

    let paragraphs: [TranscriptParagraph]
    /// The paragraphs that match the search, or nil when there is no search.
    let search: TranscriptSearch?
    let playback: PlaybackState
    let actions: LibraryActions
    @State private var scrolledByHand = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    var body: some View {
        ScrollViewReader { proxy in
            List(paragraphs) { paragraph in
                TranscriptRow(
                    paragraph: paragraph, isCurrent: paragraph.id == playback.currentParagraphID,
                    terms: search?.contains(paragraph.id) == true ? search?.terms ?? [] : [], isCurrentMatch: paragraph.id == search?.currentID,
                    play: { actions.playFrom(TimeInterval(paragraph.startMs) / 1000) })
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 1, leading: 14, bottom: 1, trailing: 14))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating { scrolledByHand = true }
            }
            .task(id: scrolledByHand) {
                guard scrolledByHand else { return }
                try? await Task.sleep(for: Self.manualScrollPause)
                guard !Task.isCancelled else { return }
                scrolledByHand = false
                follow(proxy)
            }
            .onChange(of: playback.currentParagraphID) {
                if !scrolledByHand { follow(proxy) }
            }
            .task {
                // The list has not laid out its rows when the transcript appears, so the first match is scrolled to a moment later.
                await Task.yield()
                if let id = search?.currentID { proxy.scrollTo(id, anchor: .center) }
            }
            .onChange(of: search?.currentID) { _, id in
                guard let id else { return }
                // A match the person stepped to is where they are reading, so the playhead does not take the list away for a while.
                scrolledByHand = true
                if reduceMotion {
                    proxy.scrollTo(id, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
                }
            }
            .overlay(alignment: .bottom) {
                if scrolledByHand, playback.isPlaying {
                    Button(t("transcript.jump")) {
                        scrolledByHand = false
                        follow(proxy)
                    }
                    .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                    .padding(.bottom, 14)
                }
            }
        }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard let id = playback.currentParagraphID, playback.isPlaying else { return }
        if reduceMotion {
            proxy.scrollTo(id, anchor: .center)
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
        }
    }
}

private struct TranscriptRow: View {
    let paragraph: TranscriptParagraph
    let isCurrent: Bool
    /// The words of the search to emphasise; empty when the paragraph does not match it.
    let terms: [String]
    /// The match the person has stepped to.
    let isCurrentMatch: Bool
    let play: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    private let t = Strings()

    var body: some View {
        let isMe = paragraph.track == .microphone
        let speaker = isMe ? t("transcript.me") : t("transcript.others")
        let time = ClockTime.string(milliseconds: paragraph.startMs)
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(isMe ? AnyShapeStyle(BrandColor.accent) : AnyShapeStyle(.secondary.opacity(contrast == .increased ? 1 : 0.55)))
                .frame(width: 3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(speaker)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isMe ? AnyShapeStyle(BrandColor.accent) : AnyShapeStyle(.secondary))
                Text(time)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: 52, alignment: .leading)
            Text(highlightedText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.trailing, 8)
        .background(rowTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        .contextMenu {
            Button(t("transcript.playFromHere"), systemImage: "play", action: play)
            Divider()
            Button(t("transcript.copy"), systemImage: "doc.on.doc") { copy(paragraph.text) }
            Button(t("transcript.copyTimes"), systemImage: "clock") { copy("\(speaker) \(time)\n\(paragraph.text)") }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(speaker), \(time), \(paragraph.text)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityAction(named: t("transcript.playFromHere"), play)
    }

    private var rowTint: Color {
        if isCurrent { return BrandColor.accent.opacity(contrast == .increased ? 0.22 : 0.12) }
        return isCurrentMatch ? BrandColor.accent.opacity(contrast == .increased ? 0.14 : 0.07) : .clear
    }

    /// The text with the found words on a tint of the accent colour, stronger on the match the person has stepped to.
    private var highlightedText: AttributedString {
        var text = AttributedString(paragraph.text)
        guard !terms.isEmpty else { return text }
        let strength = contrast == .increased ? (isCurrentMatch ? 0.7 : 0.5) : (isCurrentMatch ? 0.5 : 0.25)
        for range in TextMatches.ranges(in: paragraph.text, terms: terms) {
            if let found = Range(range, in: text) { text[found].backgroundColor = BrandColor.accent.opacity(strength) }
        }
        return text
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
