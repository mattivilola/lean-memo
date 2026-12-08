// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreGraphics
import Foundation
import Synchronization
@testable import LeanMemoCore

/// A solid picture, for tests that must never look at the real screen.
func makeImage(width: Int = 64, height: Int = 40, red: CGFloat = 0.2) -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.displayP3),
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
        let image = {
            context.setFillColor(red: red, green: 0.5, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage()
        }()
    else { fatalError("the test image could not be drawn") }
    return image
}

struct FakeCaptureError: Error {}

final class FakeScreenCapturer: ScreenCapturing {
    private struct State {
        var isPermitted = true
        var fails = false
        var points: [CGPoint] = []
        var permissionRequests = 0
    }

    private let state = Mutex(State())

    var isPermitted: Bool {
        get { state.withLock { $0.isPermitted } }
        set { state.withLock { $0.isPermitted = newValue } }
    }

    var fails: Bool {
        get { state.withLock { $0.fails } }
        set { state.withLock { $0.fails = newValue } }
    }

    var points: [CGPoint] { state.withLock { $0.points } }
    var permissionRequests: Int { state.withLock { $0.permissionRequests } }

    func requestPermission() {
        state.withLock { $0.permissionRequests += 1 }
    }

    func capture(displayAt point: CGPoint) async throws -> CapturedScreen {
        let shouldFail = state.withLock {
            $0.points.append(point)
            return $0.fails
        }
        if shouldFail { throw FakeCaptureError() }
        return CapturedScreen(image: makeImage(), displayName: "Studio Display", displayID: 7)
    }
}

final class FakeTextRecognizer: TextRecognizing {
    private let state = Mutex((text: "Quarterly plan", fails: false, calls: 0))

    var text: String {
        get { state.withLock { $0.text } }
        set { state.withLock { $0.text = newValue } }
    }

    var fails: Bool {
        get { state.withLock { $0.fails } }
        set { state.withLock { $0.fails = newValue } }
    }

    var calls: Int { state.withLock { $0.calls } }

    func recognizeText(in image: CGImage) async throws -> String {
        let result = state.withLock {
            $0.calls += 1
            return ($0.text, $0.fails)
        }
        if result.1 { throw FakeCaptureError() }
        return result.0
    }
}
