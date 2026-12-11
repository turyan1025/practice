import Foundation

/// How you want to be woken.
enum WakeMode: String, Codable, CaseIterable {
    /// A set number of minutes before arrival.
    case minutesBefore
    /// When the train leaves the stop before yours.
    case oneStopBefore
}

/// One GPS reading, already turned into distances.
struct GPSFix: Equatable {
    var distanceToDestination: Double   // meters
    var distanceFromOrigin: Double?     // meters; nil if the boarding station has no coordinates
    var horizontalAccuracy: Double      // meters; negative means invalid
    var age: TimeInterval               // seconds since the reading was taken
}

/// Everything needed to decide whether to ring right now.
struct WakeInput {
    var now: Date
    var isTest: Bool
    var mode: WakeMode
    /// When the timetable says to ring.
    var scheduledAlarm: Date
    /// One-stop mode: straight-line distance from the previous stop to your stop.
    var previousStopDistanceToDestination: Double?
    var gps: GPSFix?
}

enum WakeDecision: Equatable {
    case ring(RingReason)
    case wait(WaitReason)
}

enum RingReason: Equatable {
    case test
    case closeToStop
    case passedPreviousStop
    case timetable
}

enum WaitReason: Equatable {
    case testCountdown(seconds: Int)
    case onSchedule
}

/// The wake-up rules, kept free of iOS frameworks so they can be unit-tested.
///
/// 1. The timetable rings at the scheduled time (THSR is almost always on time).
/// 2. As a safety net, fresh GPS rings as soon as you're very close to your stop
///    (or, in one-stop mode, once you've passed the stop before yours).
enum WakeDecider {
    /// Used only to size the geofence around your station (~90 km/h).
    static let minAssumedSpeed: Double = 25
    /// Always ring once this close to your stop.
    static let wakeDistance: Double = 2_500
    /// Ignore GPS readings older than this.
    static let freshFixAge: TimeInterval = 120
    /// Ignore GPS readings less accurate than this.
    static let maxAccuracy: Double = 1_000
    /// GPS only rings once you're this far from where you got on.
    static let leftOriginDistance: Double = 1_500
    /// One-stop mode: you've passed the previous stop once you're this much closer than it.
    static let passedStopMargin: Double = 800

    static func isUsable(_ fix: GPSFix) -> Bool {
        fix.age < freshFixAge && fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= maxAccuracy
    }

    static func decide(_ input: WakeInput) -> WakeDecision {
        if input.isTest {
            if input.now >= input.scheduledAlarm { return .ring(.test) }
            let seconds = Int(input.scheduledAlarm.timeIntervalSince(input.now).rounded(.up))
            return .wait(.testCountdown(seconds: seconds))
        }

        if let fix = input.gps, isUsable(fix) {
            let leftOrigin = fix.distanceFromOrigin.map { $0 > leftOriginDistance } ?? true
            if leftOrigin {
                if fix.distanceToDestination <= wakeDistance { return .ring(.closeToStop) }
                if input.mode == .oneStopBefore, let previous = input.previousStopDistanceToDestination,
                   fix.distanceToDestination <= previous - passedStopMargin {
                    return .ring(.passedPreviousStop)
                }
            }
        }

        return input.now >= input.scheduledAlarm ? .ring(.timetable) : .wait(.onSchedule)
    }
}
