import SwiftUI
import UIKit

/// TDX key, alarm sound, backup alarm, permissions, and the test alarm.
@MainActor
struct SettingsView: View {
    @Bindable var controller: TripController
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = Keychain.get(Keys.clientID)
    @State private var clientSecret = Keychain.get(Keys.clientSecret)
    @State private var saved = false
    @State private var previewMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                keySection
                soundSection
                backupSection
                permissionsSection
                testSection

                Section(tr("Stations", "車站")) {
                    Button(tr("Reload THSR stations", "重新載入高鐵車站")) {
                        Task { await controller.loadStations(force: true) }
                    }
                    .disabled(!controller.hasCredentials)
                }
            }
            .navigationTitle(tr("Settings", "設定"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Done", "完成")) { dismiss() }
                }
            }
            .onChange(of: controller.alarmSound) {
                controller.saveSettings()
            }
            .onChange(of: controller.loudness) {
                controller.saveSettings()
            }
        }
        .tint(Theme.orange)
    }

    private var keySection: some View {
        Section {
            TextField("Client ID", text: $clientID)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Client Secret", text: $clientSecret)
            Button(tr("Save key", "儲存金鑰")) {
                Task {
                    await controller.saveCredentials(id: clientID, secret: clientSecret)
                    saved = true
                }
            }
            .disabled(clientID.isEmpty || clientSecret.isEmpty)
            if saved {
                if let error = controller.errorMessage {
                    Text(error).foregroundStyle(Color.red)
                } else {
                    Text(tr("Saved. \(controller.stations.count) stations loaded ✓", "已儲存，已載入 \(controller.stations.count) 個車站 ✓"))
                        .foregroundStyle(Color.green)
                }
            }
        } header: {
            Text(tr("TDX API key (optional)", "TDX API 金鑰（選用）"))
        } footer: {
            Text(tr("Optional. Without a key the app uses its built-in THSR timetable. With one, it gets live timetables (including holiday trains) and service alerts. Get a free key at tdx.transportdata.tw: register, then go to 會員中心 → API金鑰. The key is stored only in this iPhone's Keychain.",
                    "選用。沒有金鑰時，App 會使用內建的高鐵時刻表；有金鑰則可取得即時時刻表（含連假加開班次）與營運通告。到 tdx.transportdata.tw 註冊後，在「會員中心 → API金鑰」免費取得。金鑰只存在這支 iPhone 的鑰匙圈中。"))
        }
    }

    private var soundSection: some View {
        Section {
            Picker(tr("Sound", "鈴聲"), selection: $controller.alarmSound) {
                ForEach(AlarmSound.allCases) { sound in
                    Text(sound.displayName).tag(sound)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("Maximum loudness", "最大音量"))
                    Spacer()
                    Text("\(Int((controller.loudness * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $controller.loudness, in: 0.3...1.0, step: 0.05)
            }

            Button {
                previewMessage = controller.previewSound()
                    ? tr("Playing in your headphones…", "正在耳機中播放…")
                    : tr("Connect headphones to hear a preview. (It never plays on the speaker.)", "請先連接耳機再試聽（絕不會用喇叭播放）。")
            } label: {
                Label(tr("Preview in headphones", "用耳機試聽"), systemImage: "headphones")
            }
            .disabled(controller.phase != .idle)

            if let previewMessage {
                Text(previewMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("Alarm sound", "鬧鈴聲音"))
        } footer: {
            Text(tr("The alarm starts quietly and gets louder up to this level. Your iPhone volume still applies.",
                    "鬧鈴會從小聲逐漸變大到這個音量，iPhone 本身的音量仍然有效。"))
        }
    }

    private var backupSection: some View {
        Section {
            Toggle(tr("System backup alarm", "系統備援鬧鐘"), isOn: $controller.useSystemBackup)
                .disabled(!controller.systemBackupSupported)
                .onChange(of: controller.useSystemBackup) {
                    Task { await controller.systemBackupToggled() }
                }
            if let message = controller.backupMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
        } header: {
            Text(tr("Last-resort backup", "最後防線"))
        } footer: {
            Text(tr("Sets a real iOS alarm 4 minutes after this app's alarm time, in case iOS closes the app. It's cancelled as soon as this app rings. ⚠️ Like the Clock app, it plays through the speaker if no headphones are connected. Needs iOS 26.",
                    "在本 App 鬧鐘時間的 4 分鐘後設定一個真正的 iOS 鬧鐘，以防 App 被系統關閉；本 App 一響鈴就會取消它。⚠️ 和「時鐘」App 一樣，沒有耳機時會用喇叭播放。需要 iOS 26。"))
        }
    }

    private var permissionsSection: some View {
        Section {
            LabeledContent(tr("Location", "定位"), value: controller.locationDescription)
            Button(tr("Ask for location permission", "要求定位權限")) {
                controller.requestLocationPermission()
            }
            Button(tr("Open iPhone Settings for this app", "開啟本 App 的 iPhone 設定")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        } header: {
            Text(tr("Permissions", "權限"))
        } footer: {
            Text(tr("Choose \"Always\" for location so the GPS backup works even if iOS closes the app.",
                    "定位請選「永遠」，這樣即使 App 被系統關閉，GPS 備援仍能運作。"))
        }
    }

    private var testSection: some View {
        Section {
            Button(tr("Test alarm in 15 seconds", "15 秒後測試鬧鐘")) {
                controller.startTestAlarm()
                dismiss()
            }
            .disabled(controller.phase != .idle)
            Button(tr("Show the welcome tour again", "再看一次使用導覽")) {
                dismiss()
                // Wait for Settings to close, then the planner shows the tour.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    UserDefaults.standard.set(false, forKey: "didSeeWelcome")
                }
            }
            .disabled(controller.phase != .idle)
        } header: {
            Text(tr("Test", "測試"))
        } footer: {
            Text(tr("Connect your headphones, tap this, then lock your phone. Try it again with headphones off to feel vibrate-only mode.",
                    "連接耳機後點這裡並鎖定手機。再拔掉耳機試一次，感受只震動模式。"))
        }
    }
}
