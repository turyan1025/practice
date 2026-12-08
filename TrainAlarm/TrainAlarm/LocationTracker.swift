import CoreLocation

/// Follows your position during the trip, in two ways:
/// 1. Continuous GPS updates while the app is running (also in the background).
/// 2. A "geofence" circle around your stop. If iOS closes the app, entering
///    that circle relaunches it so it can still wake you (needs "Always" permission).
final class LocationTracker: NSObject, CLLocationManagerDelegate {
    var onUpdate: ((CLLocation) -> Void)?
    var onEnterDestinationArea: (() -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    private let manager = CLLocationManager()
    private let regionID = "destination"
    private var oneShotHandlers: [(CLLocation?) -> Void] = []

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters  // enough for trains, saves battery
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .notDetermined, .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    /// Gets your current position once (used for "nearest station"). Calls back with nil if it can't.
    func requestOneLocation(_ completion: @escaping (CLLocation?) -> Void) {
        oneShotHandlers.append(completion)
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()   // continues in locationManagerDidChangeAuthorization
        case .denied, .restricted:
            finishOneShot(nil)
        default:
            manager.requestLocation()
        }
    }

    private func finishOneShot(_ location: CLLocation?) {
        let handlers = oneShotHandlers
        oneShotHandlers = []
        handlers.forEach { $0(location) }
    }

    func start(destination: CLLocationCoordinate2D, regionRadius: CLLocationDistance) {
        requestPermission()
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()

        if CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) {
            let radius = min(regionRadius, manager.maximumRegionMonitoringDistance)
            let region = CLCircularRegion(center: destination, radius: radius, identifier: regionID)
            region.notifyOnEntry = true
            region.notifyOnExit = false
            manager.startMonitoring(for: region)
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
        manager.allowsBackgroundLocationUpdates = false
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let latest = locations.last {
            if !oneShotHandlers.isEmpty { finishOneShot(latest) }
            onUpdate?(latest)
        }
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        if region.identifier == regionID {
            onEnterDestinationArea?()
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Temporary GPS loss (tunnels, underground stations) is normal; the timetable covers it.
        if !oneShotHandlers.isEmpty { finishOneShot(nil) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorizationChange?(manager.authorizationStatus)
        guard !oneShotHandlers.isEmpty else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.requestLocation()
        case .denied, .restricted:
            finishOneShot(nil)
        default:
            break
        }
    }
}
