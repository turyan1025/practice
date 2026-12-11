import Foundation
import CoreLocation

/// A THSR station (e.g. 台北 Taipei, 台中 Taichung).
struct Station: Codable, Hashable, Identifiable {
    let id: String          // TDX StationID, e.g. "1000" for Taipei
    let nameZh: String
    let nameEn: String
    let latitude: Double?
    let longitude: Double?

    var displayName: String {
        nameEn.isEmpty ? nameZh : "\(nameZh) \(nameEn)"
    }

    var location: CLLocation? {
        guard let latitude, let longitude else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude)
    }

    var coordinate: CLLocationCoordinate2D? {
        location?.coordinate
    }
}

/// One stop your train makes.
struct TrainStop: Codable, Hashable {
    let stationID: String
    let nameZh: String
    let nameEn: String
    let arrival: Date?
    let departure: Date?
    let latitude: Double?
    let longitude: Double?

    var location: CLLocation? {
        guard let latitude, let longitude else { return nil }
        return CLLocation(latitude: latitude, longitude: longitude)
    }
}

/// One train you can pick between your two stations today.
struct TrainOption: Identifiable, Hashable {
    let trainNo: String
    let departure: Date
    let arrival: Date
    let endingStationName: String

    var id: String { trainNo }

    var durationText: String {
        let minutes = Int(arrival.timeIntervalSince(departure) / 60)
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// A saved route, e.g. 台北 → 新竹.
struct FavoriteRoute: Codable, Hashable, Identifiable {
    let originID: String
    let destinationID: String

    var id: String { "\(originID)-\(destinationID)" }
}

/// The trip you're currently on. Saved to disk so it survives the app being relaunched.
struct Trip: Codable {
    let trainNo: String
    let origin: Station
    let destination: Station
    let departure: Date
    let arrival: Date
    let leadMinutes: Int
    let isTest: Bool
    let wakeMode: WakeMode
    /// Every stop from where you got on to your stop (both included). May be just those two.
    let stops: [TrainStop]

    /// The stop just before yours, if the train makes one after you board.
    var previousStop: TrainStop? {
        stops.count >= 3 ? stops[stops.count - 2] : nil
    }

    /// Stops between yours, for drawing on the progress bar.
    var intermediateStops: [TrainStop] {
        stops.count > 2 ? Array(stops.dropFirst().dropLast()) : []
    }

    /// "One stop before" only works when there is a stop between boarding and yours.
    var effectiveMode: WakeMode {
        wakeMode == .oneStopBefore && previousStop != nil ? .oneStopBefore : .minutesBefore
    }

    /// When the alarm goes off if we only go by the timetable.
    var scheduledAlarm: Date {
        if effectiveMode == .oneStopBefore, let previous = previousStop,
           let leaves = previous.departure ?? previous.arrival {
            return leaves
        }
        return arrival.addingTimeInterval(-Double(leadMinutes) * 60)
    }

    var previousStopDistanceToDestination: Double? {
        guard effectiveMode == .oneStopBefore,
              let previous = previousStop?.location,
              let destination = destination.location else { return nil }
        return previous.distance(from: destination)
    }

    /// 0 = just left, 1 = arrived. Uses GPS distance when known, otherwise the clock.
    func progress(now: Date, distanceToDestination: Double?) -> Double {
        if let remaining = distanceToDestination,
           let start = origin.location, let end = destination.location {
            let total = start.distance(from: end)
            if total > 0 { return clamp(1 - remaining / total) }
        }
        let total = arrival.timeIntervalSince(departure)
        guard total > 0 else { return 0 }
        return clamp(now.timeIntervalSince(departure) / total)
    }

    /// The next stop the train reaches, going by the timetable.
    func nextStop(now: Date) -> TrainStop? {
        stops.dropFirst().first { stop in
            guard let time = stop.arrival ?? stop.departure else { return false }
            return time > now
        }
    }

    /// How many stops are left until yours, yours included (at least 1 until you arrive).
    func stopsLeft(now: Date) -> Int {
        guard stops.count >= 2 else { return now < arrival ? 1 : 0 }
        return stops.dropFirst().filter { stop in
            guard let time = stop.arrival ?? stop.departure else { return false }
            return time > now
        }.count
    }

    /// Where each in-between stop sits on the progress bar (0...1).
    func intermediateStopPositions() -> [Double] {
        let start = origin.location
        let end = destination.location
        let total = (start != nil && end != nil) ? start!.distance(from: end!) : 0
        let duration = arrival.timeIntervalSince(departure)

        return intermediateStops.compactMap { stop in
            if total > 0, let location = stop.location, let end {
                return clamp(1 - location.distance(from: end) / total)
            }
            if duration > 0, let time = stop.arrival ?? stop.departure {
                return clamp(time.timeIntervalSince(departure) / duration)
            }
            return nil
        }
    }

    private func clamp(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

/// Times are shown in Taiwan time, whatever time zone the phone is set to.
enum TaipeiTime {
    static let zone = TimeZone(identifier: "Asia/Taipei") ?? .current

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func string(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    /// "2026-12-08" for the Taiwan calendar day of `date`.
    static func dayString(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// Joins a day ("2026-12-08") and a time ("06:15", seconds ignored).
    static func date(day: String, time: String?) -> Date? {
        guard let time else { return nil }
        return dateTimeFormatter.date(from: "\(day) \(time.prefix(5))")
    }

    /// 0 = Monday … 6 = Sunday, on the Taiwan calendar.
    static func weekdayIndex(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        return (weekday + 5) % 7
    }
}

/// Turns timetable rows ("06:15" style) into dated stops, handling trains that run past midnight.
enum StopTimeline {
    struct Row {
        let stationID: String
        let nameZh: String?
        let nameEn: String?
        let arrival: String?
        let departure: String?
    }

    static func build(day: String, rows: [Row], stations: [Station]) -> [TrainStop] {
        let byID = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextDay: Double = 24 * 60 * 60
        var previous: Date?
        return rows.map { row in
            var arrival = TaipeiTime.date(day: day, time: row.arrival)
            var departure = TaipeiTime.date(day: day, time: row.departure)
            // Times earlier than the stop before belong to the next day.
            if let last = previous, let value = arrival, value < last { arrival = value.addingTimeInterval(nextDay) }
            if let last = arrival ?? previous, let value = departure, value < last { departure = value.addingTimeInterval(nextDay) }
            previous = departure ?? arrival ?? previous

            let station = byID[row.stationID]
            return TrainStop(
                stationID: row.stationID,
                nameZh: station?.nameZh ?? row.nameZh ?? row.stationID,
                nameEn: station?.nameEn ?? row.nameEn ?? "",
                arrival: arrival,
                departure: departure,
                latitude: station?.latitude,
                longitude: station?.longitude
            )
        }
    }
}

/// Remembers the station list so it doesn't need downloading every time.
enum StationCache {
    private static let key = "cachedStations"

    static func load() -> [Station] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let stations = try? JSONDecoder().decode([Station].self, from: data) else { return [] }
        return stations
    }

    static func save(_ stations: [Station]) {
        if let data = try? JSONEncoder().encode(stations) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
