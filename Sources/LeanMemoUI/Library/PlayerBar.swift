// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import LeanMemoCore
import SwiftUI

struct PlayerBar: View {
    static let skipSeconds: TimeInterval = 15

    let session: SessionSummary
    let isBlocked: Bool
    let playback: PlaybackState
    let actions: LibraryActions
    @State private var scrubbing: TimeInterval?
    @Environment(\.locale) private var locale
    private let t = Strings()

    var body: some View {
        // Until the player holds this session, the bar shows its start rather than another recording's position.
        let isLoaded = playback.sessionID == session.id
        let duration = isLoaded ? playback.duration : session.duration ?? 0
        let position = isLoaded ? min(scrubbing ?? playback.position, duration) : 0
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(ElapsedTime.string(position))
                    .frame(minWidth: 40, alignment: .leading)
                Slider(
                    value: Binding(get: { position }, set: { scrubbing = $0 }), in: 0...max(duration, 1),
                    onEditingChanged: { isEditing in
                        if !isEditing, let target = scrubbing {
                            actions.seek(target)
                            scrubbing = nil
                        }
                    }
                )
                .controlSize(.small)
                .disabled(!isLoaded || isBlocked)
                .accessibilityLabel(t("player.position"))
                .accessibilityValue(ElapsedTime.string(position))
                Text("−" + ElapsedTime.string(duration - position))
                    .frame(minWidth: 48, alignment: .trailing)
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            HStack(spacing: 14) {
                transport(isLoaded: isLoaded)
                Spacer(minLength: 8)
                speedPicker
                balancePicker
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { if isBlocked { Color.clear.help(t("player.blocked")) } }
    }

    private func transport(isLoaded: Bool) -> some View {
        let isPlaying = isLoaded && playback.isPlaying
        return HStack(spacing: 14) {
            Button { actions.skip(-Self.skipSeconds) } label: {
                Image(systemName: "gobackward.15").font(.title3)
            }
            .help(t("player.back"))
            .accessibilityLabel(t("player.back"))
            Button(action: actions.togglePlayback) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .foregroundStyle(BrandColor.accentInk)
                    .background(BrandColor.accent, in: Circle())
                    .opacity(isLoaded && !isBlocked ? 1 : 0.5)
            }
            .help(isPlaying ? t("player.pause") : t("player.play"))
            .accessibilityLabel(isPlaying ? t("player.pause") : t("player.play"))
            Button { actions.skip(Self.skipSeconds) } label: {
                Image(systemName: "goforward.15").font(.title3)
            }
            .help(t("player.forward"))
            .accessibilityLabel(t("player.forward"))
        }
        .buttonStyle(.plain)
        .disabled(!isLoaded || isBlocked)
    }

    private var speedPicker: some View {
        Picker(t("player.speed"), selection: Binding(get: { playback.speed }, set: { actions.setSpeed($0) })) {
            ForEach(PlaybackState.speeds, id: \.self) { speed in
                Text("\(speed, format: .number.locale(locale))×").tag(speed)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .help(t("player.speed"))
    }

    private var balancePicker: some View {
        Picker(t("player.balance"), selection: Binding(get: { playback.balance }, set: { actions.setBalance($0) })) {
            Text(t("player.both")).tag(PlaybackState.Balance.both)
            Text(t("transcript.me")).tag(PlaybackState.Balance.me)
            Text(t("transcript.others")).tag(PlaybackState.Balance.others)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help(t("player.balance"))
        .accessibilityLabel(t("player.balance"))
    }
}
