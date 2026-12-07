import SwiftUI
import UIKit

/// The app's entry point.
@main
@MainActor
struct TrainAlarmApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            HomeView(controller: TripController.shared)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Create the controller (and its location manager) as early as possible.
        // If iOS closed the app during a trip and relaunches it in the background
        // because you entered the area around your stop, this is what catches that event.
        _ = TripController.shared
        return true
    }
}
