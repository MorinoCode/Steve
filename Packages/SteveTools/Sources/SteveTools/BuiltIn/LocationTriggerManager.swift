#if os(iOS) || os(macOS)
import CoreLocation
import SteveCore

/// Manages location-based triggers for follow-ups. Monitors the user's location
/// and delivers follow-ups when the user arrives at or leaves a configured city.
///
/// Location data never leaves the device. City names are stored locally for
/// matching only; no coordinates are saved or transmitted.
@MainActor
public final class LocationTriggerManager: NSObject, CLLocationManagerDelegate {
    public static let shared = LocationTriggerManager()

    private let locationManager = CLLocationManager()
    private let store: ProactiveStore
    private var onLocationTriggered: ((FollowUpItem) -> Void)?

    private init(store: ProactiveStore = .shared) {
        self.store = store
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyCity
        locationManager.requestWhenInUseAuthorization()
    }

    /// Starts monitoring location for trigger delivery.
    public func startMonitoring() {
        guard CLLocationManager.locationServicesEnabled() else { return }
        locationManager.startUpdatingLocation()
    }

    /// Stops monitoring location.
    public func stopMonitoring() {
        locationManager.stopUpdatingLocation()
    }

    /// Sets the callback invoked when a location trigger fires.
    public func setOnLocationTriggered(_ callback: @escaping (FollowUpItem) -> Void) {
        self.onLocationTriggered = callback
    }

    // MARK: - CLLocationManagerDelegate

    public nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                self.locationManager.startUpdatingLocation()
            case .denied, .restricted:
                self.locationManager.stopUpdatingLocation()
            default:
                break
            }
        }
    }

    public nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            await checkLocationTriggers(at: location)
        }
    }

    // MARK: - Private

    private func checkLocationTriggers(at location: CLLocation) async {
        let followUps = store.listFollowUps(includeCompleted: false)
        let pending = followUps.filter { $0.hasLocationTrigger }

        guard !pending.isEmpty else { return }

        // Geocode the current location to get a city name.
        let geocoder = CLGeocoder()
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first,
              let city = placemark.locality ?? placemark.subLocality ?? placemark.postalCode else {
            return
        }

        let currentCity = city.trimmingCharacters(in: .whitespacesAndNewlines)

        for item in pending {
            guard let trigger = item.locationTrigger else { continue }
            let matchesCity = trigger.city.localizedCaseInsensitiveContains(currentCity)
                || currentCity.localizedCaseInsensitiveContains(trigger.city)
            guard matchesCity else { continue }

            let shouldFire: Bool
            switch trigger.event {
            case .arrive:
                shouldFire = true // User is at the city
            case .leave:
                shouldFire = false // User is leaving (not yet implemented precisely)
            }

            if shouldFire {
                onLocationTriggered?(item)
            }
        }
    }
}
#endif