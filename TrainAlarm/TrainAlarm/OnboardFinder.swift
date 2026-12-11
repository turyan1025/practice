import CoreLocation
import Foundation

/// A train that's running right now and might be the one you're sitting on.
struct TrainUnderway: Identifiable, Hashable {
    let trainNo: String
    /// Every stop the train makes today, with times.
    let stops: [TrainStop]
    /// The next stop the train will reach (always at least 1).
    let nextIndex: Int
    /// How far you are from where this train should be, in metres.
    let distanceFromExpected: Double

    var id: String { trainNo }
    /// The stop it left most recently. A trip started on board begins here.
    var lastStop: TrainStop { stops[nextIndex - 1] }
    var nextStop: TrainStop { stops[nextIndex] }
    var endingStationName: String { stops.last?.nameZh ?? "" }
    /// Indexes of the stops you could still get off at.
    var remainingIndexes: Range<Int> { nextIndex..<stops.count }
}

/// Works out which train you're probably on, from the time and your GPS position.
enum OnboardFinder {
    /// Farther than this from where a train should be, and it isn't yours.
    static let maxDistance: Double = 15_000
    /// Trains can run a little late, so also compare with where it was up to this long ago.
    static let maxLateness: TimeInterval = 10 * 60
    /// A train counts as running from this long before it leaves its first station.
    static let boardingWindow: TimeInterval = 5 * 60

    /// Where a train should be at `now` according to the timetable, and the index of its
    /// next stop. Nil if it hasn't started yet or has already finished.
    static func expectedPosition(of stops: [TrainStop], at now: Date) -> (location: CLLocation, nextIndex: Int)? {
        guard stops.count >= 2 else { return nil }
        for index in 0..<(stops.count - 1) {
            let here = stops[index]
            let next = stops[index + 1]
            guard let hereLocation = here.location, let nextLocation = next.location,
                  let leaves = here.departure ?? here.arrival,
                  let reaches = next.arrival ?? next.departure else { continue }

            // Waiting at this station before leaving (the first station: shortly before departure).
            let arrivedHere = index == 0 ? leaves.addingTimeInterval(-boardingWindow) : (here.arrival ?? leaves)
            if now >= arrivedHere && now < leaves {
                return (hereLocation, index + 1)
            }
            // Between this station and the next.
            if now >= leaves && now <= reaches {
                let total = reaches.timeIntervalSince(leaves)
                let fraction = total > 0 ? now.timeIntervalSince(leaves) / total : 1
                return (interpolate(hereLocation, nextLocation, fraction), index + 1)
            }
        }
        return nil
    }

    /// Running trains close to `here`, best match first.
    static func candidates(trains: [(trainNo: String, stops: [TrainStop])], at now: Date, here: CLLocation) -> [TrainUnderway] {
        var results: [TrainUnderway] = []
        for train in trains {
            // Compare with where it should be now, or a few minutes ago if it's running late.
            var best: (distance: Double, nextIndex: Int)?
            for lateMinutes in stride(from: 0, through: Int(maxLateness / 60), by: 2) {
                let moment = now.addingTimeInterval(-Double(lateMinutes) * 60)
                guard let expected = expectedPosition(of: train.stops, at: moment) else { continue }
                let distance = here.distance(from: expected.location)
                if best == nil || distance < best!.distance {
                    best = (distance, expected.nextIndex)
                }
            }
            guard let match = best, match.distance <= maxDistance + max(0, here.horizontalAccuracy) else { continue }
            guard isHeadingTheRightWay(here, stops: train.stops, nextIndex: match.nextIndex) else { continue }
            results.append(TrainUnderway(trainNo: train.trainNo, stops: train.stops,
                                         nextIndex: match.nextIndex, distanceFromExpected: match.distance))
        }
        return results.sorted { $0.distanceFromExpected < $1.distanceFromExpected }
    }

    /// When the phone knows which way you're moving, drop trains going the other way.
    static func isHeadingTheRightWay(_ here: CLLocation, stops: [TrainStop], nextIndex: Int) -> Bool {
        guard here.course >= 0, here.speed > 10,
              let from = stops[nextIndex - 1].location, let to = stops[nextIndex].location else { return true }
        let trainBearing = bearing(from: from.coordinate, to: to.coordinate)
        var difference = abs(trainBearing - here.course).truncatingRemainder(dividingBy: 360)
        if difference > 180 { difference = 360 - difference }
        return difference <= 90
    }

    private static func interpolate(_ a: CLLocation, _ b: CLLocation, _ fraction: Double) -> CLLocation {
        let f = min(max(fraction, 0), 1)
        return CLLocation(
            latitude: a.coordinate.latitude + (b.coordinate.latitude - a.coordinate.latitude) * f,
            longitude: a.coordinate.longitude + (b.coordinate.longitude - a.coordinate.longitude) * f
        )
    }

    /// Compass direction from one point to another, in degrees (0 = north, 90 = east).
    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let deltaLon = (b.longitude - a.longitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }
}
