import Foundation
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Optional last-resort backup: a real iOS system alarm (AlarmKit, iOS 26+).
///
/// It rings even if iOS has closed the app. The trade-off: like the Clock app,
/// it plays through the **speaker** when no headphones are connected. So it's off by default,
/// it's scheduled a few minutes *after* the app's own alarm, and it's cancelled as soon as
/// the app's own alarm rings or the trip ends.
@MainActor
final class SystemBackupAlarm {
    private static let storedIDKey = "systemBackupAlarmID"

    private(set) var scheduledFor: Date?
    private var alarmID: UUID? {
        didSet { UserDefaults.standard.set(alarmID?.uuidString, forKey: Self.storedIDKey) }
    }

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.storedIDKey) {
            alarmID = UUID(uuidString: raw)
        }
    }

    var isSupported: Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Asks for permission to set system alarms. Returns true if allowed.
    func requestPermission() async -> Bool {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            let manager = AlarmManager.shared
            if manager.authorizationState == .notDetermined {
                _ = try? await manager.requestAuthorization()
            }
            return manager.authorizationState == .authorized
        }
        #endif
        return false
    }

    /// Sets (or moves) the backup alarm. Returns true if it was scheduled.
    @discardableResult
    func schedule(at date: Date, destinationName: String) async -> Bool {
        cancel()
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *) {
            guard await requestPermission() else { return false }
            let id = UUID()
            do {
                try await Self.scheduleAlarmKit(id: id, at: date, destinationName: destinationName)
                alarmID = id
                scheduledFor = date
                return true
            } catch {
                return false
            }
        }
        #endif
        return false
    }

    func cancel() {
        #if canImport(AlarmKit)
        if #available(iOS 26.0, *), let id = alarmID {
            // A waiting alarm needs cancel(); one that's already ringing needs stop().
            try? AlarmManager.shared.cancel(id: id)
            try? AlarmManager.shared.stop(id: id)
        }
        #endif
        alarmID = nil
        scheduledFor = nil
    }

    #if canImport(AlarmKit)
    @available(iOS 26.0, *)
    private static func scheduleAlarmKit(id: UUID, at date: Date, destinationName: String) async throws {
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: tr("Wake up! Next: \(destinationName)", "起床！下一站：\(destinationName)")),
            stopButton: AlarmButton(
                text: LocalizedStringResource(stringLiteral: tr("Stop", "停止")),
                textColor: .white,
                systemImageName: "stop.fill"
            )
        )
        let attributes = AlarmAttributes<TrainBackupAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert),
            metadata: TrainBackupAlarmMetadata(),
            tintColor: Color(red: 0.93, green: 0.40, blue: 0.05)
        )
        let configuration = AlarmManager.AlarmConfiguration<TrainBackupAlarmMetadata>.alarm(
            schedule: .fixed(date),
            attributes: attributes
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
    #endif
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct TrainBackupAlarmMetadata: AlarmMetadata {}
#endif
