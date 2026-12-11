import CoreLocation
import Foundation

/// Works out how late your train is running, by comparing where you are (GPS) with where the
/// timetable says the train should be right now.
///
/// This replaces the old "GPS estimate" (distance ÷ speed), which jumped around because the
/// train keeps changing speed, stops at stations and loses GPS in tunnels. The timetable already
/// knows how long each part of the trip takes; GPS only has to say how far behind it you are.
enum DelayEstimator {
    /// Closer than this to a station counts as being at the station.
    static let stationRadius: Double = 1_000
    /// Farther than this from the line between two stops, and you're not on this train's route.
    static let maxOffRoute: Double = 10_000
    /// Only use readings at least this accurate.
    static let maxAccuracy: Double = 300

    /// Seconds behind the timetable (negative = ahead of it). Nil if `here` isn't on the route.
    static func delay(at here: CLLocationCoordinate2D, now: Date, stops: [TrainStop]) -> TimeInterval? {
        guard let window = scheduledWindow(at: here, stops: stops) else { return nil }
        if now < window.earliest { return now.timeIntervalSince(window.earliest) }
        if now > window.latest { return now.timeIntervalSince(window.latest) }
        return 0
    }

    /// When the timetable says the train should be at `here`: one moment between stations,
    /// or the whole stop (arrival to departure) at a station.
    static func scheduledWindow(at here: CLLocationCoordinate2D, stops: [TrainStop]) -> (earliest: Date, latest: Date)? {
        var best: (distance: Double, window: (earliest: Date, latest: Date))?
        for index in 0..<max(0, stops.count - 1) {
            let from = stops[index]
            let to = stops[index + 1]
            guard let a = from.location?.coordinate, let b = to.location?.coordinate,
                  let leaves = from.departure ?? from.arrival,
                  let reaches = to.arrival ?? to.departure else { continue }

            // Flatten the small area onto metres and find the closest point on the line A→B.
            let segment = offset(of: b, from: a)
            let point = offset(of: here, from: a)
            let lengthSquared = segment.x * segment.x + segment.y * segment.y
            let length = lengthSquared.squareRoot()
            let along = lengthSquared > 0
                ? min(max((point.x * segment.x + point.y * segment.y) / lengthSquared, 0), 1)
                : 0
            let dx = point.x - segment.x * along
            let dy = point.y - segment.y * along
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance <= maxOffRoute, best == nil || distance < best!.distance else { continue }

            let window: (earliest: Date, latest: Date)
            if along * length <= stationRadius {
                // At the station the train is leaving. Sitting there before departure is on time
                // (at the station you boarded, however early you got on).
                let arrived = index == 0 ? Date.distantPast : (from.arrival ?? leaves)
                window = (arrived, leaves)
            } else if (1 - along) * length <= stationRadius {
                // At the next station. Once at your own stop, staying there is on time.
                let departs = index + 1 == stops.count - 1 ? Date.distantFuture : (to.departure ?? reaches)
                window = (reaches, departs)
            } else {
                // Between the two: assume a steady pace from one station to the next.
                let moment = leaves.addingTimeInterval(reaches.timeIntervalSince(leaves) * along)
                window = (moment, moment)
            }
            best = (distance, window)
        }
        return best?.window
    }

    /// The next stop the train reaches, by the timetable plus the delay. Works in tunnels too.
    static func nextStop(in stops: [TrainStop], now: Date, delay: TimeInterval) -> TrainStop? {
        stops.dropFirst().first { stop in
            guard let time = stop.arrival ?? stop.departure else { return false }
            return time.addingTimeInterval(delay) > now
        }
    }

    private static func offset(of p: CLLocationCoordinate2D, from origin: CLLocationCoordinate2D) -> (x: Double, y: Double) {
        let metresPerDegree = 111_320.0
        return ((p.longitude - origin.longitude) * metresPerDegree * cos(origin.latitude * .pi / 180),
                (p.latitude - origin.latitude) * metresPerDegree)
    }
}

/// Smooths the delay readings, so one odd GPS reading can't move the alarm.
struct DelayTracker {
    /// At most one reading every this many seconds.
    static let spacing: TimeInterval = 30
    /// The delay is the middle value of this many recent readings.
    static let window = 3
    /// After this long without a reading (a long tunnel), forget the delay and trust the timetable.
    static let trustFor: TimeInterval = 15 * 60

    private(set) var readings: [(at: Date, seconds: TimeInterval)] = []

    mutating func add(_ seconds: TimeInterval, at date: Date) {
        if let last = readings.last, date.timeIntervalSince(last.at) < Self.spacing { return }
        readings.append((date, seconds))
        if readings.count > Self.window { readings.removeFirst(readings.count - Self.window) }
    }

    /// Seconds late (negative = early), or nil if there's no recent reading.
    func current(now: Date) -> TimeInterval? {
        guard let last = readings.last, now.timeIntervalSince(last.at) <= Self.trustFor else { return nil }
        // The middle value; with two readings, the smaller one (so the alarm errs early).
        let sorted = readings.map(\.seconds).sorted()
        return sorted[(sorted.count - 1) / 2]
    }
}
