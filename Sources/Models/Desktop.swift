import Foundation

/// Hive desktop live view. The server contract is hive-api `GET /api/desktop`
/// and `GET /api/desktop/frame` (snake_case JSON, frame identity in headers).
enum DesktopError: LocalizedError {
    case incomplete
    var errorDescription: String? { "The desktop state on screen is incomplete. Wait for it to refresh." }
}

enum Desktop {
    struct Display: Equatable, Decodable {
        var instanceId: String
        var name: String?

        enum CodingKeys: String, CodingKey {
            case instanceId = "instance_id"
            case name
        }
    }

    struct Status: Equatable, Decodable {
        var enabled: Bool
        var state: String?
        var holder: String?
        var epoch: String?
        var gen: UInt64?
        var frameAgeMs: UInt64?
        var persistOk: Bool?
        /// Missing means Resume is off. Only an explicit true shows the button.
        var resumeAvailable: Bool = false
        var controlOrigin: String?
        var uncontained: Bool?
        var egressOk: Bool?
        var frameCapture: String?
        var display: Display?

        enum CodingKeys: String, CodingKey {
            case enabled, state, holder, epoch, gen, display
            case frameAgeMs = "frame_age_ms"
            case persistOk = "persist_ok"
            case resumeAvailable = "resume_available"
            case controlOrigin = "control_origin"
            case uncontained
            case egressOk = "egress_ok"
            case frameCapture = "frame_capture"
        }

        init(enabled: Bool, state: String?, holder: String?, epoch: String?, gen: UInt64?, frameAgeMs: UInt64?, persistOk: Bool?, resumeAvailable: Bool = false, uncontained: Bool? = nil, egressOk: Bool? = nil, frameCapture: String? = nil, display: Display? = nil) {
            self.enabled = enabled
            self.state = state
            self.holder = holder
            self.epoch = epoch
            self.gen = gen
            self.frameAgeMs = frameAgeMs
            self.persistOk = persistOk
            self.resumeAvailable = resumeAvailable
            self.uncontained = uncontained
            self.egressOk = egressOk
            self.frameCapture = frameCapture
            self.display = display
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            enabled = try container.decode(Bool.self, forKey: .enabled)
            state = try container.decodeIfPresent(String.self, forKey: .state)
            holder = try container.decodeIfPresent(String.self, forKey: .holder)
            epoch = try container.decodeIfPresent(String.self, forKey: .epoch)
            gen = try container.decodeIfPresent(UInt64.self, forKey: .gen)
            frameAgeMs = try container.decodeIfPresent(UInt64.self, forKey: .frameAgeMs)
            persistOk = try container.decodeIfPresent(Bool.self, forKey: .persistOk)
            resumeAvailable = (try? container.decode(Bool.self, forKey: .resumeAvailable)) ?? false
            controlOrigin = try? container.decode(String.self, forKey: .controlOrigin)
            uncontained = Self.flag(container, .uncontained)
            egressOk = try? container.decode(Bool.self, forKey: .egressOk)
            frameCapture = try container.decodeIfPresent(String.self, forKey: .frameCapture)
            display = try? container.decode(Display.self, forKey: .display)
        }

        /// A bool, or true when a non-null non-bool value is present.
        private static func flag(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Bool? {
            if let value = try? container.decode(Bool.self, forKey: key) { return value }
            guard container.contains(key) else { return nil }
            if (try? container.decodeNil(forKey: key)) == true { return nil }
            return true
        }
    }

    struct FrameMeta: Equatable {
        var epoch: String?
        var gen: UInt64?
        var state: String?
        var ageMs: UInt64?
        var reason: String?
        var display: String?
        var capturedAt: String?
    }

    enum FrameFetch: Equatable {
        case image(FrameMeta, Data)
        case empty(FrameMeta)
        case failed
    }

    enum FrameEvent: Equatable {
        case image(FrameMeta)
        case empty(FrameMeta)
        case failed
    }

    /// Identity of the picture on screen, including when it arrived locally.
    struct HeldPicture: Equatable {
        var epoch: String
        var gen: UInt64
        var display: String?
        var capturedAt: String?
        var producerAgeMs: UInt64
        var receivedAtMs: UInt64
        /// A failed fetch stays on this picture until a newer one is adopted.
        var unavailable: Bool = false
    }

    struct Picture: Equatable {
        var held: HeldPicture?
        var current: Bool
        var note: String?
        /// True when this decision replaced the held picture with new bytes.
        var adopted: Bool
        /// The bytes are from a different desktop than the latest status.
        var historical: Bool
    }

    enum Poll: Equatable {
        case status(Status)
        case hidden
        case unchanged
    }

    /// Which hive server and pairing a status read belongs to.
    struct Context: Equatable {
        var server: String
        var paired: Bool
    }

    /// One in-flight status read. A later read or a context change wins.
    struct Watch: Equatable {
        var generation: UInt64 = 0
        var context = Context(server: "", paired: false)
        var status: Status?
        var fresh = true
    }

    struct ActionReply: Equatable {
        var http: Int
        var ok: Bool
        var state: String?
        var persisted: Bool?
        var draining: Bool
        var uncontained: Bool
        var reconciled: Bool
        var outcome: String?
        var observed: String?
        var error: String?
        var code: String?
    }

    static func showsTile(_ status: Status) -> Bool {
        status.enabled && status.state != nil
    }

    /// A failed read keeps the last picture of the desktop. A refusal or a
    /// switched-off feature hides the tile.
    static func next(previous: Status?, poll: Poll) -> Status? {
        switch poll {
        case .hidden: return nil
        case .unchanged: return previous
        case .status(let status): return showsTile(status) ? status : nil
        }
    }

    /// Begin a status read. A server or pairing change drops the previous desktop first.
    static func startRead(_ watch: Watch, context: Context) -> (Watch, UInt64) {
        var watch = watch
        if watch.context != context {
            watch.status = nil
            watch.fresh = true
            watch.context = context
        }
        watch.generation += 1
        return (watch, watch.generation)
    }

    /// Apply a finished read only if it is still the latest one for this server.
    static func finishRead(_ watch: Watch, ticket: UInt64, context: Context, poll: Poll) -> Watch {
        guard watch.generation == ticket else { return watch }
        guard watch.context == context else {
            var cleared = watch
            cleared.status = nil
            cleared.fresh = true
            cleared.context = context
            return cleared
        }
        switch poll {
        case .hidden:
            return Watch(generation: ticket, context: context, status: nil, fresh: true)
        case .unchanged:
            return Watch(generation: ticket, context: context, status: watch.status, fresh: false)
        case .status(let status):
            return Watch(generation: ticket, context: context, status: showsTile(status) ? status : nil, fresh: true)
        }
    }

    /// Unpair, or anything else that must not be restored by a late read.
    static func drop(_ watch: Watch) -> Watch {
        var watch = watch
        watch.generation += 1
        watch.status = nil
        watch.fresh = true
        watch.context.paired = false
        return watch
    }

    static func validEpoch(_ epoch: String) -> Bool {
        guard (1...64).contains(epoch.utf8.count) else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return epoch.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func displayID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "none" { return nil }
        return trimmed
    }

    /// A frame from another epoch, or an older generation of this one, is not current.
    static func frameCurrent(_ status: Status, _ frame: FrameMeta) -> Bool {
        guard let epoch = status.epoch, validEpoch(epoch), frame.epoch == epoch,
              let statusGen = status.gen, let frameGen = frame.gen else { return false }
        return frameGen >= statusGen
    }

    static func displayAgrees(_ status: Status, _ frameDisplay: String?) -> Bool {
        guard let expected = displayID(status.display?.instanceId) else { return true }
        return displayID(frameDisplay) == expected
    }

    static func pictureMatches(_ held: HeldPicture, _ status: Status) -> Bool {
        let meta = FrameMeta(epoch: held.epoch, gen: held.gen, state: nil, ageMs: nil, reason: nil, display: held.display, capturedAt: held.capturedAt)
        return frameCurrent(status, meta) && displayAgrees(status, held.display)
    }

    /// These empty replies are temporary. The picture already on screen stays
    /// only when it still belongs to the latest desktop.
    static func keepFrame(_ reason: String?) -> Bool {
        reason == "rate_limited" || reason == "superseded" || reason == "control_in_progress" || reason == "capture_cancelled"
    }

    static func ageLabel(_ ms: UInt64?) -> String? {
        guard let ms else { return nil }
        return "updated \(ms / 1000)s ago"
    }

    /// Producer age plus the time since this device received the picture.
    static func displayedAge(producerAgeMs: UInt64, elapsedMs: UInt64) -> String {
        let sum = producerAgeMs.addingReportingOverflow(elapsedMs)
        return ageLabel(sum.overflow ? UInt64.max : sum.partialValue) ?? "updated 0s ago"
    }

    static func holderLine(_ status: Status) -> String {
        let holder = status.holder?.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = holder.flatMap { $0.isEmpty ? nil : $0 }
        switch status.state {
        case "free": return "Free"
        case "agent": return named.map { "Agent · \($0)" } ?? "Agent"
        case "human": return named.map { "Human · \($0)" } ?? "Human"
        case "stopped": return "Stopped"
        case "draining": return "Shutting down"
        default: return status.state ?? "Desktop"
        }
    }

    /// Faults to show even when nobody on this device pressed Stop.
    static func situation(_ status: Status, statusFresh: Bool) -> [String] {
        var lines: [String] = []
        if !statusFresh { lines.append("Desktop status unavailable. Stop still works.") }
        if status.state == "draining" { lines.append("Shutting down.") }
        if status.uncontained == true {
            lines.append(status.state == "stopped" ? "Stopped, but not fully contained." : "Not fully contained.")
        }
        if status.persistOk == false { lines.append("Not saved yet.") }
        if status.egressOk == false { lines.append("Transport unavailable.") }
        if let capture = status.frameCapture?.trimmingCharacters(in: .whitespacesAndNewlines),
           !capture.isEmpty, capture != "idle" {
            lines.append("Picture capture is \(capture).")
        }
        return lines
    }

    static func agentHolds(_ status: Status) -> Bool { status.state == "agent" }

    /// Resume is owner-only, and only when this server says it can resume the epoch on screen.
    static func canResume(_ status: Status?, ownerApp: Bool) -> Bool {
        guard ownerApp, let status, status.resumeAvailable, status.state == "stopped",
              let epoch = status.epoch, validEpoch(epoch), status.gen != nil else { return false }
        return true
    }

    static func resumeNote(_ status: Status?, secureControlAvailable: Bool = false) -> String? {
        guard let status, status.state == "stopped", !status.resumeAvailable else { return nil }
        if secureControlAvailable, let raw = status.controlOrigin, DesktopControlAddress.origin(raw) != nil {
            return "Use Secure control to start the desktop or enter private details."
        }
        return "The owner resumes this on the desktop host."
    }

    /// Fence the held picture against the latest status. `event` is nil when
    /// only the status changed. Pass the status from after the frame read.
    static func reducePicture(status: Status?, statusFresh: Bool, held: HeldPicture?, event: FrameEvent?, nowMs: UInt64) -> Picture {
        guard let status else { return Picture(held: nil, current: false, note: nil, adopted: false, historical: false) }
        var held = held
        var adopted = false
        var fetchNote: String?
        if let event {
            switch event {
            case .image(let meta):
                if shouldAdopt(held, status: status, meta: meta) {
                    held = HeldPicture(
                        epoch: meta.epoch ?? "",
                        gen: meta.gen ?? 0,
                        display: displayID(meta.display),
                        capturedAt: meta.capturedAt,
                        producerAgeMs: meta.ageMs ?? 0,
                        receivedAtMs: nowMs
                    )
                    adopted = true
                }
            case .empty(let meta):
                if !keepFrame(meta.reason) {
                    held = nil
                    fetchNote = emptyNote(meta.reason)
                }
            case .failed:
                fetchNote = Self.pictureUnavailable
                if var current = held {
                    current.unavailable = true
                    held = current
                }
            }
        }
        if !statusFresh {
            if let held, !pictureMatches(held, status) {
                return Picture(held: held, current: false, note: "This picture is from an earlier desktop.", adopted: false, historical: true)
            }
            return Picture(held: held, current: false, note: failureNote(held, fetchNote), adopted: adopted, historical: false)
        }
        guard let held else { return Picture(held: nil, current: false, note: fetchNote, adopted: false, historical: false) }
        if pictureMatches(held, status) {
            if held.unavailable || (fetchNote != nil && !adopted) {
                return Picture(held: held, current: false, note: failureNote(held, fetchNote), adopted: false, historical: false)
            }
            return Picture(held: held, current: true, note: nil, adopted: adopted, historical: false)
        }
        return Picture(held: held, current: false, note: "This picture is from an earlier desktop.", adopted: false, historical: true)
    }

    static let pictureUnavailable = "Picture unavailable. Stop still works."

    /// The fetch failure stays until a successful fresh capture replaces the picture.
    private static func failureNote(_ held: HeldPicture?, _ fetchNote: String?) -> String? {
        if let fetchNote { return fetchNote }
        return held?.unavailable == true ? pictureUnavailable : nil
    }

    private static func shouldAdopt(_ held: HeldPicture?, status: Status, meta: FrameMeta) -> Bool {
        guard frameCurrent(status, meta), displayAgrees(status, meta.display) else { return false }
        guard let held else { return true }
        if pictureMatches(held, status), sameCapture(held, meta) { return false }
        // Wall-clock order applies only inside one epoch, display, and generation.
        // A newer generation, like a restarted desktop, can carry an earlier clock.
        if ordersCaptures(held, meta), captureIsOlder(held.capturedAt, meta.capturedAt) { return false }
        if olderGeneration(held, meta) { return false }
        return true
    }

    private static func ordersCaptures(_ held: HeldPicture, _ meta: FrameMeta) -> Bool {
        guard let epoch = meta.epoch, held.epoch == epoch, let gen = meta.gen, held.gen == gen else { return false }
        return displayID(held.display) == displayID(meta.display)
    }

    /// A lower generation of the same desktop is stale even when its clock is later.
    private static func olderGeneration(_ held: HeldPicture, _ meta: FrameMeta) -> Bool {
        guard let epoch = meta.epoch, held.epoch == epoch, let gen = meta.gen, gen < held.gen else { return false }
        return displayID(held.display) == displayID(meta.display)
    }

    private static func sameCapture(_ held: HeldPicture, _ meta: FrameMeta) -> Bool {
        held.epoch == meta.epoch && held.gen == meta.gen && displayID(held.display) == displayID(meta.display) && held.capturedAt == meta.capturedAt
    }

    /// ISO-8601 capture times sort in time order. Anything else is not compared.
    private static func captureIsOlder(_ held: String?, _ incoming: String?) -> Bool {
        guard let held, let incoming, held.contains("T"), incoming.contains("T") else { return false }
        return incoming < held
    }

    private static func emptyNote(_ reason: String?) -> String? {
        switch reason {
        case "no_display": return "No picture."
        case "draining": return "Shutting down."
        default: return nil
        }
    }

    static func interpretStatus(http: Int, data: Data) -> Poll {
        if http == 401 || http == 403 { return .hidden }
        guard http == 200, let status = try? JSONDecoder().decode(Status.self, from: data) else { return .unchanged }
        return status.enabled ? .status(status) : .hidden
    }

    static func interpretFrame(status: Int, headers: [String: String], body: Data) -> FrameFetch {
        let lower = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        let meta = FrameMeta(
            epoch: lower["x-desktop-epoch"],
            gen: lower["x-desktop-gen"].flatMap(UInt64.init),
            state: lower["x-desktop-state"],
            ageMs: lower["x-desktop-frame-age-ms"].flatMap(UInt64.init),
            reason: lower["x-desktop-reason"],
            display: lower["x-desktop-display"],
            capturedAt: lower["x-desktop-captured-at"]
        )
        if status == 204 { return .empty(meta) }
        let jpeg = body.count >= 2 && body.count <= 4 * 1024 * 1024 && body.starts(with: [UInt8(0xFF), 0xD8])
        let type = lower["content-type"]?.lowercased() ?? ""
        if status == 200 && jpeg && (type.isEmpty || type.hasPrefix("image/jpeg")) {
            return .image(meta, body)
        }
        return .failed
    }

    static func parseAction(http: Int, data: Data) -> ActionReply {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let uncontained = json["uncontained"].map { value in
            !(value is NSNull) && (value as? Bool) != false
        } ?? false
        return ActionReply(
            http: http,
            ok: json["ok"] as? Bool == true,
            state: json["state"] as? String,
            persisted: json["persisted"] as? Bool,
            draining: json["draining"] as? Bool == true,
            uncontained: uncontained,
            reconciled: json["reconciled"] as? Bool == true,
            outcome: json["outcome"] as? String,
            observed: json["observed_state"] as? String,
            error: json["error"] as? String,
            code: json["code"] as? String
        )
    }

    static func stopSummary(_ reply: ActionReply) -> String {
        if reply.http == 504 || reply.outcome == "unknown" {
            return "Stop didn't confirm. Last state: \(reply.observed ?? "unknown")."
        }
        if reply.http == 200 && reply.ok {
            var parts = ["Stopped."]
            if reply.draining { parts.append("Still shutting down.") }
            if reply.persisted == false { parts.append("Not saved yet.") }
            if reply.uncontained { parts.append("Not fully contained.") }
            if reply.reconciled { parts.append("Confirmed after a slow stop.") }
            return parts.joined(separator: " ")
        }
        return reply.error ?? "HTTP \(reply.http)"
    }

    static func resumeSummary(_ reply: ActionReply) -> String {
        if reply.http == 409 || reply.code == "stale_owner_request" {
            return "The desktop changed. Look again before resuming."
        }
        if reply.http == 504 || reply.outcome == "unknown" {
            return "Resume didn't confirm. Last state: \(reply.observed ?? "unknown")."
        }
        if reply.http == 200 && reply.ok { return "Resumed." }
        return reply.error ?? "HTTP \(reply.http)"
    }

    static func isStale(_ reply: ActionReply) -> Bool {
        reply.http == 409 || reply.code == "stale_owner_request"
    }

    /// Booleans, never strings. Stop stays off unless the device can settle.
    static func grantBody(action: String, userCode: String?, id: String?, scope: String, view: Bool, stop: Bool) throws -> Data {
        let allowStop = scope == "triage" && stop
        var body: [String: Any] = ["action": action, "desktopView": view, "desktopStop": allowStop]
        if action == "approve" {
            body["userCode"] = userCode ?? ""
            body["scope"] = scope
        } else {
            body["id"] = id ?? ""
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    static func resumeBody(epoch: String, gen: UInt64) throws -> Data {
        guard validEpoch(epoch) else { throw DesktopError.incomplete }
        return try JSONSerialization.data(withJSONObject: ["epoch": epoch, "gen": gen])
    }
}
