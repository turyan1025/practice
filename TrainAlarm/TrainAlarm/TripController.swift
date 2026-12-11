import Foundation
import CoreLocation
import Observation
import UIKit
import UserNotifications

/// Names used for saved settings.
enum Keys {
    static let clientID = "tdxClientID"
    static let clientSecret = "tdxClientSecret"
    static let origin = "originStationID"
    static let destination = "destinationStationID"
    static let leadMinutes = "leadMinutes"
    static let wakeMode = "wakeMode"
    static let favorites = "favoriteRoutes"
    static let alarmSound = "alarmSound"
    static let loudness = "alarmLoudness"
    static let systemBackup = "useSystemBackupAlarm"
    static let activeTrip = "activeTrip"
}

/// The app's brain: plans the trip, watches the timetable and GPS, and rings the alarm.
@MainActor
@Observable
final class TripController {
    static let shared = TripController()

    enum Phase {
        case idle      // planning a trip
        case active    // on the train, waiting for the right moment (or snoozing)
        case ringing   // wake up!
    }

    /// The alarm stops by itself after this long, so it doesn't drain the battery in a bag.
    static let autoStopAfter: TimeInterval = 10 * 60
    static let snoozeLength: TimeInterval = 2 * 60
    /// The system backup alarm rings this long after the app's own alarm time.
    static let backupDelay: TimeInterval = 4 * 60

    // MARK: Planning

    var stations: [Station] = []
    var originID: String?
    var destinationID: String?
    var leadMinutes: Int = 5
    var wakeMode: WakeMode = .minutesBefore
    var favorites: [FavoriteRoute] = []
    var trains: [TrainOption] = []
    var isLoading = false
    var isStartingTrip = false
    var isLocating = false
    var errorMessage: String?
    var noticeMessage: String?
    var hasCredentials = false
    /// "I'm already on the train": trains that could be yours, best match first.
    var underwayTrains: [TrainUnderway] = []
    var isFindingTrain = false
    var findTrainMessage: String?

    // MARK: Alarm settings

    var alarmSound: AlarmSound = .beeps
    var loudness: Double = 0.8
    var useSystemBackup = false
    var backupMessage: String?

    // MARK: Trip in progress

    var phase: Phase = .idle
    var trip: Trip?
    var statusMessage = ""
    var ringReason = ""
    var serviceAlerts: [String] = []
    var distanceMeters: Double?
    /// How late the train is running, from GPS. Nil until there's a good reading.
    var delaySeconds: Double?
    var snoozedUntil: Date?
    var ringStartedAt: Date?

    // MARK: Device status

    var headphonesConnected = false
    var outputName = ""
    var volumePercent = 0
    var batteryPercent: Int?
    var isCharging = false
    var locationStatus: CLAuthorizationStatus = .notDetermined

    @ObservationIgnored private let audio = AlarmAudio()
    @ObservationIgnored private let location = LocationTracker()
    @ObservationIgnored private let backup = SystemBackupAlarm()
    @ObservationIgnored private let liveActivity = LiveActivityController()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastLocation: CLLocation?
    @ObservationIgnored private var delayTracker = DelayTracker()

    private init() {
        let defaults = UserDefaults.standard
        originID = defaults.string(forKey: Keys.origin)
        destinationID = defaults.string(forKey: Keys.destination)
        leadMinutes = (defaults.object(forKey: Keys.leadMinutes) as? Int) ?? 5
        wakeMode = defaults.string(forKey: Keys.wakeMode).flatMap(WakeMode.init(rawValue:)) ?? .minutesBefore
        alarmSound = defaults.string(forKey: Keys.alarmSound).flatMap(AlarmSound.init(rawValue:)) ?? .beeps
        loudness = (defaults.object(forKey: Keys.loudness) as? Double) ?? 0.8
        useSystemBackup = defaults.bool(forKey: Keys.systemBackup)
        if let data = defaults.data(forKey: Keys.favorites),
           let saved = try? JSONDecoder().decode([FavoriteRoute].self, from: data) {
            favorites = saved
        }
        stations = StationCache.load()
        if stations.isEmpty {
            stations = OfflineTimetable.bundled?.stationList ?? []
        }
        hasCredentials = !Keychain.get(Keys.clientID).isEmpty && !Keychain.get(Keys.clientSecret).isEmpty
        locationStatus = location.authorizationStatus
        UIDevice.current.isBatteryMonitoringEnabled = true
        refreshDeviceStatus()

        audio.onRouteChanged = { [weak self] in
            Task { @MainActor in self?.refreshDeviceStatus() }
        }
        location.onUpdate = { [weak self] newLocation in
            Task { @MainActor in self?.handle(newLocation) }
        }
        location.onEnterDestinationArea = { [weak self] in
            Task { @MainActor in
                self?.fire(reason: tr("You've entered the area around your stop.", "已進入目的地車站附近。"))
            }
        }
        location.onAuthorizationChange = { [weak self] status in
            Task { @MainActor in self?.locationStatus = status }
        }
        // "I'm awake" / "Snooze" buttons on the Lock Screen and Dynamic Island.
        AlarmIntentHandler.handler = { [weak self] action in
            guard let self else { return }
            switch action {
            case .stop:
                if self.phase == .ringing { self.stopTrip() }
            case .snooze:
                self.snooze()
            }
        }

        resumeSavedTrip()
    }

    // MARK: - Settings

    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(originID, forKey: Keys.origin)
        defaults.set(destinationID, forKey: Keys.destination)
        defaults.set(leadMinutes, forKey: Keys.leadMinutes)
        defaults.set(wakeMode.rawValue, forKey: Keys.wakeMode)
        defaults.set(alarmSound.rawValue, forKey: Keys.alarmSound)
        defaults.set(loudness, forKey: Keys.loudness)
        defaults.set(useSystemBackup, forKey: Keys.systemBackup)
        if let data = try? JSONEncoder().encode(favorites) {
            defaults.set(data, forKey: Keys.favorites)
        }
    }

    /// Called by the planner when the stations change: old train results no longer apply.
    func stationsChanged() {
        trains = []
        errorMessage = nil
        saveSettings()
    }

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

    /// Asks for permission to show the (silent) wake-up banner. Returns whether it's allowed.
    func requestNotificationPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false
    }

    func notificationsAllowed() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    var locationDescription: String {
        switch locationStatus {
        case .authorizedAlways: return tr("Always ✓", "永遠 ✓")
        case .authorizedWhenInUse: return tr("While using the app (works; 'Always' is safer)", "使用 App 期間（可用；「永遠」較保險）")
        case .denied: return tr("Denied — GPS backup is off", "已拒絕 — GPS 備援關閉")
        case .restricted: return tr("Restricted", "受限制")
        case .notDetermined: return tr("Not asked yet", "尚未詢問")
        @unknown default: return tr("Unknown", "未知")
        }
    }

    /// Turning the system backup alarm on asks iOS for alarm permission.
    func systemBackupToggled() async {
        backupMessage = nil
        if useSystemBackup {
            if !backup.isSupported {
                useSystemBackup = false
                backupMessage = tr("Needs iOS 26 or later.", "需要 iOS 26 以上。")
            } else if !(await backup.requestPermission()) {
                useSystemBackup = false
                backupMessage = tr("Alarm permission was not allowed. You can allow it in iPhone Settings.", "未取得鬧鐘權限，可到 iPhone 設定中允許。")
            }
        }
        saveSettings()
    }

    var systemBackupSupported: Bool { backup.isSupported }

    /// Plays a 3-second sample in headphones. Returns false if no headphones are connected.
    func previewSound() -> Bool {
        guard phase == .idle else { return false }
        return audio.preview(sound: alarmSound, loudness: loudness)
    }

    // MARK: - Favourites

    var isCurrentRouteFavorite: Bool {
        guard let originID, let destinationID else { return false }
        return favorites.contains(FavoriteRoute(originID: originID, destinationID: destinationID))
    }

    func toggleFavorite() {
        guard let originID, let destinationID, originID != destinationID else { return }
        let route = FavoriteRoute(originID: originID, destinationID: destinationID)
        if let index = favorites.firstIndex(of: route) {
            favorites.remove(at: index)
        } else {
            favorites.append(route)
        }
        saveSettings()
    }

    func removeFavorite(_ route: FavoriteRoute) {
        favorites.removeAll { $0 == route }
        saveSettings()
    }

    func apply(_ route: FavoriteRoute) {
        originID = route.originID
        destinationID = route.destinationID
        stationsChanged()
    }

    func stationName(_ id: String?) -> String {
        guard let id, let station = stations.first(where: { $0.id == id }) else { return "?" }
        return station.nameZh
    }

    // MARK: - Planning a trip

    func loadStations(force: Bool = false) async {
        guard hasCredentials else {
            if stations.isEmpty { stations = OfflineTimetable.bundled?.stationList ?? [] }
            return
        }
        guard force || stations.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await TDXClient.shared.stations()
            stations = list
            StationCache.save(list)
            errorMessage = nil
        } catch {
            if stations.isEmpty, let offline = OfflineTimetable.bundled {
                stations = offline.stationList
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Shown on the planner when trains come from the copy inside the app instead of live TDX data.
    var builtInTimetableNote: String? {
        guard !hasCredentials else { return nil }
        guard let offline = OfflineTimetable.bundled else {
            return tr("No timetable available. Add a TDX key in Settings.", "沒有可用的時刻表，請到設定輸入 TDX 金鑰。")
        }
        if offline.isStale() {
            return tr("The built-in timetable (\(offline.downloaded)) may be out of date. Double-check your train's times.",
                      "內建時刻表（\(offline.downloaded)）可能已過期，請再確認班次時間。")
        }
        return tr("Using the built-in THSR timetable (\(offline.downloaded)). Extra holiday trains may be missing.",
                  "使用內建高鐵時刻表（\(offline.downloaded)），連假加開班次可能不在其中。")
    }

    func swapStations() {
        let oldOrigin = originID
        originID = destinationID
        destinationID = oldOrigin
        stationsChanged()
    }

    /// Sets FROM to the THSR station closest to you.
    func useNearestStation() async {
        guard !stations.isEmpty else { return }
        isLocating = true
        defer { isLocating = false }
        noticeMessage = nil

        let tracker = location
        let here: CLLocation? = await withCheckedContinuation { continuation in
            tracker.requestOneLocation { result in
                continuation.resume(returning: result)
            }
        }
        guard let here else {
            noticeMessage = tr("Couldn't get your location. Check location permission in Settings.", "無法取得你的位置，請檢查定位權限。")
            return
        }
        var nearest: Station?
        var nearestDistance = Double.greatestFiniteMagnitude
        for station in stations {
            guard let spot = station.location else { continue }
            let distance = here.distance(from: spot)
            if distance < nearestDistance {
                nearest = station
                nearestDistance = distance
            }
        }
        guard let station = nearest else { return }

        originID = station.id
        if destinationID == station.id { destinationID = nil }
        stationsChanged()
        let km = String(format: "%.1f", nearestDistance / 1000)
        noticeMessage = tr("Nearest station: \(station.displayName) (\(km) km away).", "最近的車站：\(station.nameZh)（約 \(km) 公里）。")
    }

    func searchTrains() async {
        guard let originID, let destinationID, originID != destinationID else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let now = Date()
        var all: [TrainOption] = []
        if hasCredentials {
            do {
                all = try await TDXClient.shared.trains(from: originID, to: destinationID, on: now)
            } catch {
                guard let offline = OfflineTimetable.bundled else {
                    errorMessage = error.localizedDescription
                    return
                }
                all = offline.trains(from: originID, to: destinationID, on: now)
                noticeMessage = tr("TDX didn't respond, so these trains come from the built-in timetable.",
                                   "TDX 沒有回應，以下班次來自內建時刻表。")
            }
        } else if let offline = OfflineTimetable.bundled {
            all = offline.trains(from: originID, to: destinationID, on: now)
        } else {
            errorMessage = TDXError.missingCredentials.localizedDescription
            return
        }
        trains = all
            .filter { $0.arrival > now }
            .sorted { $0.departure < $1.departure }
        if trains.isEmpty {
            errorMessage = tr("No more trains between these stations today.", "今天這兩站之間已經沒有班次了。")
        }
    }

    /// "I'm already on the train": finds running trains near where you are now.
    func findMyTrain() async {
        isFindingTrain = true
        findTrainMessage = nil
        underwayTrains = []
        defer { isFindingTrain = false }

        guard let offline = OfflineTimetable.bundled else {
            findTrainMessage = tr("No timetable available.", "沒有可用的時刻表。")
            return
        }
        let tracker = location
        let here: CLLocation? = await withCheckedContinuation { continuation in
            tracker.requestOneLocation { result in
                continuation.resume(returning: result)
            }
        }
        guard let here else {
            findTrainMessage = tr("Couldn't get your location. Allow location in Settings, or plan the trip with the stations below.",
                                  "無法取得你的位置。請在設定中允許定位，或用下方的車站規劃行程。")
            return
        }
        let now = Date()
        underwayTrains = Array(OnboardFinder.candidates(
            trains: offline.allTrains(on: now, stations: stations), at: now, here: here
        ).prefix(4))
        if underwayTrains.isEmpty {
            findTrainMessage = tr("No THSR train should be near you right now. If you're on one, plan the trip with the stations below.",
                                  "目前你附近應該沒有高鐵列車。如果你在車上，請用下方的車站規劃行程。")
        }
    }

    /// Starts a trip on a train you're already on, getting off at `stops[destinationIndex]`.
    func startTrip(onboard train: TrainUnderway, destinationIndex: Int) {
        guard train.remainingIndexes.contains(destinationIndex) else { return }
        let stops = Array(train.stops[(train.nextIndex - 1)...destinationIndex])
        guard let first = stops.first, let last = stops.last,
              let departure = first.departure ?? first.arrival,
              let arrival = last.arrival ?? last.departure else { return }
        let origin = station(for: first)
        let destination = station(for: last)
        originID = origin.id
        destinationID = destination.id
        saveSettings()
        beginTrip(trainNo: train.trainNo, origin: origin, destination: destination,
                  departure: departure, arrival: arrival, stops: stops)
    }

    private func station(for stop: TrainStop) -> Station {
        stations.first { $0.id == stop.stationID }
            ?? Station(id: stop.stationID, nameZh: stop.nameZh, nameEn: stop.nameEn,
                       latitude: stop.latitude, longitude: stop.longitude)
    }

    /// Things worth knowing before you fall asleep. Empty if all is well.
    func startWarnings() -> [String] {
        refreshDeviceStatus()
        var warnings: [String] = []
        if !headphonesConnected {
            warnings.append(tr("No headphones: the alarm will only vibrate until you connect them.", "未連接耳機：連接前鬧鐘只會震動。"))
        }
        if let batteryPercent, batteryPercent < 20, !isCharging {
            warnings.append(tr("Battery is at \(batteryPercent)%. Tracking uses GPS, so it may run out.", "電量只剩 \(batteryPercent)%，追蹤會使用 GPS，可能撐不到。"))
        }
        if volumePercent < 30 {
            warnings.append(tr("Volume is at \(volumePercent)%. The alarm may be too quiet.", "音量只有 \(volumePercent)%，鬧鐘可能太小聲。"))
        }
        if locationStatus == .denied || locationStatus == .restricted {
            warnings.append(tr("Location is off, so only the timetable can wake you.", "定位已關閉，只能依時刻表叫醒你。"))
        }
        return warnings
    }

    func startTrip(with train: TrainOption) async {
        guard let origin = stations.first(where: { $0.id == originID }),
              let destination = stations.first(where: { $0.id == destinationID }) else { return }
        isStartingTrip = true
        defer { isStartingTrip = false }

        // The full list of stops (for "one stop before" and the progress bar).
        // If it can't be loaded, the trip still works with just your two stations.
        var stops: [TrainStop] = []
        var all: [TrainStop] = []
        if hasCredentials, let live = try? await TDXClient.shared.stops(trainNo: train.trainNo, stations: stations) {
            all = live
        }
        if all.isEmpty, let offline = OfflineTimetable.bundled {
            all = offline.stops(trainNo: train.trainNo, on: train.departure, stations: stations)
        }
        if let start = all.firstIndex(where: { $0.stationID == origin.id }),
           let end = all.lastIndex(where: { $0.stationID == destination.id }),
           start < end {
            stops = Array(all[start...end])
        }
        if stops.isEmpty {
            stops = [
                TrainStop(stationID: origin.id, nameZh: origin.nameZh, nameEn: origin.nameEn,
                          arrival: nil, departure: train.departure,
                          latitude: origin.latitude, longitude: origin.longitude),
                TrainStop(stationID: destination.id, nameZh: destination.nameZh, nameEn: destination.nameEn,
                          arrival: train.arrival, departure: nil,
                          latitude: destination.latitude, longitude: destination.longitude),
            ]
        }

        beginTrip(trainNo: train.trainNo, origin: origin, destination: destination,
                  departure: train.departure, arrival: train.arrival, stops: stops)
    }

    private func beginTrip(trainNo: String, origin: Station, destination: Station,
                           departure: Date, arrival: Date, stops: [TrainStop]) {
        let newTrip = Trip(
            trainNo: trainNo,
            origin: origin,
            destination: destination,
            departure: departure,
            arrival: arrival,
            leadMinutes: leadMinutes,
            isTest: false,
            wakeMode: wakeMode,
            stops: stops
        )
        begin(newTrip)
        if wakeMode == .oneStopBefore && newTrip.effectiveMode == .minutesBefore {
            noticeMessage = tr("This train doesn't stop between your stations, so it will wake you \(leadMinutes) min before arrival instead.",
                               "這班車在你的兩站之間不停靠，因此改為到站前 \(leadMinutes) 分鐘叫醒你。")
        }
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
            isTest: true,
            wakeMode: .minutesBefore,
            stops: []
        )
        begin(testTrip)
    }

    /// Stops the alarm (or cancels tracking) and goes back to planning.
    func stopTrip(autoStopped: Bool = false) {
        timer?.invalidate()
        timer = nil
        audio.stopAll()
        location.stop()
        backup.cancel()
        liveActivity.end()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UserDefaults.standard.removeObject(forKey: Keys.activeTrip)

        phase = .idle
        trip = nil
        statusMessage = ""
        ringReason = ""
        serviceAlerts = []
        distanceMeters = nil
        delaySeconds = nil
        delayTracker = DelayTracker()
        snoozedUntil = nil
        ringStartedAt = nil
        lastLocation = nil
        noticeMessage = autoStopped
            ? tr("The alarm stopped by itself after 10 minutes.", "鬧鐘響了 10 分鐘後已自動停止。")
            : nil
    }

    /// Silences the alarm for 2 minutes, then it rings again.
    func snooze() {
        guard phase == .ringing else { return }
        audio.stopRinging()
        phase = .active
        ringStartedAt = nil
        snoozedUntil = Date().addingTimeInterval(Self.snoozeLength)
        evaluate()
        updateLiveActivity(force: true)
    }

    // MARK: - Tracking

    private func begin(_ newTrip: Trip) {
        if phase != .idle { stopTrip() }
        trip = newTrip
        phase = .active
        noticeMessage = nil
        delaySeconds = nil
        delayTracker = DelayTracker()
        statusMessage = tr("Tracking…", "追蹤中…")
        save(newTrip)

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }

        do {
            try audio.startKeepAlive()
        } catch {
            statusMessage = tr("Couldn't start background audio: \(error.localizedDescription)", "無法啟動背景音訊：\(error.localizedDescription)")
        }

        if !newTrip.isTest, let coordinate = newTrip.destination.coordinate {
            let radius = max(3_000, Double(newTrip.leadMinutes) * 60 * WakeDecider.minAssumedSpeed)
            location.start(destination: coordinate, regionRadius: radius)
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }

        if !newTrip.isTest {
            if hasCredentials {
                Task { serviceAlerts = await TDXClient.shared.serviceAlerts() }
            }
            liveActivity.start(trip: newTrip, state: liveActivityState(for: newTrip))
            if useSystemBackup {
                let backupTime = max(newTrip.scheduledAlarm, Date()).addingTimeInterval(Self.backupDelay)
                let name = newTrip.destination.nameZh
                Task { await backup.schedule(at: backupTime, destinationName: name) }
            }
        }
        evaluate()
    }

    private func tick() {
        refreshDeviceStatus()
        if phase == .ringing, let started = ringStartedAt,
           Date().timeIntervalSince(started) >= Self.autoStopAfter {
            stopTrip(autoStopped: true)
            return
        }
        evaluate()
        updateLiveActivity()
    }

    private func handle(_ newLocation: CLLocation) {
        lastLocation = newLocation
        if let trip, !trip.isTest,
           newLocation.horizontalAccuracy >= 0, newLocation.horizontalAccuracy <= DelayEstimator.maxAccuracy,
           Date().timeIntervalSince(newLocation.timestamp) < 60,
           let delay = DelayEstimator.delay(at: newLocation.coordinate, now: newLocation.timestamp, stops: trip.stops) {
            delayTracker.add(delay, at: newLocation.timestamp)
        }
        evaluate()
    }

    /// Turns the latest GPS position into distances for the decision rules.
    private func currentFix(for trip: Trip, now: Date) -> GPSFix? {
        guard let here = lastLocation, let stop = trip.destination.location else { return nil }
        let fix = GPSFix(
            distanceToDestination: here.distance(from: stop),
            distanceFromOrigin: trip.origin.location.map { here.distance(from: $0) },
            horizontalAccuracy: here.horizontalAccuracy,
            age: now.timeIntervalSince(here.timestamp)
        )
        if fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= WakeDecider.maxAccuracy {
            distanceMeters = fix.distanceToDestination
        }
        return fix
    }

    /// Decides whether it's time to wake you. Runs every 5 seconds and on every GPS update.
    private func evaluate() {
        guard phase == .active, let trip else { return }
        let now = Date()

        if let until = snoozedUntil {
            if now >= until {
                snoozedUntil = nil
                fire(reason: tr("Snooze is over.", "貪睡時間到了。"))
            } else {
                statusMessage = tr("Snoozed until \(TaipeiTime.string(until)).", "貪睡至 \(TaipeiTime.string(until))。")
            }
            return
        }

        delaySeconds = trip.isTest ? nil : delayTracker.current(now: now)
        let input = WakeInput(
            now: now,
            isTest: trip.isTest,
            mode: trip.effectiveMode,
            scheduledAlarm: trip.scheduledAlarm,
            previousStopDistanceToDestination: trip.previousStopDistanceToDestination,
            gps: trip.isTest ? nil : currentFix(for: trip, now: now),
            delay: delaySeconds
        )

        switch WakeDecider.decide(input) {
        case .ring(let reason):
            fire(reason: describe(reason, trip: trip))
        case .wait(let reason):
            statusMessage = describe(reason, trip: trip)
            if case .trainLate = reason {
                moveBackupLater(trip: trip)
            }
        }
    }

    /// If the train is late, push the system backup alarm back so it doesn't ring too early.
    private func moveBackupLater(trip: Trip) {
        guard useSystemBackup, let current = backup.scheduledFor else { return }
        let wanted = expectedAlarm(for: trip).addingTimeInterval(Self.backupDelay)
        guard wanted.timeIntervalSince(current) > 120 else { return }
        let name = trip.destination.nameZh
        Task { await backup.schedule(at: wanted, destinationName: name) }
    }

    private func fire(reason: String) {
        guard phase == .active, let trip else { return }
        phase = .ringing
        ringReason = reason
        ringStartedAt = Date()
        snoozedUntil = nil
        refreshDeviceStatus()
        audio.startRinging(sound: alarmSound, loudness: loudness)
        // The app's own alarm is ringing, so the system backup (which could use the speaker) isn't needed.
        backup.cancel()
        statusMessage = headphonesConnected
            ? tr("Ringing in \(outputName).", "正在 \(outputName) 響鈴。")
            : tr("No headphones: vibrating only.", "未連接耳機：只震動。")
        updateLiveActivity(force: true)

        // A silent on-screen notification (never a sound, so the speaker stays quiet).
        let content = UNMutableNotificationContent()
        content.title = trip.isTest
            ? tr("Test alarm", "測試鬧鐘")
            : tr("Wake up! Next: \(trip.destination.displayName)", "起床！下一站：\(trip.destination.nameZh)")
        content.body = reason
        content.sound = nil
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: "wake-up", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Text for decisions

    private func describe(_ reason: RingReason, trip: Trip) -> String {
        switch reason {
        case .test:
            return tr("This was a test alarm.", "這是測試鬧鐘。")
        case .closeToStop:
            return tr("GPS: you're almost at \(trip.destination.displayName).",
                      "GPS：快到\(trip.destination.nameZh)了。")
        case .passedPreviousStop:
            let previous = trip.previousStop?.nameZh ?? ""
            return tr("You've passed \(previous). Yours is the next stop.", "已經過\(previous)，下一站就是你的。")
        case .timetable(let delay):
            let late = delay > 0
                ? tr(" The train is running about \(minutesText(delay)) late.", "列車晚了約 \(minutesText(delay))。")
                : ""
            if trip.effectiveMode == .oneStopBefore {
                let previous = trip.previousStop?.nameZh ?? ""
                return tr("The train is leaving \(previous).", "列車正駛離\(previous)。") + late
            }
            let arrival = TaipeiTime.string(expectedArrival(for: trip))
            return tr("About \(trip.leadMinutes) min before the \(arrival) arrival.",
                      "預計 \(arrival) 到站，提前 \(trip.leadMinutes) 分鐘叫醒。") + late
        }
    }

    private func describe(_ reason: WaitReason, trip: Trip) -> String {
        switch reason {
        case .testCountdown(let seconds):
            return tr("Test alarm in \(seconds)s. Lock your phone now.", "\(seconds) 秒後測試鬧鐘會響，請現在鎖定手機。")
        case .onSchedule:
            let time = TaipeiTime.string(trip.scheduledAlarm)
            return tr("All set. Alarm at \(time). If the train runs late, the alarm moves later to match.",
                      "已設定，\(time) 響鈴。列車誤點時，鬧鐘會跟著延後。")
        case .trainLate(let delay):
            let time = TaipeiTime.string(expectedAlarm(for: trip))
            return tr("The train is about \(minutesText(delay)) late, so the alarm moved to \(time).",
                      "列車晚了約 \(minutesText(delay))，鬧鐘已延到 \(time)。")
        }
    }

    // MARK: - Helpers

    func refreshDeviceStatus() {
        headphonesConnected = AlarmAudio.headphonesConnected
        outputName = AlarmAudio.outputName
        volumePercent = Int((AlarmAudio.systemVolume * 100).rounded())
        let device = UIDevice.current
        batteryPercent = device.batteryLevel >= 0 ? Int((device.batteryLevel * 100).rounded()) : nil
        isCharging = device.batteryState == .charging || device.batteryState == .full
    }

    /// When the train should reach your stop, counting any delay GPS has measured.
    func expectedArrival(for trip: Trip) -> Date {
        trip.arrival.addingTimeInterval(WakeDecider.shownDelay(delaySeconds))
    }

    /// When the alarm will ring by the timetable, moved later if the train is late.
    func expectedAlarm(for trip: Trip) -> Date {
        trip.scheduledAlarm.addingTimeInterval(WakeDecider.alarmShift(for: delaySeconds))
    }

    /// "On time", "4 min late", or why it isn't known yet.
    var delayText: String {
        guard let delaySeconds else {
            switch locationStatus {
            case .denied, .restricted: return tr("Timetable only", "僅依時刻表")
            default: return tr("Checking…", "確認中…")
            }
        }
        let late = WakeDecider.shownDelay(delaySeconds)
        return late > 0 ? tr("\(minutesText(late)) late", "晚 \(minutesText(late))") : tr("On time", "準點")
    }

    var isRunningLate: Bool { WakeDecider.shownDelay(delaySeconds) > 0 }

    /// The next stop and when the train should get there, e.g. "台中 07:32".
    func nextStopText(for trip: Trip, now: Date) -> String {
        let delay = WakeDecider.shownDelay(delaySeconds)
        guard let stop = DelayEstimator.nextStop(in: trip.stops, now: now, delay: delay),
              let time = stop.arrival ?? stop.departure else { return trip.destination.nameZh }
        return "\(stop.nameZh) \(TaipeiTime.string(time.addingTimeInterval(delay)))"
    }

    func minutesText(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return tr("\(minutes) min", "\(minutes) 分鐘")
    }

    private func liveActivityState(for trip: Trip) -> TrainTripAttributes.ContentState {
        TrainTripAttributes.ContentState(
            arrival: expectedArrival(for: trip),
            alarmBy: expectedAlarm(for: trip),
            progress: trip.progress(now: Date(), distanceToDestination: distanceMeters),
            distanceKm: distanceMeters.map { ($0 / 100).rounded() / 10 },
            isRinging: phase == .ringing
        )
    }

    private func updateLiveActivity(force: Bool = false) {
        guard let trip, !trip.isTest else { return }
        liveActivity.update(liveActivityState(for: trip), force: force)
    }

    private func save(_ trip: Trip) {
        if let data = try? JSONEncoder().encode(trip) {
            UserDefaults.standard.set(data, forKey: Keys.activeTrip)
        }
    }

    /// If iOS closed and relaunched the app mid-trip, pick the trip back up.
    private func resumeSavedTrip() {
        guard let data = UserDefaults.standard.data(forKey: Keys.activeTrip),
              let saved = try? JSONDecoder().decode(Trip.self, from: data) else {
            UserDefaults.standard.removeObject(forKey: Keys.activeTrip)
            return
        }
        if !saved.isTest, saved.arrival.addingTimeInterval(60 * 60) > Date() {
            begin(saved)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.activeTrip)
        }
    }
}
