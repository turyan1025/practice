import ActivityKit
import Foundation

/// What the Lock Screen / Dynamic Island countdown shows.
/// This file is part of both the app and the widget extension.
struct TrainTripAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var arrival: Date
        var alarmBy: Date
        /// 0 = just left, 1 = arrived.
        var progress: Double
        /// Distance to your stop in km, if GPS knows it.
        var distanceKm: Double?
        var isRinging: Bool
    }

    var trainNo: String
    var originName: String
    var destinationName: String
}
