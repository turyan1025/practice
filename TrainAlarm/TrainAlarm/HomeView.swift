import SwiftUI

/// The main screen: pick stations and a train, or watch the trip in progress.
@MainActor
struct HomeView: View {
    @Bindable var controller: TripController
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var pendingStart: (() -> Void)?
    @State private var pendingWarnings: [String] = []
    @State private var showWarnings = false
    @State private var showFindTrain = false
    @AppStorage("didSeeWelcome") private var didSeeWelcome = false

    var body: some View {
        NavigationStack {
            Group {
                switch controller.phase {
                case .idle:
                    planner
                case .active, .ringing:
                    ActiveTripView(controller: controller)
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(controller: controller)
            }
        }
        .tint(Theme.orange)
        .fullScreenCover(isPresented: showWelcome) {
            WelcomeTourView(controller: controller) { startTest in
                didSeeWelcome = true
                if startTest { controller.startTestAlarm() }
            }
        }
        .task {
            await controller.loadStations()
        }
        .onChange(of: scenePhase) {
            controller.refreshDeviceStatus()
        }
    }

    /// The welcome tour shows until it's been seen once (Settings can show it again).
    private var showWelcome: Binding<Bool> {
        Binding(
            get: { !didSeeWelcome && controller.phase == .idle },
            set: { if !$0 { didSeeWelcome = true } }
        )
    }

    // MARK: - Planner

    private var planner: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HeadphonePill(connected: controller.headphonesConnected, outputName: controller.outputName)

                if OfflineTimetable.bundled != nil {
                    onTrainCard
                }

                if let note = controller.builtInTimetableNote {
                    timetableCard(note)
                }

                if let notice = controller.noticeMessage {
                    Label(notice, systemImage: "info.circle.fill")
                        .font(.callout)
                        .card()
                }

                if !controller.favorites.isEmpty {
                    favoritesRow
                }

                routeCard

                Button {
                    Task { await controller.searchTrains() }
                } label: {
                    HStack {
                        if controller.isLoading {
                            ProgressView().tint(Color.white)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text(tr("Find today's trains", "查詢今日班次"))
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .disabled(!canSearch)

                if let error = controller.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(Color.red)
                        .card()
                }

                if !controller.trains.isEmpty {
                    Text(tr("Tap your train to set the alarm", "點選你的班次來設定鬧鐘"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                    ForEach(Array(controller.trains.enumerated()), id: \.element.id) { index, train in
                        Button {
                            choose(train)
                        } label: {
                            TrainCard(train: train, isNext: index == 0)
                        }
                        .buttonStyle(.plain)
                        .disabled(controller.isStartingTrip)
                    }
                }
            }
            .padding()
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay {
            if controller.isStartingTrip {
                ProgressView(tr("Loading the train's stops…", "正在載入停靠站…"))
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .navigationTitle(tr("高鐵 Train Alarm", "高鐵到站鬧鐘"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                }
                .accessibilityLabel(tr("Settings", "設定"))
            }
        }
        .onChange(of: controller.originID) {
            controller.stationsChanged()
        }
        .onChange(of: controller.destinationID) {
            controller.stationsChanged()
        }
        .onChange(of: controller.leadMinutes) {
            controller.saveSettings()
        }
        .onChange(of: controller.wakeMode) {
            controller.saveSettings()
        }
        .alert(tr("Before you sleep", "睡前提醒"), isPresented: $showWarnings) {
            Button(tr("Start anyway", "仍然開始")) {
                pendingStart?()
                pendingStart = nil
            }
            Button(tr("Cancel", "取消"), role: .cancel) {
                pendingStart = nil
            }
        } message: {
            Text(pendingWarnings.map { "• \($0)" }.joined(separator: "\n"))
        }
        .sheet(isPresented: $showFindTrain) {
            FindMyTrainView(controller: controller) { train, index in
                // Let the sheet finish closing before any "Before you sleep" alert appears.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    startAfterChecks { controller.startTrip(onboard: train, destinationIndex: index) }
                }
            }
        }
    }

    private var onTrainCard: some View {
        Button {
            showFindTrain = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "train.side.front.car")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 46, height: 46)
                    .background(Theme.orange, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("I'm already on the train", "我已經在車上"))
                        .font(.headline)
                    Text(tr("Find my train, then pick where I get off", "自動找出列車，再選下車站"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .card()
        }
        .buttonStyle(.plain)
        .disabled(controller.isStartingTrip)
    }

    private func timetableCard(_ note: String) -> some View {
        Button {
            showSettings = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "calendar")
                    .font(.title2)
                    .foregroundStyle(Theme.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(note)
                        .font(.caption)
                    Text(tr("Optional: add a free TDX key for live timetables and service alerts.",
                            "選用：輸入免費 TDX 金鑰，可取得即時時刻表與營運通告。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    private var favoritesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(controller.favorites) { route in
                    Button {
                        controller.apply(route)
                    } label: {
                        Label("\(controller.stationName(route.originID)) → \(controller.stationName(route.destinationID))",
                              systemImage: "star.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(tr("Remove from favourites", "從常用路線移除"), role: .destructive) {
                            controller.removeFavorite(route)
                        }
                    }
                }
            }
        }
    }

    private var routeCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Button {
                    Task { await controller.useNearestStation() }
                } label: {
                    HStack(spacing: 6) {
                        if controller.isLocating {
                            ProgressView().tint(Color.white)
                        } else {
                            Image(systemName: "location.fill")
                        }
                        Text(tr("Nearest station", "最近車站"))
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.25)))
                }
                .disabled(controller.stations.isEmpty || controller.isLocating)

                Spacer()

                Button {
                    controller.toggleFavorite()
                } label: {
                    Image(systemName: controller.isCurrentRouteFavorite ? "star.fill" : "star")
                        .font(.headline)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.25)))
                }
                .disabled(controller.originID == nil || controller.destinationID == nil)
                .accessibilityLabel(tr("Save as favourite route", "存為常用路線"))
            }
            .foregroundStyle(Color.white)

            HStack(alignment: .center) {
                stationMenu(title: tr("FROM", "出發"), selection: $controller.originID)
                Spacer(minLength: 8)
                Button {
                    controller.swapStations()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.headline)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.white.opacity(0.25)))
                }
                .foregroundStyle(Color.white)
                .accessibilityLabel(tr("Swap stations", "交換車站"))
                Spacer(minLength: 8)
                stationMenu(title: tr("TO", "抵達"), selection: $controller.destinationID)
            }

            Divider().overlay(Color.white.opacity(0.4))

            wakeModePicker

            if controller.wakeMode == .minutesBefore {
                HStack {
                    Image(systemName: "alarm.fill")
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tr("Wake me", "叫醒我"))
                            .font(.caption.weight(.semibold))
                            .opacity(0.85)
                        Text(tr("\(controller.leadMinutes) min before arrival", "到站前 \(controller.leadMinutes) 分鐘"))
                            .font(.headline)
                    }
                    Spacer()
                    leadButton(systemImage: "minus", enabled: controller.leadMinutes > 1) {
                        controller.leadMinutes -= 1
                    }
                    leadButton(systemImage: "plus", enabled: controller.leadMinutes < 30) {
                        controller.leadMinutes += 1
                    }
                }
            } else {
                Label(tr("Rings when the train leaves the stop before yours.", "列車駛離你的前一站時響鈴。"),
                      systemImage: "alarm.fill")
                    .font(.subheadline.weight(.semibold))
            }
        }
        .heroCard()
    }

    private var wakeModePicker: some View {
        HStack(spacing: 4) {
            modeButton(tr("Minutes before", "提前幾分鐘"), mode: .minutesBefore)
            modeButton(tr("1 stop before", "前一站"), mode: .oneStopBefore)
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.2)))
    }

    private func modeButton(_ title: String, mode: WakeMode) -> some View {
        let selected = controller.wakeMode == mode
        return Button {
            controller.wakeMode = mode
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Theme.orange : Color.white)
                .background(Capsule().fill(selected ? Color.white : Color.clear))
        }
        .buttonStyle(.plain)
    }

    private func stationMenu(title: String, selection: Binding<String?>) -> some View {
        Menu {
            ForEach(controller.stations) { station in
                Button(station.displayName) {
                    selection.wrappedValue = station.id
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .opacity(0.8)
                Text(station(selection.wrappedValue)?.nameZh ?? tr("Choose", "選擇"))
                    .font(.title.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(station(selection.wrappedValue)?.nameEn ?? tr("station", "車站"))
                    .font(.caption)
                    .opacity(0.85)
            }
            .foregroundStyle(Color.white)
        }
        .disabled(controller.stations.isEmpty)
    }

    private func leadButton(systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.headline)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white.opacity(enabled ? 0.25 : 0.1)))
        }
        .foregroundStyle(Color.white)
        .disabled(!enabled)
    }

    private func station(_ id: String?) -> Station? {
        guard let id else { return nil }
        return controller.stations.first { $0.id == id }
    }

    private var canSearch: Bool {
        controller.originID != nil
            && controller.destinationID != nil
            && controller.originID != controller.destinationID
            && !controller.isLoading
    }

    private func choose(_ train: TrainOption) {
        startAfterChecks {
            Task { await controller.startTrip(with: train) }
        }
    }

    /// Starts right away if all is well, otherwise shows "Before you sleep" first.
    private func startAfterChecks(_ start: @escaping () -> Void) {
        let warnings = controller.startWarnings()
        if warnings.isEmpty {
            start()
        } else {
            pendingStart = start
            pendingWarnings = warnings
            showWarnings = true
        }
    }
}

/// One train in the list.
@MainActor
struct TrainCard: View {
    let train: TrainOption
    let isNext: Bool

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(TaipeiTime.string(train.departure))
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                    Image(systemName: "arrow.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(TaipeiTime.string(train.arrival))
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                }
                HStack(spacing: 6) {
                    Text("#\(train.trainNo)")
                    if !train.endingStationName.isEmpty {
                        Text(tr("· to \(train.endingStationName)", "· 往\(train.endingStationName)"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if isNext {
                    Text(tr("NEXT", "下一班"))
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .foregroundStyle(Color.white)
                        .background(Theme.orange, in: Capsule())
                }
                Label(train.durationText, systemImage: "clock")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .card()
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isNext ? Theme.orange.opacity(0.6) : Color.clear, lineWidth: 1.5)
        )
    }
}
