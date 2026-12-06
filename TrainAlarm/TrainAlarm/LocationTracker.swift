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
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorizationChange?(manager.authorizationStatus)
    }
}
