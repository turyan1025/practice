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
    var speed: Double                   // meters/second; negative means unknown
    var horizontalAccuracy: Double      // meters; negative means invalid
    var age: TimeInterval               // seconds since the reading was taken
}

/// Everything needed to decide whether to ring right now.
struct WakeInput {
    var now: Date
    var isTest: Bool
    var mode: WakeMode
    var leadSeconds: TimeInterval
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
    case gpsClose(etaSeconds: Double)
    case passedPreviousStop
    case timetable
}

enum WaitReason: Equatable {
    case testCountdown(seconds: Int)
    case onSchedule
    case trainLate(etaSeconds: Double)
}

/// The wake-up rules, kept free of iOS frameworks so they can be unit-tested.
///
/// 1. Fresh, accurate GPS (after you've left your boarding station) rings early when you're close.
/// 2. Otherwise the timetable rings at the scheduled time,
/// 3. unless fresh GPS clearly shows the train is running late, in which case it waits for GPS.
enum WakeDecider {
    /// Never assume the train is slower than this (~90 km/h) when estimating time left,
    /// so estimates err on the early side (e.g. while stopped at a station).
    static let minAssumedSpeed: Double = 25
    /// Always ring once this close to your stop.
    static let wakeDistance: Double = 2_500
    /// Ignore GPS readings older than this.
    static let freshFixAge: TimeInterval = 120
    /// Ignore GPS readings less accurate than this.
    static let maxAccuracy: Double = 1_000
    /// GPS only rings once you're this far from where you got on.
    static let leftOriginDistance: Double = 1_500
    /// Minutes mode: GPS must be this much later than the timetable to count as "late".
    static let lateMargin: TimeInterval = 3 * 60
    /// One-stop mode: you've passed the previous stop once you're this much closer than it.
    static let passedStopMargin: Double = 800
    /// One-stop mode: you haven't reached the previous stop yet if you're this much further than it.
    static let notYetAtStopMargin: Double = 2_000

    static func estimatedSeconds(distance: Double, speed: Double) -> Double {
        distance / max(speed, minAssumedSpeed)
    }

    static func isUsable(_ fix: GPSFix) -> Bool {
        fix.age < freshFixAge && fix.horizontalAccuracy >= 0 && fix.horizontalAccuracy <= maxAccuracy
    }

    static func decide(_ input: WakeInput) -> WakeDecision {
        if input.isTest {
            if input.now >= input.scheduledAlarm { return .ring(.test) }
            let seconds = Int(input.scheduledAlarm.timeIntervalSince(input.now).rounded(.up))
            return .wait(.testCountdown(seconds: seconds))
        }

        var lateETA: Double?

        if let fix = input.gps, isUsable(fix) {
            let eta = estimatedSeconds(distance: fix.distanceToDestination, speed: fix.speed)
            let leftOrigin = fix.distanceFromOrigin.map { $0 > leftOriginDistance } ?? true

            if leftOrigin {
                if fix.distanceToDestination <= wakeDistance {
                    return .ring(.gpsClose(etaSeconds: eta))
                }
                switch input.mode {
                case .minutesBefore:
                    if eta <= input.leadSeconds { return .ring(.gpsClose(etaSeconds: eta)) }
                case .oneStopBefore:
                    if let previous = input.previousStopDistanceToDestination,
                       fix.distanceToDestination <= previous - passedStopMargin {
                        return .ring(.passedPreviousStop)
                    }
                }
            }

            switch input.mode {
            case .minutesBefore:
                if eta > input.leadSeconds + lateMargin { lateETA = eta }
            case .oneStopBefore:
                if let previous = input.previousStopDistanceToDestination,
                   fix.distanceToDestination > previous + notYetAtStopMargin {
                    lateETA = eta
                }
            }
        }

        if input.now >= input.scheduledAlarm {
            if let lateETA { return .wait(.trainLate(etaSeconds: lateETA)) }
            return .ring(.timetable)
        }
        return .wait(.onSchedule)
    }
}
