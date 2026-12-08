import ActivityKit
import Foundation

/// Starts, updates and ends the Lock Screen / Dynamic Island countdown for a trip.
@MainActor
final class LiveActivityController {
    private var activity: Activity<TrainTripAttributes>?
    private var lastState: TrainTripAttributes.ContentState?
    private var lastUpdate = Date.distantPast

    init() {
        // Clear any leftover countdowns from a previous run of the app.
        for leftover in Activity<TrainTripAttributes>.activities {
            Task { await leftover.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func start(trip: Trip, state: TrainTripAttributes.ContentState) {
        guard !trip.isTest, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        end()
        let attributes = TrainTripAttributes(
            trainNo: trip.trainNo,
            originName: trip.origin.nameZh,
            destinationName: trip.destination.nameZh
        )
        activity = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
        lastState = state
        lastUpdate = Date()
    }

    /// Updates at most every 15 seconds unless `force` is set (e.g. when the alarm starts ringing).
    func update(_ state: TrainTripAttributes.ContentState, force: Bool = false) {
        guard let activity else { return }
        if !force {
            if state == lastState { return }
            if Date().timeIntervalSince(lastUpdate) < 15 { return }
        }
        lastState = state
        lastUpdate = Date()
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    func end() {
        guard let current = activity else { return }
        activity = nil
        lastState = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}
