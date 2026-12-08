// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

/// The guide a new person sees at the first launch: a header with the step's title, the step, and the controls to move on.
public struct WelcomeGuideView: View {
    private let state: WelcomeGuideState
    private let actions: WelcomeGuideActions
    /// The step on screen, and the one sliding out while the step on screen slides in.
    @State private var displayed: WelcomeStep
    @State private var leaving: WelcomeStep?
    /// How far the slide has come, from 0 to 1.
    @State private var progress: CGFloat = 1
    @State private var isForward = true
    @State private var slideID = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let t = Strings()

    public init(state: WelcomeGuideState, actions: WelcomeGuideActions) {
        self.state = state
        self.actions = actions
        _displayed = State(initialValue: state.flow.current)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if let leaving {
                    step(leaving)
                        .offset(x: leavingOffset)
                        .opacity(reduceMotion ? 1 - progress : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                step(displayed)
                    .id(displayed)
                    .offset(x: displayedOffset)
                    .opacity(reduceMotion ? progress : 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            footer
        }
        .frame(width: WelcomeLayout.windowSize.width, height: WelcomeLayout.windowSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(BrandColor.accent)
        .onChange(of: state.flow.current) { old, new in slide(from: old, to: new) }
        .onAppear(perform: actions.refresh)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            AppIcon(size: 52)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            ZStack(alignment: .leading) {
                Text(t(displayed.titleKey))
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .id(displayed)
                    .transition(.opacity)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilitySortPriority(1)
            }
            .animation(WelcomeLayout.stepAnimation, value: displayed)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .frame(height: WelcomeLayout.headerHeight)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                colors: [BrandColor.accent.opacity(0.16), BrandColor.accent.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 14) {
            Button(t("welcome.back"), action: actions.back)
                .secondaryButton()
                .keyboardShortcut("[", modifiers: .command)
                .opacity(state.flow.isFirst ? 0 : 1)
                .disabled(state.flow.isFirst)
                .accessibilityHidden(state.flow.isFirst)
            Spacer(minLength: 0)
            if !state.flow.isLast {
                Button(t("welcome.skip"), action: actions.close)
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button(action: state.flow.isLast ? actions.close : actions.next) {
                Text(state.flow.isLast ? t("action.done") : t("welcome.continue")).frame(minWidth: 64)
            }
            .buttonStyle(ProminentButtonStyle(fill: BrandColor.accent, size: .compact))
            .keyboardShortcut(returnActivatesPrimary ? .defaultAction : nil)
        }
        .padding(.horizontal, 32)
        .frame(height: WelcomeLayout.footerHeight)
        .overlay { dots }
        .overlay(alignment: .top) { Divider() }
    }

    /// Return belongs to Activate while the key is to be entered.
    private var returnActivatesPrimary: Bool {
        !(state.flow.current == .license && state.license.form == .unlicensed)
    }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(state.flow.steps.indices, id: \.self) { index in
                Circle()
                    .fill(index == state.flow.index ? BrandColor.accent : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .animation(WelcomeLayout.stepAnimation, value: state.flow.index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t("welcome.step", state.flow.index + 1, state.flow.steps.count))
    }

    // MARK: Steps

    @ViewBuilder private func step(_ step: WelcomeStep) -> some View {
        switch step {
        case .intro: IntroStep()
        case .visibility: VisibilityStep()
        case .permissions: PermissionsStep(state: state.permissions, actions: actions.permissions)
        case .folder: FolderStep(state: state.folder, actions: actions)
        case .model: ModelStep(state: state.model, actions: actions.transcription)
        case .calls: CallsStep(state: state.calls, actions: actions)
        case .finishing: FinishingStep(state: state, actions: actions)
        case .license: LicenseStep(state: state.license, actions: actions.license)
        case .ready: ReadyStep(noteShortcut: state.noteShortcut)
        }
    }

    private var displayedOffset: CGFloat {
        reduceMotion ? 0 : (1 - progress) * WelcomeLayout.windowSize.width * (isForward ? 1 : -1)
    }

    private var leavingOffset: CGFloat {
        reduceMotion ? 0 : -progress * WelcomeLayout.windowSize.width * (isForward ? 1 : -1)
    }

    /// Slides the new step in from the side it comes from, or fades it in under Reduce Motion.
    private func slide(from old: WelcomeStep, to new: WelcomeStep) {
        let steps = state.flow.steps
        isForward = (steps.firstIndex(of: new) ?? 0) >= (steps.firstIndex(of: old) ?? 0)
        slideID += 1
        let id = slideID
        leaving = old
        displayed = new
        progress = 0
        AccessibilityNotification.Announcement(t(new.titleKey)).post()
        // The step must be drawn at its start before the slide runs.
        Task { @MainActor in
            withAnimation(WelcomeLayout.stepAnimation, completionCriteria: .logicallyComplete) {
                progress = 1
            } completion: {
                if slideID == id { leaving = nil }
            }
        }
    }
}
