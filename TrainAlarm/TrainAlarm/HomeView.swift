import SwiftUI

/// The main screen: pick stations and a train, or watch the trip in progress.
@MainActor
struct HomeView: View {
    @Bindable var controller: TripController
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var pendingTrain: TrainOption?
    @State private var confirmNoHeadphones = false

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
        .task {
            await controller.loadStations()
        }
        .onChange(of: scenePhase) {
            controller.refreshDeviceStatus()
        }
    }

    // MARK: - Planner

    private var planner: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HeadphonePill(connected: controller.headphonesConnected, outputName: controller.outputName)

                if !controller.hasCredentials {
                    setupCard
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
                        Text("Find today's trains")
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
                    Text("Tap your train to set the alarm")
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
                    }
                }
            }
            .padding()
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("高鐵 Train Alarm")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                }
                .accessibilityLabel("Settings")
            }
        }
        .onChange(of: controller.originID) {
            controller.plannerSettingsChanged(stationsChanged: true)
        }
        .onChange(of: controller.destinationID) {
            controller.plannerSettingsChanged(stationsChanged: true)
        }
        .onChange(of: controller.leadMinutes) {
            controller.plannerSettingsChanged(stationsChanged: false)
        }
        .alert("Headphones not connected", isPresented: $confirmNoHeadphones, presenting: pendingTrain) { train in
            Button("Start anyway (vibrate only)") {
                controller.startTrip(with: train)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Right now the alarm would only vibrate. Connect your headphones any time before it rings and it will play sound in them.")
        }
    }

    private var setupCard: some View {
        Button {
            showSettings = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "key.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add your TDX key")
                        .font(.headline)
                    Text("Free from tdx.transportdata.tw. Needed for timetables.")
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

    private var routeCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                stationMenu(title: "FROM", selection: $controller.originID)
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
                .accessibilityLabel("Swap stations")
                Spacer(minLength: 8)
                stationMenu(title: "TO", selection: $controller.destinationID)
            }

            Divider().overlay(Color.white.opacity(0.4))

            HStack {
                Image(systemName: "alarm.fill")
                VStack(alignment: .leading, spacing: 0) {
                    Text("Wake me")
                        .font(.caption.weight(.semibold))
                        .opacity(0.85)
                    Text("\(controller.leadMinutes) min before arrival")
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
        }
        .heroCard()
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
                Text(stationName(selection.wrappedValue)?.zh ?? "Choose")
                    .font(.title.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(stationName(selection.wrappedValue)?.en ?? "station")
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

    private func stationName(_ id: String?) -> (zh: String, en: String)? {
        guard let id, let station = controller.stations.first(where: { $0.id == id }) else { return nil }
        return (station.nameZh, station.nameEn)
    }

    private var canSearch: Bool {
        controller.hasCredentials
            && controller.originID != nil
            && controller.destinationID != nil
            && controller.originID != controller.destinationID
            && !controller.isLoading
    }

    private func choose(_ train: TrainOption) {
        controller.refreshDeviceStatus()
        if controller.headphonesConnected {
            controller.startTrip(with: train)
        } else {
            pendingTrain = train
            confirmNoHeadphones = true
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
                        Text("· to \(train.endingStationName)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if isNext {
                    Text("NEXT")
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
