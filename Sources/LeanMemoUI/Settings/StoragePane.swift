// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import AppKit
import LeanMemoCore
import SwiftUI

public struct StoragePaneState: Equatable, Sendable {
    /// Nil until the first measurement has finished.
    public var usage: StorageUsage?
    public var isMeasuring: Bool
    public var retention: AudioRetention
    public var age: CleanUp.Age
    /// What a clean-up of `age` would cover; nil while it is being worked out.
    public var preview: CleanUp.Preview?
    public var isCleaning: Bool
    /// The result of the last clean-up.
    public var outcome: CleanUp.Outcome?

    public init(
        usage: StorageUsage?, isMeasuring: Bool, retention: AudioRetention, age: CleanUp.Age, preview: CleanUp.Preview?,
        isCleaning: Bool = false, outcome: CleanUp.Outcome? = nil
    ) {
        self.usage = usage
        self.isMeasuring = isMeasuring
        self.retention = retention
        self.age = age
        self.preview = preview
        self.isCleaning = isCleaning
        self.outcome = outcome
    }
}

public struct StoragePaneActions {
    public var appeared: () -> Void
    public var disappeared: () -> Void
    public var setAge: (CleanUp.Age) -> Void
    public var cleanUp: (CleanUp.Scope) -> Void
    public var setRetention: (AudioRetention) -> Void

    public init(
        appeared: @escaping () -> Void, disappeared: @escaping () -> Void, setAge: @escaping (CleanUp.Age) -> Void,
        cleanUp: @escaping (CleanUp.Scope) -> Void, setRetention: @escaping (AudioRetention) -> Void
    ) {
        self.appeared = appeared
        self.disappeared = disappeared
        self.setAge = setAge
        self.cleanUp = cleanUp
        self.setRetention = setRetention
    }
}

/// The kinds of data the usage bar and its legend tell apart.
enum StorageKind: CaseIterable {
    case audio, screenshots, transcripts, other

    var color: Color {
        switch self {
        case .audio: BrandColor.accent
        case .screenshots: BrandColor.paused
        case .transcripts: BrandColor.processing
        case .other: Color(nsColor: .systemGray)
        }
    }

    var titleKey: String {
        switch self {
        case .audio: "storage.audio"
        case .screenshots: "storage.screenshots"
        case .transcripts: "storage.transcripts"
        case .other: "storage.other"
        }
    }

    func bytes(in usage: StorageUsage) -> Int64 {
        switch self {
        case .audio: usage.audioBytes
        case .screenshots: usage.screenshotBytes
        case .transcripts: usage.databaseBytes
        case .other: usage.otherBytes
        }
    }
}

private extension Int64 {
    func fileSize(locale: Locale) -> String {
        formatted(.byteCount(style: .file, spellsOutZero: false).locale(locale))
    }
}

public struct StoragePane: View {
    private let state: StoragePaneState
    private let actions: StoragePaneActions
    @State private var isConfirming: Bool
    @Environment(\.locale) private var locale
    private let t = Strings()

    public init(state: StoragePaneState, actions: StoragePaneActions) {
        self.init(state: state, actions: actions, isConfirming: false)
    }

    init(state: StoragePaneState, actions: StoragePaneActions, isConfirming: Bool) {
        self.state = state
        self.actions = actions
        _isConfirming = State(initialValue: isConfirming)
    }

    public var body: some View {
        SettingsForm {
            usageSection
            retentionSection
            cleanUpSection
        }
        .onAppear(perform: actions.appeared)
        .onDisappear(perform: actions.disappeared)
        .sheet(isPresented: $isConfirming) {
            CleanUpConfirmation(
                count: state.preview?.count ?? 0, cancel: { isConfirming = false },
                confirm: { scope in
                    isConfirming = false
                    actions.cleanUp(scope)
                })
        }
    }

    // MARK: Usage

    private var usageSection: some View {
        Section {
            HStack {
                Text(t("storage.headline", state.usage?.totalBytes.fileSize(locale: locale) ?? "–"))
                    .font(.headline)
                Spacer()
                if state.isMeasuring { ProgressView().controlSize(.small) }
            }
            StorageBreakdown(usage: state.usage)
            diskRow
        }
    }

    // MARK: Automatic deletion

    private var retentionSection: some View {
        Section(t("storage.retention.title")) {
            Picker(t("storage.retention"), selection: Binding(get: { state.retention }, set: { actions.setRetention($0) })) {
                Text(t("retention.sevenDays")).tag(AudioRetention.days7)
                Text(t("retention.thirtyDays")).tag(AudioRetention.days30)
                Text(t("retention.ninetyDays")).tag(AudioRetention.days90)
                Text(t("retention.sixMonths")).tag(AudioRetention.days180)
                Text(t("retention.oneYear")).tag(AudioRetention.days365)
                Text(t("retention.forever")).tag(AudioRetention.forever)
            }
            Text(t("storage.retention.detail")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var diskRow: some View {
        let usage = state.usage
        return VStack(alignment: .leading, spacing: 6) {
            Text(usage.map(diskText) ?? "–").foregroundStyle(.secondary)
            DiskGauge(usage: usage)
        }
        .accessibilityElement(children: .combine)
    }

    private func diskText(_ usage: StorageUsage) -> String {
        t(
            "storage.disk", usage.volumeFreeBytes.fileSize(locale: locale), usage.volumeTotalBytes.fileSize(locale: locale),
            usage.volumeName)
    }

    // MARK: Clean up

    private var cleanUpSection: some View {
        Section(t("storage.cleanup")) {
            Text(t("storage.cleanup.detail")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker(t("storage.cleanup.age"), selection: Binding(get: { state.age }, set: { actions.setAge($0) })) {
                ForEach(CleanUp.Age.allCases, id: \.self) { Text(title(of: $0)).tag($0) }
            }
            .disabled(state.isCleaning)
            Text(summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let outcome = state.outcome, outcome.freedBytes > 0 || outcome.failed > 0 { outcomeLines(outcome) }
            HStack {
                Spacer()
                if state.isCleaning { ProgressView().controlSize(.small) }
                Button(t("storage.cleanup.button")) { isConfirming = true }
                    .disabled(state.isCleaning || (state.preview?.count ?? 0) == 0)
            }
            .secondaryButton()
        }
    }

    private func title(of age: CleanUp.Age) -> String {
        switch age {
        case .days7: t("retention.sevenDays")
        case .days30: t("retention.thirtyDays")
        case .days90: t("retention.ninetyDays")
        case .year: t("retention.oneYear")
        case .all: t("storage.age.all")
        }
    }

    private var summary: String {
        guard let preview = state.preview else { return "–" }
        guard preview.count > 0 else { return t("storage.cleanup.nothing") }
        let count = t.plural("storage.cleanup.count", count: preview.count)
        let audio = preview.audioBytes.fileSize(locale: locale)
        guard preview.screenshotBytes > 0 else { return t("storage.cleanup.summary.audio", count, audio) }
        return t("storage.cleanup.summary", count, audio, preview.screenshotBytes.fileSize(locale: locale))
    }

    private func outcomeLines(_ outcome: CleanUp.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if outcome.freedBytes > 0 {
                Text(t("storage.cleanup.freed", outcome.freedBytes.fileSize(locale: locale)))
            }
            if outcome.failed > 0 {
                Label {
                    Text(t.plural("storage.cleanup.failed", count: outcome.failed)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BrandColor.attention)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Usage bar

/// The stacked bar with its legend, read by VoiceOver as one element.
private struct StorageBreakdown: View {
    let usage: StorageUsage?
    @Environment(\.locale) private var locale
    private let t = Strings()

    private var rows: [(kind: StorageKind, bytes: Int64?)] {
        StorageKind.allCases
            .map { (kind: $0, bytes: usage.map($0.bytes(in:))) }
            .filter { $0.kind != .other || ($0.bytes ?? 0) > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StorageBar(segments: StorageKind.allCases.map { kind in (kind, usage.map(kind.bytes(in:)) ?? 0) })
            VStack(spacing: 4) {
                ForEach(rows, id: \.kind) { row in
                    HStack(spacing: 8) {
                        Circle().fill(row.kind.color).frame(width: 8, height: 8)
                        Text(t(row.kind.titleKey))
                        Spacer()
                        Text(size(row.bytes)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("storage.breakdown"))
        .accessibilityValue(rows.map { "\(t($0.kind.titleKey)): \(size($0.bytes))" }.joined(separator: ", "))
    }

    private func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "–" }
        return bytes == 0 ? t("storage.none") : bytes.fileSize(locale: locale)
    }
}

struct StorageBar: View {
    static let height: CGFloat = 14
    static let minimumSegmentWidth: CGFloat = 2

    let segments: [(kind: StorageKind, bytes: Int64)]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each kind's width: proportional to its bytes, but never thinner than `minimum` while it has any.
    static func widths(for bytes: [Int64], in available: CGFloat, minimum: CGFloat = minimumSegmentWidth) -> [CGFloat] {
        let total = bytes.reduce(0, +)
        guard total > 0 else { return bytes.map { _ in 0 } }
        let proportional = bytes.map { available * CGFloat($0) / CGFloat(total) }
        let thin = zip(bytes, proportional).filter { $0 > 0 && $1 < minimum }.count
        let roomy = zip(bytes, proportional).filter { $1 >= minimum }.map(\.1).reduce(0, +)
        let scale = roomy > 0 ? (available - CGFloat(thin) * minimum) / roomy : 1
        return zip(bytes, proportional).map { bytes, width in
            bytes == 0 ? 0 : width < minimum ? minimum : width * scale
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let widths = Self.widths(for: segments.map(\.bytes), in: proxy.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                HStack(spacing: 0) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        Rectangle().fill(segment.kind.color).frame(width: widths[index])
                    }
                }
                .clipShape(Capsule())
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: widths)
        }
        .frame(height: Self.height)
    }
}

// MARK: - Disk gauge

private struct DiskGauge: View {
    let usage: StorageUsage?

    private var filled: Double {
        guard let usage, usage.volumeTotalBytes > 0 else { return 0 }
        return min(max(1 - Double(usage.volumeFreeBytes) / Double(usage.volumeTotalBytes), 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(usage?.isLowOnSpace == true ? BrandColor.attention : Color(nsColor: .systemGray))
                    .frame(width: max(proxy.size.width * filled, filled > 0 ? 4 : 0))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: - Confirmation

/// The sheet that asks what a clean-up should delete. Cancel is the default button.
struct CleanUpConfirmation: View {
    let count: Int
    let cancel: () -> Void
    let confirm: (CleanUp.Scope) -> Void
    @State private var scope = CleanUp.Scope.filesOnly
    private let t = Strings()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t.plural("storage.cleanup.title", count: count)).font(.headline)
            Picker(t("storage.cleanup.scope"), selection: $scope) {
                option(.filesOnly, title: "storage.cleanup.filesOnly", detail: "storage.cleanup.filesOnly.detail")
                option(.everything, title: "storage.cleanup.everything", detail: "storage.cleanup.everything.detail")
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            HStack {
                Spacer()
                Button(t("action.cancel"), action: cancel).keyboardShortcut(.defaultAction)
                Button(t("storage.cleanup.delete"), role: .destructive) { confirm(scope) }
            }
            .secondaryButton()
        }
        .padding(20)
        .frame(width: 420)
    }

    private func option(_ value: CleanUp.Scope, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t(title))
            Text(t(detail)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .tag(value)
    }
}
