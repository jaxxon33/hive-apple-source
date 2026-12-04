#if HIVE2 && os(iOS)
import AppIntents

// Voice-only shortcuts that open nothing. Siri speaks the dialog; for Settle and Snooze
// it first names the thread and asks. They use the same report builder and the same
// triage path (read, act on the version heard, confirm, single-flight) as the Talk screen.
// Siri's confirmation is advisory; the in-app Talk screen enforces the spoken grammar.

enum VoiceIntentSupport {
    static func items() async throws -> [VoiceItem] {
        let client = await VoiceServices.client()
        return VoiceReport.items(from: try await client.triage().threads)
    }

    static func dialog(_ text: String) -> IntentDialog { IntentDialog(stringLiteral: text) }

    static func perform(_ action: VoiceActionRequest.Action, on item: VoiceItem) async -> String {
        let client = await VoiceServices.client()
        let request = VoiceActionRequest(requestId: UUID().uuidString, item: item, action: action)
        let (outcome, message) = await VoiceServices.triage(request, client: client)
        switch outcome {
        case .confirmed: return message + "."
        case .stale, .uncertain: return message + " Ask again for a fresh look."
        case .failed, .busy, .expired: return message + "."
        }
    }
}

enum VoiceSnoozeChoice: String, AppEnum {
    case hour, tomorrow, monday

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Snooze time"
    static var caseDisplayRepresentations: [VoiceSnoozeChoice: DisplayRepresentation] = [
        .hour: "1 hour", .tomorrow: "Tomorrow", .monday: "Monday",
    ]

    var preset: SnoozePreset {
        switch self {
        case .hour: return .hour
        case .tomorrow: return .tomorrow
        case .monday: return .monday
        }
    }

    var spoken: String {
        switch self {
        case .hour: return "for 1 hour"
        case .tomorrow: return "until tomorrow"
        case .monday: return "until Monday"
        }
    }
}

struct WhatNeedsMeIntent: AppIntent {
    static var title: LocalizedStringResource = "What needs me in Hive"
    static var description = IntentDescription("Hear what needs you, without opening Hive.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text: String
        do { text = VoiceReport.fullReport(try await VoiceIntentSupport.items()) }
        catch { text = "I couldn't reach Hive." }
        return .result(dialog: VoiceIntentSupport.dialog(text))
    }
}

struct SettleThisIntent: AppIntent {
    static var title: LocalizedStringResource = "Settle this in Hive"
    static var description = IntentDescription("Settle the top thing that needs you, after confirming which one.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let items: [VoiceItem]
        do { items = try await VoiceIntentSupport.items() }
        catch { return .result(dialog: VoiceIntentSupport.dialog("I couldn't reach Hive. Nothing was settled.")) }
        guard let item = items.first else { return .result(dialog: VoiceIntentSupport.dialog(VoiceReport.nothing)) }
        try await requestConfirmation(result: confirmation("Settle \(item.who) in \(item.place)? \(item.ask)"))
        let message = await VoiceIntentSupport.perform(.settle, on: item)
        return .result(dialog: VoiceIntentSupport.dialog(message))
    }

    private func confirmation(_ text: String) -> some IntentResult & ProvidesDialog {
        .result(dialog: VoiceIntentSupport.dialog(text))
    }
}

struct SnoozeThisIntent: AppIntent {
    static var title: LocalizedStringResource = "Snooze this in Hive"
    static var description = IntentDescription("Snooze the top thing that needs you for 1 hour, until tomorrow or until Monday.")
    static var openAppWhenRun = false

    @Parameter(title: "For how long", requestValueDialog: "Snooze for 1 hour, tomorrow, or Monday?")
    var choice: VoiceSnoozeChoice

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let items: [VoiceItem]
        do { items = try await VoiceIntentSupport.items() }
        catch { return .result(dialog: VoiceIntentSupport.dialog("I couldn't reach Hive. Nothing was snoozed.")) }
        guard let item = items.first else { return .result(dialog: VoiceIntentSupport.dialog(VoiceReport.nothing)) }
        try await requestConfirmation(result: confirmation("Snooze \(item.who) in \(item.place) \(choice.spoken)? \(item.ask)"))
        let message = await VoiceIntentSupport.perform(.snooze(choice.preset), on: item)
        return .result(dialog: VoiceIntentSupport.dialog(message))
    }

    private func confirmation(_ text: String) -> some IntentResult & ProvidesDialog {
        .result(dialog: VoiceIntentSupport.dialog(text))
    }
}

struct HiveVoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhatNeedsMeIntent(),
                    phrases: ["What needs me in \(.applicationName)", "What needs me on \(.applicationName)"],
                    shortTitle: "What needs me", systemImageName: "tray.full")
        AppShortcut(intent: SettleThisIntent(),
                    phrases: ["Settle this in \(.applicationName)"],
                    shortTitle: "Settle this", systemImageName: "checkmark.circle")
        AppShortcut(intent: SnoozeThisIntent(),
                    phrases: ["Snooze this in \(.applicationName)"],
                    shortTitle: "Snooze this", systemImageName: "moon.zzz")
    }
}
#endif
