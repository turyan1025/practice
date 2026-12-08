import SwiftUI
import UIKit

/// TDX key, permissions, and the test alarm.
@MainActor
struct SettingsView: View {
    @Bindable var controller: TripController
    @Environment(\.dismiss) private var dismiss
    @State private var clientID = Keychain.get(Keys.clientID)
    @State private var clientSecret = Keychain.get(Keys.clientSecret)
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Client ID", text: $clientID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Client Secret", text: $clientSecret)
                    Button("Save key") {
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
                            Text("Saved. \(controller.stations.count) stations loaded ✓")
                                .foregroundStyle(Color.green)
                        }
                    }
                } header: {
                    Text("TDX API key")
                } footer: {
                    Text("Get a free key at tdx.transportdata.tw: register, then go to 會員中心 → API金鑰. The key is stored only in this iPhone's Keychain.")
                }

                Section {
                    LabeledContent("Location", value: controller.locationDescription)
                    Button("Ask for location permission") {
                        controller.requestLocationPermission()
                    }
                    Button("Open iPhone Settings for this app") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } header: {
                    Text("Permissions")
                } footer: {
                    Text("Choose \"Always\" for location so the GPS backup works even if iOS closes the app.")
                }

                Section {
                    Button("Test alarm in 15 seconds") {
                        controller.startTestAlarm()
                        dismiss()
                    }
                    .disabled(controller.phase != .idle)
                } header: {
                    Text("Test")
                } footer: {
                    Text("Connect your headphones, tap this, then lock your phone. Try it again with headphones off to feel vibrate-only mode.")
                }

                Section("Stations") {
                    Button("Reload THSR stations") {
                        Task { await controller.loadStations(force: true) }
                    }
                    .disabled(!controller.hasCredentials)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Theme.orange)
    }
}
