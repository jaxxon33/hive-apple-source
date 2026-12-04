import Foundation

/// The composer's saved draft, written by CarPlay voice so the phone's composer opens it
/// next time. Same key and JSON as ComposerView's private `Draft`
/// (text, recipients, pending, attachments, staged); fields this file doesn't know are kept.
enum ComposerDraftStore {
    static func key(baseURL: String, channelId: String, rootId: String?) -> String {
        "hive2.draft.\(baseURL).\(channelId).\(rootId ?? "new")"
    }

    /// The draft after adding a dictated reply. Existing text stays, the reply follows it on
    /// a new paragraph, and the recipient is added. Nil when the existing draft holds a
    /// signed message waiting to send: it must not be edited behind its back.
    static func merged(existing: Data?, recipient: String, text: String) -> Data? {
        var draft: [String: Any] = [:]
        if let existing, let object = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            draft = object
        }
        if let pending = draft["pending"], !(pending is NSNull) { return nil }
        let before = (draft["text"] as? String) ?? ""
        var recipients = (draft["recipients"] as? [String]) ?? []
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
        guard let data = merged(existing: defaults.data(forKey: key), recipient: recipient, text: text) else { return false }
        defaults.set(data, forKey: key)
        return true
    }
}
