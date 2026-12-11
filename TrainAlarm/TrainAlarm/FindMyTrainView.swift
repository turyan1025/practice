import SwiftUI

/// "I'm already on the train": finds the train you're probably on, then asks where you get off.
@MainActor
struct FindMyTrainView: View {
    @Bindable var controller: TripController
    /// Called with the chosen train and the index of the stop to get off at.
    let onChoose: (TrainUnderway, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: TrainUnderway?

    var body: some View {
        NavigationStack {
            Group {
                if let train = selected {
                    stopPicker(for: train)
                } else {
                    trainPicker
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Close", "關閉")) { dismiss() }
                }
            }
        }
        .tint(Theme.orange)
        .task {
            await controller.findMyTrain()
            // Only one train fits: go straight to choosing the stop.
            if controller.underwayTrains.count == 1 {
                selected = controller.underwayTrains.first
            }
        }
    }

    // MARK: - Step 1: which train

    private var trainPicker: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if controller.isFindingTrain {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(tr("Finding your train…", "正在尋找你的列車…"))
                            .font(.headline)
                    }
                    .card()
                } else if let message = controller.findTrainMessage {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                        Button(tr("Try again", "再試一次")) {
                            Task { await controller.findMyTrain() }
                        }
                        .font(.headline)
                    }
                    .card()
                } else {
                    Text(controller.underwayTrains.count > 1
                         ? tr("Which train are you on?", "你搭的是哪一班？")
                         : tr("Your train", "你的列車"))
                        .font(.title2.weight(.bold))
                    ForEach(controller.underwayTrains) { train in
                        Button {
                            withAnimation { selected = train }
                        } label: {
                            trainRow(train)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(tr("Matched by your location and the timetable.", "依你的位置與時刻表比對。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(tr("I'm on the train", "我已經在車上"))
    }

    private func trainRow(_ train: TrainUnderway) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "train.side.front.car")
                .font(.title2)
                .foregroundStyle(Theme.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("#\(train.trainNo) to \(train.endingStationName)", "\(train.trainNo) 次 往\(train.endingStationName)"))
                    .font(.headline)
                Text(tr("Next stop: \(train.nextStop.nameZh) \(time(train.nextStop.arrival))",
                        "下一站：\(train.nextStop.nameZh) \(time(train.nextStop.arrival))"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .card()
    }

    // MARK: - Step 2: where you get off

    private func stopPicker(for train: TrainUnderway) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("Where do you get off?", "你在哪一站下車？"))
                    .font(.title2.weight(.bold))
                Text(wakeSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ForEach(Array(train.remainingIndexes), id: \.self) { index in
                    let stop = train.stops[index]
                    Button {
                        onChoose(train, index)
                        dismiss()
                    } label: {
                        HStack {
                            Text(stop.nameZh)
                                .font(.title3.weight(.semibold))
                            Text(stop.nameEn)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(time(stop.arrival ?? stop.departure))
                                .font(.headline)
                                .monospacedDigit()
                        }
                        .card()
                    }
                    .buttonStyle(.plain)
                }

                if controller.underwayTrains.count > 1 {
                    Button(tr("Not this train", "不是這班")) {
                        withAnimation { selected = nil }
                    }
                    .font(.headline)
                    .padding(.top, 4)
                }
            }
            .padding()
        }
        .navigationTitle(tr("#\(train.trainNo)", "\(train.trainNo) 次"))
    }

    private var wakeSummary: String {
        controller.wakeMode == .oneStopBefore
            ? tr("You'll be woken as the train leaves the stop before yours.", "列車駛離你的前一站時叫醒你。")
            : tr("You'll be woken \(controller.leadMinutes) min before arrival.", "到站前 \(controller.leadMinutes) 分鐘叫醒你。")
    }

    private func time(_ date: Date?) -> String {
        date.map(TaipeiTime.string) ?? ""
    }
}
