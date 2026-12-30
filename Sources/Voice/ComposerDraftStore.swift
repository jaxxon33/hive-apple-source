import Foundation

/// The composer's saved draft, written by CarPlay voice so the phone's composer opens it
/// next time. Same key and JSON as ComposerView's private `Draft`
/// (text, recipients, pending, attachments, staged); fields this file doesn't know are kept.
enum ComposerDraftStore {
    static func key(baseURL: String, channelId: String, rootId: String?) -> String {
        "hive2.draft.\(baseURL).\(channelId).\(rootId ?? "new")"
    }

    /// The draft after adding a dictated reply. Existing text stays, the reply follows it on
    /// a new paragraph, and the recipient is added. Leave unreadable drafts and
    /// signed messages waiting to send untouched.
    static func merged(existing: Data?, recipient: String, text: String) -> Data? {
        var draft: [String: Any] = [:]
        var before = ""
        var recipients: [String] = []
        if let existing {
            guard let object = try? JSONSerialization.jsonObject(with: existing) as? [String: Any],
                  let body = object["text"] as? String,
                  let selected = object["recipients"] as? [String] else { return nil }
            if let pending = object["pending"], !(pending is NSNull) { return nil }
            draft = object
            before = body
            recipients = selected
        }
        if !recipients.contains(recipient) { recipients.append(recipient) }
        draft["text"] = before.isEmpty ? text : before + "\n\n" + text
        draft["recipients"] = recipients
        return try? JSONSerialization.data(withJSONObject: draft)
    }

    /// True when the composer text contains anything beyond `@Name` mentions for the selected
    /// recipients. A composer with only pre-filled or tapped mentions is not a draft worth saving.
    static func hasMessageContent(text: String, recipientTitles: [String]) -> Bool {
        var remaining = text
        for title in recipientTitles.sorted(by: { $0.count > $1.count }) where !title.isEmpty {
            remaining = remaining.replacingOccurrences(of: "@\(title)", with: "")
        }
        return !remaining.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Saves the reply as the composer's draft for this thread. False means nothing was saved.
    @discardableResult
    static func saveVoiceReply(defaults: UserDefaults = .standard, baseURL: String, channelId: String,
                               rootId: String, recipient: String, text: String) -> Bool {
        let key = key(baseURL: baseURL, channelId: channelId, rootId: rootId)
        let stored = defaults.object(forKey: key)
        guard stored == nil || stored is Data,
              let data = merged(existing: stored as? Data, recipient: recipient, text: text) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}

/// One-tap prompts shown between Close and Send in the composer.
enum ComposerQuickPrompt: String, CaseIterable, Identifiable {
    case `continue`
    case nextStep

    var id: String { rawValue }

    var label: String {
        switch self {
        case .continue: return "Continue"
        case .nextStep: return "Next step?"
        }
    }

    var text: String {
        switch self {
        case .continue: return "continue."
        case .nextStep: return "what's the next step or is this thread ready to be settled?"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .continue: return "composer-quick-continue"
        case .nextStep: return "composer-quick-next-step"
        }
    }

    /// Ensure every selected recipient is mentioned and append this prompt cleanly.
    func compose(text currentText: String, recipientTitles: [String]) -> String {
        var base = currentText
        for title in recipientTitles where !title.isEmpty {
            if !Self.hasMention(title, in: base) {
                base += (base.isEmpty || base.hasSuffix(" ") ? "" : " ") + "@\(title) "
            }
        }
        var trimmedEnd = base
        while let last = trimmedEnd.last, last == " " || last == "\t" {
            trimmedEnd.removeLast()
        }
        if trimmedEnd.isEmpty { return text }
        if trimmedEnd.hasSuffix("\n") { return trimmedEnd + text }
        if trimmedEnd == text || trimmedEnd.hasSuffix(" \(text)") || trimmedEnd.hasSuffix("\n\(text)") {
            return trimmedEnd
        }
        return "\(trimmedEnd) \(text)"
    }

    private static func hasMention(_ title: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: title)
        let pattern = "(?<![\\p{L}\\p{N}_])@\(escaped)(?![\\p{L}\\p{N}_-])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
