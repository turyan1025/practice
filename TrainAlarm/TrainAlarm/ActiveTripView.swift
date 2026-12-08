import SwiftUI
import CoreLocation

/// Shown while you're on the train, and as the big "Wake up!" screen when it rings.
@MainActor
struct ActiveTripView: View {
    @Bindable var controller: TripController

    var body: some View {
        if controller.phase == .ringing {
            WakeUpView(controller: controller)
        } else {
            tracking
        }
    }

    // MARK: - On the train

    private var tracking: some View {
        ScrollView {
            if let trip = controller.trip {
                VStack(alignment: .leading, spacing: 16) {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        hero(for: trip, now: context.date)
                    }

                    if !trip.isTest {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            StatTile(icon: "location.fill", title: "Distance", value: controller.distanceText)
                            StatTile(icon: "clock.fill", title: "GPS estimate", value: controller.etaText)
                            StatTile(icon: "flag.checkered", title: "Arrives", value: TaipeiTime.string(trip.arrival))
                            StatTile(icon: "alarm.fill", title: "Alarm by", value: TaipeiTime.string(trip.scheduledAlarm))
                        }
                    }

                    outputCard

                    Label(controller.statusMessage, systemImage: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .card()

                    if !controller.serviceAlerts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("THSR service alerts", systemImage: "exclamationmark.triangle.fill")
                                .font(.headline)
                                .foregroundStyle(Color.orange)
                            ForEach(controller.serviceAlerts, id: \.self) { alert in
                                Text(alert).font(.callout)
                            }
                        }
                        .card()
                    }

                    Button(role: .destructive) {
                        controller.stopTrip()
                    } label: {
                        Text("Cancel alarm")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .tint(Color.red)
                }
                .padding()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("On the train")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func hero(for trip: Trip, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if trip.isTest {
                Text("TEST ALARM")
                    .font(.caption.weight(.bold))
                    .opacity(0.85)
                Text("\(max(0, Int(trip.scheduledAlarm.timeIntervalSince(now).rounded(.up))))s")
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("Lock your phone now")
                    .font(.headline)
            } else {
                Text("NEXT STOP")
                    .font(.caption.weight(.bold))
                    .opacity(0.85)
                VStack(alignment: .leading, spacing: 0) {
                    Text(trip.destination.nameZh)
                        .font(.system(size: 40, weight: .bold))
                    Text(trip.destination.nameEn)
                        .font(.headline)
                        .opacity(0.9)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(minutesUntil(trip.arrival, from: now))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("until arrival")
                        .font(.headline)
                        .opacity(0.9)
                }
                RouteProgressView(
                    progress: progress(for: trip, now: now),
                    from: trip.origin.nameZh,
                    to: trip.destination.nameZh
                )
            }
        }
        .heroCard()
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Alarm output")
                    .font(.headline)
                Spacer()
                HeadphonePill(connected: controller.headphonesConnected, outputName: controller.outputName)
            }
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                ProgressView(value: Double(controller.volumePercent), total: 100)
                    .tint(controller.volumePercent < 30 ? Color.red : Theme.orange)
                Text("\(controller.volumePercent)%")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            Text(controller.volumePercent < 30
                 ? "Your volume is low. Turn it up a bit so the alarm can wake you."
                 : "You can lock your phone. Don't swipe the app away in the app switcher.")
                .font(.caption)
                .foregroundStyle(controller.volumePercent < 30 ? Color.red : Color.secondary)
        }
        .card()
    }

    private func minutesUntil(_ date: Date, from now: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes) min"
    }

    /// How far along the trip you are: GPS distance when available, otherwise by the clock.
    private func progress(for trip: Trip, now: Date) -> Double {
        if let remaining = controller.distanceMeters,
           let origin = trip.origin.location,
           let destination = trip.destination.location {
            let total = origin.distance(from: destination)
            if total > 0 { return 1 - remaining / total }
        }
        let total = trip.arrival.timeIntervalSince(trip.departure)
        guard total > 0 else { return 0 }
        return now.timeIntervalSince(trip.departure) / total
    }
}

/// The full-screen "Wake up!" screen.
@MainActor
struct WakeUpView: View {
    @Bindable var controller: TripController
    @State private var animate = false

    var body: some View {
        ZStack {
            Theme.gradient.ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer()

                ZStack {
                    ForEach(0..<3, id: \.self) { ring in
                        Circle()
                            .stroke(Color.white.opacity(0.6), lineWidth: 3)
                            .frame(width: 140, height: 140)
                            .scaleEffect(animate ? 2.2 : 1)
                            .opacity(animate ? 0 : 1)
                            .animation(
                                .easeOut(duration: 2.4)
                                    .repeatForever(autoreverses: false)
                                    .delay(Double(ring) * 0.8),
                                value: animate
                            )
                    }
                    Circle()
                        .fill(Color.white)
                        .frame(width: 140, height: 140)
                        .shadow(color: Color.black.opacity(0.15), radius: 16, y: 8)
                    Image(systemName: "alarm.fill")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(Theme.orange)
                        .symbolEffect(.pulse)
                }
                .frame(height: 260)

                VStack(spacing: 6) {
                    Text("起床！")
                        .font(.system(size: 48, weight: .heavy))
                    Text("Wake up")
                        .font(.title2.weight(.bold))
                        .opacity(0.9)
                }

                if let trip = controller.trip, !trip.isTest {
                    VStack(spacing: 2) {
                        Text("Next stop")
                            .font(.caption.weight(.bold))
                            .opacity(0.8)
                        Text(trip.destination.displayName)
                            .font(.title3.weight(.semibold))
                    }
                }

                Text(controller.ringReason)
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .opacity(0.9)
                    .padding(.horizontal)

                HeadphonePill(
                    connected: controller.headphonesConnected,
                    outputName: controller.outputName,
                    onDarkBackground: true
                )

                Spacer()

                Button {
                    controller.stopTrip()
                } label: {
                    Text("I'm awake")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.orange)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .background(Color.white, in: Capsule())
                        .shadow(color: Color.black.opacity(0.15), radius: 10, y: 5)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .foregroundStyle(Color.white)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { animate = true }
    }
}
