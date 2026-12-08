import Foundation
import CoreLocation
import Observation
import UserNotifications

/// Names used for saved settings.
enum Keys {
    static let clientID = "tdxClientID"
    static let clientSecret = "tdxClientSecret"
    static let origin = "originStationID"
    static let destination = "destinationStationID"
    static let leadMinutes = "leadMinutes"
    static let activeTrip = "activeTrip"
}

/// Numbers that control when the alarm fires.
private enum Tuning {
    /// When estimating "time left" from GPS we never assume the train is slower than this
    /// (~90 km/h). That keeps the estimate on the early side, e.g. while stopped at a station.
    static let minAssumedSpeed: CLLocationSpeed = 25
    /// Always wake you once you're this close to the station.
    static let wakeDistance: CLLocationDistance = 2_500
    /// GPS readings older than this are ignored.
    static let freshFixAge: TimeInterval = 120
    /// GPS readings less accurate than this are ignored.
    static let maxAccuracy: CLLocationAccuracy = 1_000
    /// GPS only triggers after you're this far from the station you got on at.
    static let leftOriginDistance: CLLocationDistance = 1_500
    /// If GPS says you're still this much later than the timetable, wait for GPS.
    static let lateMargin: TimeInterval = 3 * 60
}

/// The app's brain: plans the trip, watches the timetable and GPS, and rings the alarm.
@MainActor
@Observable
final class TripController {
    static let shared = TripController()

    enum Phase {
        case idle      // planning a trip
        case active    // on the train, waiting for the right moment
        case ringing   // wake up!
    }

    // MARK: Planning

    var stations: [Station] = []
    var originID: String?
    var destinationID: String?
    var leadMinutes: Int = 5
    var trains: [TrainOption] = []
    var isLoading = false
    var errorMessage: String?
    var hasCredentials = false

    // MARK: Trip in progress

    var phase: Phase = .idle
    var trip: Trip?
    var statusMessage = ""
    var ringReason = ""
    var serviceAlerts: [String] = []
    var distanceMeters: Double?
    var gpsETASeconds: Double?
    var lastGPSUpdate: Date?

    // MARK: Device status

    var headphonesConnected = false
    var outputName = ""
    var volumePercent = 0
    var locationStatus: CLAuthorizationStatus = .notDetermined

    @ObservationIgnored private let audio = AlarmAudio()
    @ObservationIgnored private let location = LocationTracker()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastLocation: CLLocation?

    private init() {
        let defaults = UserDefaults.standard
        originID = defaults.string(forKey: Keys.origin)
        destinationID = defaults.string(forKey: Keys.destination)
        leadMinutes = (defaults.object(forKey: Keys.leadMinutes) as? Int) ?? 5
        stations = StationCache.load()
        hasCredentials = !Keychain.get(Keys.clientID).isEmpty && !Keychain.get(Keys.clientSecret).isEmpty
        locationStatus = location.authorizationStatus
        refreshDeviceStatus()

        audio.onRouteChanged = { [weak self] in
            Task { @MainActor in self?.refreshDeviceStatus() }
        }
        location.onUpdate = { [weak self] newLocation in
            Task { @MainActor in self?.handle(newLocation) }
        }
        location.onEnterDestinationArea = { [weak self] in
            Task { @MainActor in self?.fire(reason: "You've entered the area around your stop.") }
        }
        location.onAuthorizationChange = { [weak self] status in
            Task { @MainActor in self?.locationStatus = status }
        }

        resumeSavedTrip()
    }

    // MARK: - Settings

    func saveCredentials(id: String, secret: String) async {
        Keychain.set(id.trimmingCharacters(in: .whitespacesAndNewlines), for: Keys.clientID)
        Keychain.set(secret.trimmingCharacters(in: .whitespacesAndNewlines), for: Keys.clientSecret)
        hasCredentials = !Keychain.get(Keys.clientID).isEmpty && !Keychain.get(Keys.clientSecret).isEmpty
        await TDXClient.shared.resetToken()
        await loadStations(force: true)
    }

    func requestLocationPermission() {
        location.requestPermission()
    }

    var locationDescription: String {
        switch locationStatus {
        case .authorizedAlways: return "Always ✓"
        case .authorizedWhenInUse: return "While using the app (works; 'Always' is safer)"
        case .denied: return "Denied — GPS backup is off"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Unknown"
        }
    }

    // MARK: - Planning a trip

    /// Remembers your stations and lead time for next time. Called by the screen when they change.
    func plannerSettingsChanged(stationsChanged: Bool) {
        let defaults = UserDefaults.standard
        defaults.set(originID, forKey: Keys.origin)
        defaults.set(destinationID, forKey: Keys.destination)
        defaults.set(leadMinutes, forKey: Keys.leadMinutes)
        if stationsChanged {
            trains = []
            errorMessage = nil
        }
    }

    func loadStations(force: Bool = false) async {
        guard hasCredentials, force || stations.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await TDXClient.shared.stations()
            stations = list
            StationCache.save(list)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func swapStations() {
        let oldOrigin = originID
        originID = destinationID
        destinationID = oldOrigin
    }

    func searchTrains() async {
        guard let originID, let destinationID, originID != destinationID else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let all = try await TDXClient.shared.trains(from: originID, to: destinationID, on: Date())
            let now = Date()
            trains = all
                .filter { $0.arrival > now }
                .sorted { $0.departure < $1.departure }
            if trains.isEmpty {
                errorMessage = "No more trains between these stations today."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startTrip(with train: TrainOption) {
        guard let origin = stations.first(where: { $0.id == originID }),
              let destination = stations.first(where: { $0.id == destinationID }) else { return }
        let newTrip = Trip(
            trainNo: train.trainNo,
            origin: origin,
            destination: destination,
            departure: train.departure,
            arrival: train.arrival,
            leadMinutes: leadMinutes,
            isTest: false
        )
        begin(newTrip)
    }

    /// Rings 15 seconds from now, so you can check sound and vibration with the phone locked.
    func startTestAlarm() {
        let placeholder = Station(id: "test", nameZh: "測試", nameEn: "Test", latitude: nil, longitude: nil)
        let now = Date()
        let testTrip = Trip(
            trainNo: "TEST",
            origin: placeholder,
            destination: placeholder,
            departure: now,
            arrival: now.addingTimeInterval(15),
            leadMinutes: 0,
            isTest: true
        )
        begin(testTrip)
    }

    /// Stops the alarm (or cancels tracking) and goes back to planning.
    func stopTrip() {
        timer?.invalidate()
        timer = nil
        audio.stopAll()
        location.stop()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UserDefaults.standard.removeObject(forKey: Keys.activeTrip)

        phase = .idle
        trip = nil
        statusMessage = ""
        ringReason = ""
        serviceAlerts = []
        distanceMeters = nil
        gpsETASeconds = nil
        lastGPSUpdate = nil
        lastLocation = nil
    }

    // MARK: - Tracking

    private func begin(_ newTrip: Trip) {
        if phase != .idle { stopTrip() }
        trip = newTrip
        phase = .active
        statusMessage = "Tracking…"
        save(newTrip)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }

        do {
            try audio.startKeepAlive()
        } catch {
            statusMessage = "Couldn't start background audio: \(error.localizedDescription)"
        }

        if !newTrip.isTest, let coordinate = newTrip.destination.coordinate {
            let radius = max(3_000, Double(newTrip.leadMinutes) * 60 * Tuning.minAssumedSpeed)
            location.start(destination: coordinate, regionRadius: radius)
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }

        if !newTrip.isTest {
            Task { serviceAlerts = await TDXClient.shared.serviceAlerts() }
        }
        evaluate()
    }

    private func tick() {
        refreshDeviceStatus()
        evaluate()
    }

    private func handle(_ newLocation: CLLocation) {
        lastLocation = newLocation
        lastGPSUpdate = newLocation.timestamp
        evaluate()
    }

    /// Decides whether it's time to wake you. Runs every 5 seconds and on every GPS update.
    private func evaluate() {
        guard phase == .active, let trip else { return }
        let now = Date()

        if trip.isTest {
            if now >= trip.scheduledAlarm {
                fire(reason: "This was a test alarm.")
            } else {
                let seconds = Int(trip.scheduledAlarm.timeIntervalSince(now).rounded(.up))
                statusMessage = "Test alarm in \(seconds)s. Lock your phone now."
            }
            return
        }

        let leadSeconds = Double(trip.leadMinutes) * 60
        var gpsSaysLate = false

        // 1) GPS: how far away is the station, and roughly how long until we get there?
        if let here = lastLocation, let stop = trip.destination.location,
           now.timeIntervalSince(here.timestamp) < Tuning.freshFixAge,
           here.horizontalAccuracy >= 0, here.horizontalAccuracy <= Tuning.maxAccuracy {
            let distance = here.distance(from: stop)
            let eta = distance / max(here.speed, Tuning.minAssumedSpeed)
            distanceMeters = distance
            gpsETASeconds = eta

            let leftOrigin = trip.origin.location.map { here.distance(from: $0) > Tuning.leftOriginDistance } ?? true
            if leftOrigin && (distance <= Tuning.wakeDistance || eta <= leadSeconds) {
                fire(reason: "GPS: about \(minutesText(eta)) from \(trip.destination.displayName).")
                return
            }
            gpsSaysLate = eta > leadSeconds + Tuning.lateMargin
        }

        // 2) Timetable: ring at (arrival - lead time), unless fresh GPS clearly shows we're running late.
        if now >= trip.scheduledAlarm {
            if gpsSaysLate, let eta = gpsETASeconds {
                statusMessage = "Train seems late: GPS says about \(minutesText(eta)) to go. Waiting for GPS."
            } else {
                fire(reason: "Timetable: \(trip.leadMinutes) min before the \(TaipeiTime.string(trip.arrival)) arrival.")
            }
        } else {
            statusMessage = "All set. Alarm by \(TaipeiTime.string(trip.scheduledAlarm)) at the latest, earlier if GPS says you're close."
        }
    }

    private func fire(reason: String) {
        guard phase == .active, let trip else { return }
        phase = .ringing
        ringReason = reason
        refreshDeviceStatus()
        audio.startRinging()
        statusMessage = headphonesConnected
            ? "Ringing in \(outputName)."
            : "No headphones: vibrating only."

        // A silent on-screen notification (never a sound, so the speaker stays quiet).
        let content = UNMutableNotificationContent()
        content.title = trip.isTest ? "Test alarm" : "Wake up! Next: \(trip.destination.displayName)"
        content.body = reason
        content.sound = nil
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: "wake-up", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Helpers

    func refreshDeviceStatus() {
        headphonesConnected = AlarmAudio.headphonesConnected
        outputName = AlarmAudio.outputName
        volumePercent = Int((AlarmAudio.systemVolume * 100).rounded())
    }

    var distanceText: String {
        guard let distanceMeters else { return "Waiting for GPS…" }
        return String(format: "%.1f km", distanceMeters / 1000)
    }

    var etaText: String {
        guard let gpsETASeconds else { return "—" }
        return "about \(minutesText(gpsETASeconds))"
    }

    private func minutesText(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return "\(minutes) min"
    }

    private func save(_ trip: Trip) {
        if let data = try? JSONEncoder().encode(trip) {
            UserDefaults.standard.set(data, forKey: Keys.activeTrip)
        }
    }

    /// If iOS closed and relaunched the app mid-trip, pick the trip back up.
    private func resumeSavedTrip() {
        guard let data = UserDefaults.standard.data(forKey: Keys.activeTrip),
              let saved = try? JSONDecoder().decode(Trip.self, from: data) else { return }
        if !saved.isTest, saved.arrival.addingTimeInterval(60 * 60) > Date() {
            begin(saved)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.activeTrip)
        }
    }
}
