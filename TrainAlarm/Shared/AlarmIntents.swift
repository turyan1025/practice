import AppIntents
import Foundation

/// What a Lock Screen / Dynamic Island button asks the alarm to do.
enum AlarmIntentAction: String {
    case stop
    case snooze
}

/// Connects the buttons to the alarm. The app sets `handler` when it starts;
/// it stays nil in the widget extension, which only draws the buttons.
@MainActor
enum AlarmIntentHandler {
    static var handler: ((AlarmIntentAction) -> Void)?

    static func run(_ action: AlarmIntentAction) {
        handler?(action)
    }
}

/// "I'm awake" on the Lock Screen. iOS runs it inside the app, which is awake during a trip.
/// This file is part of both the app and the widget extension.
struct StopAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "I'm awake"
    static let description = IntentDescription("Stops the train alarm.")

    init() {}

    func perform() async throws -> some IntentResult {
        await AlarmIntentHandler.run(.stop)
        return .result()
    }
}

/// "Snooze 2 min" on the Lock Screen.
struct SnoozeAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze 2 minutes"
    static let description = IntentDescription("Silences the train alarm for 2 minutes.")

    init() {}

    func perform() async throws -> some IntentResult {
        await AlarmIntentHandler.run(.snooze)
        return .result()
    }
}
