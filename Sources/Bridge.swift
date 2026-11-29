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
    private var telegram: TelegramBot?  // the Telegram chat's commands (TelegramCommands.swift)

    init(_ cfg: Config) {
        self.cfg = cfg; amazon = Amazon(cfg); router = Router(routes: cfg.routes)
    }

    func start() {
        Log.write("CommandBridge started: \(cfg.device) on \(cfg.amazon), history every \(Int(cfg.pollSeconds)) s, "
                  + "quiet hours \(cfg.quietText), routes: " + cfg.routes.map { "\($0.app) \($0.keywords)" }.joined(separator: "; "))
        // Events from the apps that are worth saying.
        AppLink.onEvent(from: "CameraBar") { [weak self] _, type, body in
            guard type == "incident", let text = CameraVoice.alert(body) else { return }
            self?.alert(from: "CameraBar", text)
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
            }
        }
        // The salon's Nest starting to heat.
        AppLink.onEvent(from: "HeaterBar") { [weak self] _, type, body in
            guard type == "heating", let text = HeaterVoice.heatingAlert(body) else { return }
            self?.alert(from: "HeaterBar", text, gap: false)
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
            default:
                reply(.failed("unknown action \(action): use say or ask"))
            }
        })
        Task { await pollLoop() }
        telegram = TelegramBot(menu: TelegramCommands.menu) { cmd, args in await TelegramCommands.run(cmd, args) }
        if let telegram { telegram.start() } else { Log.write("Telegram commands: off (no bot in \(TelegramBot.notifyFile.path))") }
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
        default: return (app, "Je ne sais pas parler à \(app).")
        }
    }
}
