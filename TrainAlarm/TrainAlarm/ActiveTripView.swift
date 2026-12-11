import SwiftUI

/// Shown while you're on the train, and as the big "Wake up!" screen when it rings.
@MainActor
struct ActiveTripView: View {
    @Bindable var controller: TripController
    /// The dark, minimal screen for a dark carriage. Remembered between trips.
    @AppStorage("nightScreen") private var nightScreen = false

    /// Dim colours for the night screen, still easy to read on black.
    private let nightAccent = Color(red: 0.95, green: 0.55, blue: 0.25)
    private let nightRed = Color(red: 1.0, green: 0.45, blue: 0.45)

    var body: some View {
        if controller.phase == .ringing {
            WakeUpView(controller: controller)
        } else {
            Group {
                if nightScreen {
                    night
                } else {
                    tracking
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { nightScreen.toggle() }
                    } label: {
                        Image(systemName: nightScreen ? "sun.max.fill" : "moon.fill")
                    }
                    .accessibilityLabel(nightScreen ? tr("Show details", "顯示詳細資訊") : tr("Night screen", "夜間畫面"))
                }
            }
        }
    }

    // MARK: - Night screen

    private var night: some View {
        VStack(spacing: 0) {
            Spacer()
            if let trip = controller.trip {
                TimelineView(.periodic(from: Date(), by: 1)) { context in
                    nightCountdown(for: trip, now: context.date)
                }
            }
            Spacer()
            VStack(spacing: 10) {
                if let snoozedUntil = controller.snoozedUntil {
                    Label(tr("Snoozed until \(TaipeiTime.string(snoozedUntil))", "貪睡至 \(TaipeiTime.string(snoozedUntil))"),
                          systemImage: "zzz")
                        .foregroundStyle(nightAccent)
                }
                Label(controller.headphonesConnected
                      ? tr("Rings in \(controller.outputName)", "將在 \(controller.outputName) 響鈴")
                      : tr("No headphones: vibrate only", "未連接耳機：只震動"),
                      systemImage: controller.headphonesConnected ? "headphones" : "iphone.radiowaves.left.and.right")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.6))
                HoldToConfirmButton(title: tr("Hold to cancel alarm", "按住取消鬧鐘"),
                                    holdingTitle: tr("Keep holding…", "繼續按住…"),
                                    tint: nightRed) {
                    controller.stopTrip()
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .foregroundStyle(Color.white.opacity(0.85))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(tr("On the train", "乘車中"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func nightCountdown(for trip: Trip, now: Date) -> some View {
        VStack(spacing: 12) {
            Text(trip.isTest ? tr("TEST ALARM", "測試鬧鐘") : tr("NEXT STOP", "下車站"))
                .font(.caption.weight(.bold))
                .tracking(2)
                .foregroundStyle(nightAccent)
            if trip.isTest {
                Text("\(max(0, Int(trip.scheduledAlarm.timeIntervalSince(now).rounded(.up))))s")
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .monospacedDigit()
            } else {
                VStack(spacing: 2) {
                    Text(trip.destination.nameZh)
                        .font(.system(size: 52, weight: .bold))
                    Text(trip.destination.nameEn)
                        .font(.title3)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(timeUntil(controller.expectedArrival(for: trip), from: now))
                        .font(.system(size: 60, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(tr("to go", "後到站"))
                        .font(.headline)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .padding(.top, 8)
                Text(tr("Alarm at \(TaipeiTime.string(controller.expectedAlarm(for: trip)))",
                        "\(TaipeiTime.string(controller.expectedAlarm(for: trip))) 響鈴"))
                    .font(.headline)
                    .foregroundStyle(nightAccent)
                if controller.isRunningLate {
                    Text(tr("Train \(controller.delayText), alarm moved later", "列車\(controller.delayText)，鬧鐘已延後"))
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.6))
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }

    // MARK: - On the train

    private var tracking: some View {
        ScrollView {
            if let trip = controller.trip {
                VStack(alignment: .leading, spacing: 16) {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        hero(for: trip, now: context.date)
                    }

                    if let snoozedUntil = controller.snoozedUntil {
                        Label(tr("Snoozed until \(TaipeiTime.string(snoozedUntil))", "貪睡至 \(TaipeiTime.string(snoozedUntil))"),
                              systemImage: "zzz")
                            .font(.headline)
                            .foregroundStyle(Theme.orange)
                            .card()
                    }

                    if !trip.isTest {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            StatTile(icon: controller.isRunningLate ? "tortoise.fill" : "checkmark.circle.fill",
                                     title: tr("Status (GPS)", "狀態 (GPS)"), value: controller.delayText)
                            TimelineView(.periodic(from: Date(), by: 15)) { context in
                                StatTile(icon: "tram.fill", title: tr("Next stop", "下一站"),
                                         value: controller.nextStopText(for: trip, now: context.date))
                            }
                            StatTile(icon: "flag.checkered", title: tr("Arrives", "到站"),
                                     value: TaipeiTime.string(controller.expectedArrival(for: trip)))
                            StatTile(icon: "alarm.fill", title: tr("Alarm at", "響鈴時間"),
                                     value: TaipeiTime.string(controller.expectedAlarm(for: trip)))
                        }

                        if trip.stops.count > 2 {
                            stopsCard(for: trip)
                        }
                    }

                    outputCard

                    Label(controller.statusMessage, systemImage: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .card()

                    if !controller.serviceAlerts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(tr("THSR service alerts", "高鐵營運通告"), systemImage: "exclamationmark.triangle.fill")
                                .font(.headline)
                                .foregroundStyle(Color.orange)
                            ForEach(controller.serviceAlerts, id: \.self) { alert in
                                Text(alert).font(.callout)
                            }
                        }
                        .card()
                    }

                    HoldToConfirmButton(title: tr("Hold to cancel alarm", "按住取消鬧鐘"),
                                        holdingTitle: tr("Keep holding…", "繼續按住…")) {
                        controller.stopTrip()
                    }
                }
                .padding()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(tr("On the train", "乘車中"))
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func hero(for trip: Trip, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if trip.isTest {
                Text(tr("TEST ALARM", "測試鬧鐘"))
                    .font(.caption.weight(.bold))
                    .opacity(0.85)
                Text("\(max(0, Int(trip.scheduledAlarm.timeIntervalSince(now).rounded(.up))))s")
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(tr("Lock your phone now", "請現在鎖定手機"))
                    .font(.headline)
            } else {
                HStack {
                    Text(tr("NEXT STOP", "下車站"))
                        .font(.caption.weight(.bold))
                        .opacity(0.85)
                    Spacer()
                    Text(trip.effectiveMode == .oneStopBefore
                         ? tr("Wakes 1 stop before", "前一站叫醒")
                         : tr("Wakes \(trip.leadMinutes) min before", "提前 \(trip.leadMinutes) 分鐘叫醒"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(trip.destination.nameZh)
                        .font(.system(size: 40, weight: .bold))
                    Text(trip.destination.nameEn)
                        .font(.headline)
                        .opacity(0.9)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(timeUntil(controller.expectedArrival(for: trip), from: now))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(tr("until arrival", "後到站"))
                        .font(.headline)
                        .opacity(0.9)
                }
                RouteProgressView(
                    progress: trip.progress(now: now, distanceToDestination: controller.distanceMeters),
                    from: trip.origin.nameZh,
                    to: trip.destination.nameZh,
                    stops: trip.intermediateStopPositions()
                )
            }
        }
        .heroCard()
    }

    private func stopsCard(for trip: Trip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Stops", "停靠站"))
                .font(.headline)
            ForEach(Array(trip.stops.enumerated()), id: \.offset) { index, stop in
                HStack(spacing: 12) {
                    Circle()
                        .fill(index == trip.stops.count - 1 ? Theme.orange : Color.secondary.opacity(0.4))
                        .frame(width: 10, height: 10)
                    Text(stop.nameZh)
                        .font(.subheadline.weight(index == trip.stops.count - 1 ? .bold : .regular))
                    if index == trip.stops.count - 2 && trip.effectiveMode == .oneStopBefore {
                        Text(tr("alarm here", "在此響鈴"))
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(Color.white)
                            .background(Theme.orange, in: Capsule())
                    }
                    Spacer()
                    if let time = stop.arrival ?? stop.departure {
                        Text(TaipeiTime.string(time))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card()
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Alarm output", "鬧鈴輸出"))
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
            if let battery = controller.batteryPercent {
                HStack(spacing: 10) {
                    Image(systemName: controller.isCharging ? "battery.100.bolt" : "battery.50")
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(battery), total: 100)
                        .tint(battery < 20 && !controller.isCharging ? Color.red : Color.green)
                    Text("\(battery)%")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                }
            }
            Text(controller.volumePercent < 30
                 ? tr("Your volume is low. Turn it up a bit so the alarm can wake you.", "音量偏低，請調高一點才叫得醒你。")
                 : tr("You can lock your phone. Don't swipe the app away in the app switcher.", "可以鎖定手機，但不要在多工畫面把 App 滑掉。"))
                .font(.caption)
                .foregroundStyle(controller.volumePercent < 30 ? Color.red : Color.secondary)
        }
        .card()
    }

    private func timeUntil(_ date: Date, from now: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes >= 60 {
            return tr("\(minutes / 60)h \(minutes % 60)m", "\(minutes / 60) 時 \(minutes % 60) 分")
        }
        return tr("\(minutes) min", "\(minutes) 分")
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

            VStack(spacing: 22) {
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
                    if !AppLanguage.isChinese {
                        Text("Wake up")
                            .font(.title2.weight(.bold))
                            .opacity(0.9)
                    }
                }

                if let trip = controller.trip, !trip.isTest {
                    VStack(spacing: 2) {
                        Text(tr("Next stop", "下一站"))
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

                VStack(spacing: 12) {
                    Button {
                        controller.stopTrip()
                    } label: {
                        Text(tr("I'm awake", "我醒了"))
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Theme.orange)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(Color.white, in: Capsule())
                            .shadow(color: Color.black.opacity(0.15), radius: 10, y: 5)
                    }

                    Button {
                        controller.snooze()
                    } label: {
                        Label(tr("Snooze 2 min", "貪睡 2 分鐘"), systemImage: "zzz")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Capsule().stroke(Color.white.opacity(0.8), lineWidth: 2))
                    }

                    Text(tr("Stops by itself after 10 minutes.", "10 分鐘後會自動停止。"))
                        .font(.caption)
                        .opacity(0.8)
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
