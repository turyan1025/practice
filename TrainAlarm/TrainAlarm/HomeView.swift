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
            .navigationTitle("高鐵 Train Alarm")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(controller: controller)
            }
        }
        .task {
            await controller.loadStations()
        }
        .onChange(of: scenePhase) {
            controller.refreshDeviceStatus()
        }
    }

    // MARK: - Planner

    private var planner: some View {
        Form {
            if !controller.hasCredentials {
                Section {
                    Button("Add your free TDX key in Settings to get started") {
                        showSettings = true
                    }
                }
            }

            Section {
                HeadphoneStatusView(connected: controller.headphonesConnected, outputName: controller.outputName)
            } header: {
                Text("Alarm sound")
            } footer: {
                Text("The alarm only makes sound through headphones. Without them it vibrates only.")
            }

            Section("Your trip") {
                Picker("From", selection: $controller.originID) {
                    Text("Choose…").tag(String?.none)
                    ForEach(controller.stations) { station in
                        Text(station.displayName).tag(Optional(station.id))
                    }
                }
                Picker("To", selection: $controller.destinationID) {
                    Text("Choose…").tag(String?.none)
                    ForEach(controller.stations) { station in
                        Text(station.displayName).tag(Optional(station.id))
                    }
                }
                Stepper("Wake me \(controller.leadMinutes) min before arrival",
                        value: $controller.leadMinutes, in: 1...30)
                Button("Find today's trains") {
                    Task { await controller.searchTrains() }
                }
                .disabled(!canSearch)
            }

            if controller.isLoading {
                Section {
                    HStack {
                        ProgressView()
                        Text("Loading…").foregroundStyle(.secondary)
                    }
                }
            }

            if let error = controller.errorMessage {
                Section {
                    Text(error).foregroundStyle(Color.red)
                }
            }

            if !controller.trains.isEmpty {
                Section("Tap your train to start the alarm") {
                    ForEach(controller.trains) { train in
                        Button {
                            choose(train)
                        } label: {
                            TrainRow(train: train)
                        }
                        .tint(Color.primary)
                    }
                }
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

/// One row in the train list.
@MainActor
struct TrainRow: View {
    let train: TrainOption

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(TaipeiTime.string(train.departure)) → \(TaipeiTime.string(train.arrival))")
                    .font(.headline)
                Text("Train \(train.trainNo)" + (train.endingStationName.isEmpty ? "" : " · to \(train.endingStationName)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(train.durationText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Shows where the alarm sound would go right now.
@MainActor
struct HeadphoneStatusView: View {
    let connected: Bool
    let outputName: String

    var body: some View {
        Label {
            Text(connected ? "Sound plays in \(outputName)" : "No headphones: vibrate only")
        } icon: {
            Image(systemName: connected ? "headphones" : "iphone.radiowaves.left.and.right")
        }
        .foregroundStyle(connected ? Color.green : Color.orange)
    }
}
