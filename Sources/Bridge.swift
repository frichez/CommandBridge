import AppKit

/// The background service: polls the Echo's voice history, routes what was said to an app, speaks the apps' replies
/// and alerts; starts the Telegram commands (TelegramBot.swift). Alerts (unsolicited) respect the quiet hours and are spaced by at least alertGapSeconds; replies always speak.
@MainActor
final class Bridge {
    private let cfg: Config
    private let amazon: Amazon
    private let router: Router
    private var seen: Set<String> = []
    private var primed = false
    private var lastAlert = Date.distantPast
    private var speech: Task<Void, Never>?
    private var lastPollError: String?
    private var lastHeard: (text: String, time: Date)?

    private lazy var presence = PresenceVoice(names: cfg.spokenNames)
    private var presenceChanges: [[String: Any]] = []
    private let camera = CameraVoice()
    private let heater = HeaterVoice()
    private lazy var homeStatus = StatusVoice(presence: presence, heater: heater)
    /// Subjects (bad air, frost, cameras without picture) whose problem was spoken, so that its end is said too.
    private var said: Set<String> = []
    private var telegram: TelegramBot?  // the Telegram chat's commands (TelegramCommands.swift)

    init(_ cfg: Config) {
        self.cfg = cfg; amazon = Amazon(cfg); router = Router(routes: cfg.routes)
    }

    func start() {
        Log.write("CommandBridge started: \(cfg.device) on \(cfg.amazon), history every \(Int(cfg.pollSeconds)) s, "
                  + "quiet hours \(cfg.quietText), routes: " + cfg.routes.map { "\($0.app) \($0.keywords)" }.joined(separator: "; "))
        // Events from the apps that are worth saying.
        AppLink.onEvent(from: "CameraBar") { [weak self] _, type, body in
            guard let self else { return }
            switch type {
            case "incident": if let text = CameraVoice.alert(body) { alert(from: "CameraBar", text) }
            case "picture":  // no live picture for 2 minutes, then back
                let ok = body["ok"] as? Bool == true
                problem("CameraBar", "picture", ok ? nil : CameraVoice.pictureLost(body), end: "Les caméras ont de nouveau une image.")
            default: break
            }
        }
        // Arrivals and departures: the changes of one check come together; a 2 s pause gathers them into one sentence.
        AppLink.onEvent(from: "PresenceBar") { [weak self] _, type, body in
            guard let self, type == "change" else { return }
            presenceChanges.append(body)
            Task { [self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !self.presenceChanges.isEmpty else { return }
                let batch = self.presenceChanges; self.presenceChanges = []
                if let text = self.presence.greeting(batch) { self.alert(from: "PresenceBar", text, gap: false) }
                await HouseAway.update("presence change")
            }
        }
        // The salon's Nest starting to heat.
        AppLink.onEvent(from: "HeaterBar") { [weak self] _, type, body in
            guard let self else { return }
            switch type {
            case "heating": if let text = HeaterVoice.heatingAlert(body) { alert(from: "HeaterBar", text, gap: false) }
            case "air":  // CO2 at 1500 ppm, then back under 1000
                let room = body["room"] as? String ?? "?", (high, end) = HeaterVoice.airAlert(body)
                problem("HeaterBar", "air \(room)", high, end: end)
            case "frost":  // the thaw isn't said
                if body["frost"] as? Bool == true { problem("HeaterBar", "frost", HeaterVoice.frostAlert(body), end: nil) }
                else { problem("HeaterBar", "frost", nil, end: nil) }
            case "fire":  // only the fire going out is worth saying (a reminder to add a log)
                if let text = HeaterVoice.fireOutAlert(body) { alert(from: "HeaterBar", text, gap: false) }
            case "power":  // a Philips heater switched at its button or in the Philips app
                if let text = HeaterVoice.powerAlert(body) { alert(from: "HeaterBar", text, gap: false) }
            default: break
            }
        }
        // CommandBridge's own AppLink API: any app may ask it to speak; "ask" answers a sentence without speaking (tests).
        AppLink.serve(get: { [weak self] _ in self?.status() ?? [:] }, perform: { [weak self] action, args, reply in
            guard let self else { return reply(.failed("not ready")) }
            let text = args["text"] as? String ?? ""
            switch action {
            case "say":
                if args["alert"] as? Bool == true { self.alert(from: "AppLink", text) } else { self.speak(text) }
                reply(.ok([:]))
            case "ask":
                Task { reply(.ok(await self.route(text).map { ["app": $0.app, "answer": $0.answer] } ?? ["app": NSNull()])) }
            case "alert":  // CameraBar's photo alert: {"file", "title", "text"}; the file is ours to delete
                self.telegramAlert(args, reply)
            default:
                reply(.failed("unknown action \(action): use say, ask or alert"))
            }
        })
        Task { await pollLoop() }
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); await HouseAway.update("launch") }
        telegram = TelegramBot(menu: TelegramCommands.menu, handler: { cmd, args in await TelegramCommands.run(cmd, args) },
                               buttons: { kind, incident, tap in await TelegramCommands.button(kind, incident, tap) })
        if let telegram { telegram.start() } else { Log.write("Telegram: off (no bot in \(TelegramBot.settingsFile.path))") }
    }

    /// Sends a CameraBar alert photo to the Telegram chat. Only CameraBar's own temporary files are read (and deleted).
    private func telegramAlert(_ args: [String: Any], _ reply: @escaping @MainActor (AppLink.Response) -> Void) {
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        guard let path = args["file"] as? String, case let url = URL(fileURLWithPath: path).standardizedFileURL,
              url.deletingLastPathComponent().path == tmp, url.lastPathComponent.hasPrefix("camerabar-alert-"),
              url.pathExtension == "jpg" else { return reply(.failed("no alert picture")) }
        let jpeg = try? Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        guard let jpeg else { return reply(.failed("alert picture not found")) }
        guard let telegram else { return reply(.failed("no Telegram bot set up in CommandBridge")) }
        let title = args["title"] as? String ?? "Motion", text = args["text"] as? String ?? ""
        // the incident's id gets the Video and False alarm buttons (TelegramCommands.button)
        let incident = (args["incident"] as? String).flatMap { TelegramBot.isIncidentID($0) ? $0 : nil }
        telegram.sendAlert(jpeg, title: title, text: text, filename: args["filename"] as? String ?? "camera.jpg",
                           incident: incident) { error in
            Task { @MainActor in
                if let error { Log.write("Telegram alert not sent: \(error)"); reply(.failed("Telegram: \(error)")) }
                else { Log.write("Telegram alert sent: \(title)"); reply(.ok([:])) }
            }
        }
    }

    private func status() -> [String: Any] {
        ["device": cfg.device, "amazon": cfg.amazon, "quiet_hours": cfg.quietText, "quiet_now": cfg.isQuiet(),
         "listening": primed && lastPollError == nil, "error": lastPollError ?? NSNull()]
    }

    // MARK: speaking

    /// `gap: false` for greetings and the heating start, which are rare and must not be swallowed by a camera alert
    /// just before.
    private func alert(from app: String, _ text: String, gap: Bool = true) {
        guard !text.isEmpty else { return }
        if cfg.isQuiet() { Log.write("alert from \(app) not spoken (quiet hours): \(text)"); return }
        let since = Date().timeIntervalSince(lastAlert)
        if gap && since < cfg.alertGapSeconds {
            Log.write("alert from \(app) not spoken (\(Int(since)) s after the previous one): \(text)"); return
        }
        lastAlert = Date()
        Log.write("alert from \(app): \(text)")
        speak(text)
    }

    /// A problem that starts (`text`) or ends (nil) on a subject. During the quiet hours its start is dropped,
    /// not kept for the morning (it may be over by then). Its end (`end`) is said only if its start was.
    private func problem(_ app: String, _ subject: String, _ text: String?, end: String?) {
        if let text {
            if cfg.isQuiet() { Log.write("alert from \(app) not spoken (quiet hours): \(text)"); return }
            said.insert(subject)
            alert(from: app, text, gap: false)
            return
        }
        if said.remove(subject) != nil, let end { alert(from: app, end, gap: false) }
    }

    private func speak(_ text: String) {
        let before = speech
        speech = Task {
            await before?.value
            do { try await amazon.speak(text) } catch { Log.write("speak failed: \(error)") }
        }
    }

    // MARK: listening

    private func pollLoop() async {
        while true {
            do {
                let records = try await amazon.ourHistory()
                if lastPollError != nil { Log.write("voice history readable again"); lastPollError = nil }
                // Only records with a customer transcript count; our own Alexa.Speak entries have none, so the same
                // sentence said twice is two records with two keys and is answered twice.
                let said = records.filter { $0.transcript != nil }
                if primed {
                    for r in said.reversed() where !seen.contains(r.key) {
                        // The same sentence again within 15 s (said twice while waiting for the answer): answered once.
                        let text = fold(r.transcript!)
                        if let last = lastHeard, last.text == text, r.time.timeIntervalSince(last.time) < 15 {
                            Log.write("heard \"\(r.transcript!)\" again within 15 s: answered once")
                        } else { heard(r.transcript!) }
                        lastHeard = (text, r.time)
                    }
                } else {
                    primed = true
                    Log.write("listening (\(said.count) earlier sentences in the last hour ignored)")
                }
                seen.formUnion(said.map(\.key))
                if seen.count > 500 { seen = Set(said.map(\.key)) }
            } catch {
                let e = "\(error)"
                if e != lastPollError { Log.write("voice history: \(e)"); lastPollError = e }
            }
            try? await Task.sleep(nanoseconds: UInt64(cfg.pollSeconds * 1e9))
        }
    }

    private func heard(_ transcript: String) {
        Task {
            guard let r = await route(transcript) else { Log.write("heard \"\(transcript)\" (not for us)"); return }
            Log.write("heard \"\(transcript)\" -> \(r.app): \(r.answer)")
            speak(r.answer)
        }
    }

    /// The app for a sentence (first keyword) and the French answer, or nil when it is not for us.
    func route(_ sentence: String) async -> (app: String, answer: String)? {
        var text = fold(sentence)
        if text.hasPrefix("alexa ") { text.removeFirst(6) }
        guard let app = router.app(for: text) else { return nil }
        switch app {
        case "PresenceBar": return (app, await presence.answer(text))
        case "CameraBar": return (app, await camera.answer(text))
        case "HeaterBar": return (app, await heater.answer(text))
        case "Status": return (app, await homeStatus.answer())
        default: return (app, "Je ne sais pas parler à \(app).")
        }
    }
}
