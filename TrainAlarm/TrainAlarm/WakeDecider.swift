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
    /// How late the train is running, from GPS (DelayEstimator). Nil if unknown.
    var delay: TimeInterval?
}

enum WakeDecision: Equatable {
    case ring(RingReason)
    case wait(WaitReason)
}

enum RingReason: Equatable {
    case test
    case closeToStop
    case passedPreviousStop
    /// The timetable time, moved later by this many seconds because the train is late (0 = on time).
    case timetable(delay: TimeInterval)
}

enum WaitReason: Equatable {
    case testCountdown(seconds: Int)
    case onSchedule
    case trainLate(delay: TimeInterval)
}

/// The wake-up rules, kept free of iOS frameworks so they can be unit-tested.
///
/// 1. The timetable rings at the scheduled time,
/// 2. moved later to match when GPS shows the train running late.
/// 3. As a safety net, fresh GPS rings as soon as you're very close to your stop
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
    /// Less late than this counts as on time.
    static let lateThreshold: TimeInterval = 2 * 60
    /// When late, still ring this much earlier than the delay alone says, in case it's over-estimated.
    static let safetyMargin: TimeInterval = 60
    /// Never move the alarm later than this.
    static let maxShift: TimeInterval = 60 * 60

    static func isUsable(_ fix: GPSFix) -> Bool {
        fix.age < freshFixAge && fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= maxAccuracy
    }

    /// How much later than the timetable the train is, for showing to you. 0 when on time or unknown.
    static func shownDelay(_ delay: TimeInterval?) -> TimeInterval {
        guard let delay, delay >= lateThreshold else { return 0 }
        return delay
    }

    /// How much to move the alarm later. The alarm is never moved earlier.
    static func alarmShift(for delay: TimeInterval?) -> TimeInterval {
        let late = shownDelay(delay)
        guard late > 0 else { return 0 }
        return min(late - safetyMargin, maxShift)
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

        let shift = alarmShift(for: input.delay)
        if input.now >= input.scheduledAlarm.addingTimeInterval(shift) {
            return .ring(.timetable(delay: shift > 0 ? shownDelay(input.delay) : 0))
        }
        return shift > 0 ? .wait(.trainLate(delay: shownDelay(input.delay))) : .wait(.onSchedule)
    }
}
