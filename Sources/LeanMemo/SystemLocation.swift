// SPDX-FileCopyrightText: 2026 ILO Applications S.L.
// SPDX-License-Identifier: AGPL-3.0-or-later

import CoreLocation
import LeanMemoCore
import MapKit

enum LocationError: Error {
    case denied
    case unavailable
}

/// Finds where the Mac is with Core Location, and names the place with Apple's reverse geocoder. The coordinates and the nearby
/// Wi-Fi networks that macOS uses to find the location go to Apple; nothing else leaves the Mac.
struct SystemLocation: LocationProviding {
    var status: AccessStatus {
        Self.access(CLLocationManager().authorizationStatus)
    }

    func requestAccess() async -> AccessStatus {
        await LocationAuthorization().request()
    }

    func locate() async throws -> RecordingPlace {
        let location = try await Self.currentLocation()
        return RecordingPlace(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, name: await Self.placeName(of: location))
    }

    fileprivate static func access(_ status: CLAuthorizationStatus) -> AccessStatus {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// The first location macOS gives. The updates stop when the loop ends or the task is cancelled.
    private static func currentLocation() async throws -> CLLocation {
        for try await update in CLLocationUpdate.liveUpdates() {
            if update.authorizationDenied || update.authorizationRestricted { throw LocationError.denied }
            if let location = update.location, location.horizontalAccuracy >= 0 { return location }
        }
        throw LocationError.unavailable
    }

    /// "Valencia, Spain": the city and the country, in the person's language. Nil when Apple cannot name the place.
    @MainActor private static func placeName(of location: CLLocation) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        nonisolated(unsafe) let cancellable = request
        return await withTaskCancellationHandler {
            do {
                let representations = try await request.mapItems.first?.addressRepresentations
                let name = [representations?.cityName, representations?.regionName].compactMap { $0 }.joined(separator: ", ")
                return name.isEmpty ? nil : name
            } catch {
                AppLog.app.error("could not name the place: \(String(describing: error), privacy: .public)")
                return nil
            }
        } onCancel: {
            cancellable.cancel()
        }
    }
}

/// Asks for the Location permission and waits for the answer.
@MainActor
private final class LocationAuthorization: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<AccessStatus, Never>?

    func request() async -> AccessStatus {
        let current = SystemLocation.access(manager.authorizationStatus)
        guard current == .notAsked else { return current }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.delegate = self
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = SystemLocation.access(manager.authorizationStatus)
        MainActor.assumeIsolated {
            guard status != .notAsked else { return }
            continuation?.resume(returning: status)
            continuation = nil
            self.manager.delegate = nil
        }
    }
}
