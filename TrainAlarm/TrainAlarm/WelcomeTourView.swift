import SwiftUI

/// Shown the first time the app opens (and again from Settings): what the app does,
/// why it needs each permission, and a test alarm.
@MainActor
struct WelcomeTourView: View {
    @Bindable var controller: TripController
    /// Called when the tour closes. `startTest` is true if they chose to try the test alarm.
    let onFinish: (_ startTest: Bool) -> Void

    @State private var page = 0
    @State private var notificationsAllowed = false

    private let pageCount = 4

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(tr("Skip", "略過")) { onFinish(false) }
                    .font(.headline)
                    .padding()
            }

            TabView(selection: $page) {
                welcomePage.tag(0)
                locationPage.tag(1)
                notificationsPage.tag(2)
                testPage.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            if page < pageCount - 1 {
                Button {
                    withAnimation { page += 1 }
                } label: {
                    Text(tr("Next", "下一步"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.orange)
        .task {
            notificationsAllowed = await controller.notificationsAllowed()
        }
    }

    // MARK: - Pages

    private var welcomePage: some View {
        tourPage(icon: "alarm.fill",
             title: tr("Sleep on the THSR", "在高鐵上安心睡"),
             text: tr("Pick your stop and doze off. Train Alarm wakes you before you get there.",
                      "選好下車站就能放心睡，到站前會叫醒你。")) {
            VStack(alignment: .leading, spacing: 14) {
                point("headphones", tr("Rings only in your headphones, so nobody else hears it.", "只在耳機裡響，不會吵到別人。"))
                point("iphone.radiowaves.left.and.right", tr("No headphones? It vibrates only. Never the speaker.", "沒戴耳機只會震動，絕不外放。"))
                point("location.fill", tr("Uses the timetable and GPS, so a late train won't wake you too early.", "結合時刻表與 GPS，誤點也不會太早叫你。"))
            }
        }
    }

    private var locationPage: some View {
        tourPage(icon: "location.fill",
             title: tr("Allow location: \"Always\"", "允許定位：「永遠」"),
             text: tr("GPS tells the app when you're really close to your stop, even if the train is late. \"Always\" lets this keep working if iOS closes the app while you sleep.",
                      "GPS 能知道你是否真的快到站，即使列車誤點也一樣。選「永遠」，就算你睡著時 App 被系統關閉也能繼續運作。")) {
            VStack(spacing: 12) {
                Button {
                    controller.requestLocationPermission()
                } label: {
                    Label(tr("Allow location", "允許定位"), systemImage: "location.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                status(controller.locationDescription, ok: controller.locationStatus == .authorizedAlways)
                Text(tr("iOS may first offer \"While Using the App\" and ask about \"Always\" later. That's normal.",
                        "iOS 可能先提供「使用 App 期間」，之後才詢問「永遠」，這是正常的。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var notificationsPage: some View {
        tourPage(icon: "bell.badge.fill",
             title: tr("Notifications & Lock Screen", "通知與鎖定畫面"),
             text: tr("When it's time, a silent banner appears and the Lock Screen shows \"I'm awake\" and \"Snooze\" buttons. While you ride, the Lock Screen counts down to your stop.",
                      "時間到時會出現無聲通知，鎖定畫面上有「我醒了」和「貪睡」按鈕。乘車途中，鎖定畫面會倒數到站時間。")) {
            VStack(spacing: 12) {
                Button {
                    Task { notificationsAllowed = await controller.requestNotificationPermission() }
                } label: {
                    Label(tr("Allow notifications", "允許通知"), systemImage: "bell.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                status(notificationsAllowed ? tr("Allowed ✓", "已允許 ✓") : tr("Not allowed yet", "尚未允許"),
                       ok: notificationsAllowed)
                Text(tr("Notifications never make a sound, so nothing comes out of the speaker.",
                        "通知不會發出聲音，喇叭不會響。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var testPage: some View {
        tourPage(icon: "headphones",
             title: tr("Try it once", "先試一次"),
             text: tr("Put your headphones in, start the test, then lock your phone. In 15 seconds you'll hear it in your headphones and feel it vibrate.",
                      "戴上耳機，開始測試後鎖定手機。15 秒後你會在耳機裡聽到鈴聲，並感覺到震動。")) {
            VStack(spacing: 12) {
                Button {
                    onFinish(true)
                } label: {
                    Label(tr("Test alarm in 15 seconds", "15 秒後測試鬧鐘"), systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)

                Button(tr("Start using the app", "開始使用")) { onFinish(false) }
                    .font(.headline)
                    .padding(.vertical, 6)

                Text(tr("Can't feel the vibration? Check iPhone Settings › Sounds & Haptics.",
                        "感覺不到震動？請檢查 iPhone 設定 › 聲音與觸覺回饋。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: - Building blocks

    private func tourPage<Content: View>(icon: String, title: String, text: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Theme.gradient)
                        .frame(width: 112, height: 112)
                    Image(systemName: icon)
                        .font(.system(size: 48, weight: .bold))
                        .foregroundStyle(Color.white)
                }
                .padding(.top, 24)
                .accessibilityHidden(true)

                Text(title)
                    .font(.title.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(text)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                content()
                    .padding(.top, 8)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 56)
        }
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.orange)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(text)
                .font(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func status(_ text: String, ok: Bool) -> some View {
        Label(text, systemImage: ok ? "checkmark.circle.fill" : "circle")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ok ? Color.green : Color.secondary)
    }
}
