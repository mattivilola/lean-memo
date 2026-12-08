// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import LeanMemoCore
import Testing
@testable import LeanMemoUI

@Suite struct WelcomeFlowTests {
    private let licensed = LicenseManager.Status.licensed(.file(licenseID: "LM-1", email: "anna@example.com"))

    @Test func theOfficialBuildWithoutALicenceHasTheLicenceStepBeforeTheLastOne() {
        let flow = WelcomeFlow(flavor: .official, license: .unlicensed)
        #expect(flow.steps == [.intro, .visibility, .permissions, .folder, .model, .calls, .finishing, .license, .ready])
    }

    @Test func otherBuildsAndStatesHaveNoLicenceStep() {
        let others = [
            WelcomeFlow(flavor: .official, license: licensed), WelcomeFlow(flavor: .community, license: .community),
            WelcomeFlow(flavor: .community, license: .unlicensed),
        ]
        for flow in others {
            #expect(flow.steps == [.intro, .visibility, .permissions, .folder, .model, .calls, .finishing, .ready])
        }
    }

    @Test func movingThroughTheSteps() {
        var flow = WelcomeFlow(flavor: .community, license: .community)
        #expect(flow.current == .intro && flow.isFirst && !flow.isLast)
        flow.retreat()
        #expect(flow.current == .intro)
        flow.advance()
        #expect(flow.current == .visibility && !flow.isFirst)
        for _ in 0..<20 { flow.advance() }
        #expect(flow.current == .ready && flow.isLast)
        #expect(flow.index == flow.steps.count - 1)
        flow.retreat()
        #expect(flow.current == .finishing && !flow.isLast)
    }

    @Test func resumingAtAStepOfTheFlow() {
        let flow = WelcomeFlow(flavor: .community, license: .community, resumingAt: .permissions)
        #expect(flow.current == .permissions && flow.index == 2)
        #expect(WelcomeFlow(flavor: .official, license: .unlicensed, resumingAt: .license).current == .license)
    }

    @Test func resumingAtTheLicenceStepAfterActivationContinuesOnTheNextStep() {
        #expect(WelcomeFlow(flavor: .official, license: licensed, resumingAt: .license).current == .ready)
    }

    @Test func withoutASavedStepTheFlowStartsAtTheFirstStep() {
        #expect(WelcomeFlow(flavor: .community, license: .community, resumingAt: nil).current == .intro)
    }

    @Test func theLicenceStepStaysAfterTheLicenceIsActivated() {
        var flow = WelcomeFlow(flavor: .official, license: .unlicensed)
        for _ in 0..<7 { flow.advance() }
        #expect(flow.current == .license)
        // The flow was built when the guide opened; a licence activated since does not rebuild it.
        #expect(flow.steps.count == 9)
    }

    @Test(arguments: ["en", "fi", "es"]) func everyStepHasATitle(language: String) {
        for step in WelcomeStep.allCases {
            let title = L10n.string(step.titleKey, locale: Locale(identifier: language))
            #expect(title != step.titleKey && !title.isEmpty, "\(language): \(step)")
        }
    }
}
