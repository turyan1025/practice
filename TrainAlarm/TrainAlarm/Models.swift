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

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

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

/// The trip you're currently on. Saved to disk so it survives the app being relaunched.
struct Trip: Codable {
    let trainNo: String
    let origin: Station
    let destination: Station
    let departure: Date
    let arrival: Date
    let leadMinutes: Int
    let isTest: Bool

    /// When the alarm goes off if we only go by the timetable.
    var scheduledAlarm: Date {
        arrival.addingTimeInterval(-Double(leadMinutes) * 60)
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

    static func string(_ date: Date) -> String {
        clockFormatter.string(from: date)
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
