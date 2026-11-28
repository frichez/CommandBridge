import AppKit

/// The background service: polls the Echo's voice history, routes what was said to an app, speaks the apps' replies
/// and alerts. Alerts (unsolicited) respect the quiet hours and are spaced by at least alertGapSeconds; replies always speak.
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
    private let camera = CameraVoice()
    private let heater = HeaterVoice()

    init(_ cfg: Config) {
        self.cfg = cfg; amazon = Amazon(cfg); router = Router(routes: cfg.routes)
    }

    func start() {
        Log.write("AlexaBridge started: \(cfg.device) on \(cfg.amazon), history every \(Int(cfg.pollSeconds)) s, "
                  + "quiet hours \(cfg.quietText), routes: " + cfg.routes.map { "\($0.app) \($0.keywords)" }.joined(separator: "; "))
        // Events from the apps that are worth saying.
        AppLink.onEvent(from: "CameraBar") { [weak self] _, type, body in
            guard type == "incident", let text = CameraVoice.alert(body) else { return }
            self?.alert(from: "CameraBar", text)
        }
        // AlexaBridge's own AppLink API: any app may ask it to speak; "ask" answers a sentence without speaking (tests).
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
    }

    private func status() -> [String: Any] {
        ["device": cfg.device, "amazon": cfg.amazon, "quiet_hours": cfg.quietText, "quiet_now": cfg.isQuiet(),
         "listening": primed && lastPollError == nil, "error": lastPollError ?? NSNull()]
    }

    // MARK: speaking

    private func alert(from app: String, _ text: String) {
        guard !text.isEmpty else { return }
        if cfg.isQuiet() { Log.write("alert from \(app) not spoken (quiet hours): \(text)"); return }
        let since = Date().timeIntervalSince(lastAlert)
        if since < cfg.alertGapSeconds {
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
                let records = try await amazon.history().filter { $0.device == cfg.device }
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
