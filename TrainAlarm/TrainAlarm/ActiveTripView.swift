import SwiftUI

/// Shown while you're on the train, and as the big "Wake up!" screen when it rings.
@MainActor
struct ActiveTripView: View {
    @Bindable var controller: TripController

    var body: some View {
        if controller.phase == .ringing {
            ringing
        } else {
            tracking
        }
    }

    // MARK: - Ringing

    private var ringing: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "alarm.fill")
                .font(.system(size: 80))
                .foregroundStyle(Color.orange)
                .symbolEffect(.pulse)
            Text("Wake up!")
                .font(.largeTitle.bold())
            if let trip = controller.trip, !trip.isTest {
                Text("Next stop: \(trip.destination.displayName)")
                    .font(.title3)
            }
            Text(controller.ringReason)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HeadphoneStatusView(connected: controller.headphonesConnected, outputName: controller.outputName)
            Spacer()
            Button {
                controller.stopTrip()
            } label: {
                Text("I'm awake")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity)
                    .padding()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.green)
        }
        .padding()
    }

    // MARK: - Tracking

    private var tracking: some View {
        List {
            if let trip = controller.trip {
                Section {
                    Text(controller.statusMessage)
                }

                if !trip.isTest {
                    Section("Train") {
                        LabeledContent("Train", value: "THSR \(trip.trainNo)")
                        LabeledContent("From", value: trip.origin.displayName)
                        LabeledContent("To", value: trip.destination.displayName)
                        LabeledContent("Scheduled arrival", value: TaipeiTime.string(trip.arrival))
                        LabeledContent("Alarm by timetable", value: TaipeiTime.string(trip.scheduledAlarm))
                    }

                    Section {
                        LabeledContent("Distance to stop", value: controller.distanceText)
                        LabeledContent("Estimated time left", value: controller.etaText)
                    } header: {
                        Text("GPS")
                    } footer: {
                        Text("GPS can drop out in tunnels and underground stations. The timetable covers that.")
                    }
                }

                Section {
                    HeadphoneStatusView(connected: controller.headphonesConnected, outputName: controller.outputName)
                    LabeledContent("Volume", value: "\(controller.volumePercent)%")
                } header: {
                    Text("Alarm output")
                } footer: {
                    Text(controller.volumePercent < 30
                         ? "Your volume is low. Turn it up a bit so the alarm can wake you."
                         : "You can lock your phone. Don't swipe the app away in the app switcher.")
                }

                if !controller.serviceAlerts.isEmpty {
                    Section("THSR service alerts") {
                        ForEach(controller.serviceAlerts, id: \.self) { alert in
                            Text(alert).font(.callout)
                        }
                    }
                }

                Section {
                    Button("Cancel alarm", role: .destructive) {
                        controller.stopTrip()
                    }
                }
            }
        }
    }
}
