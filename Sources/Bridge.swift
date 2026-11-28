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
    private var pending: [String: (app: String, timeout: Task<Void, Never>)] = [:]
    private var speech: Task<Void, Never>?
    private var lastPollError: String?
    private var observers: [NSObjectProtocol] = []

    init(_ cfg: Config) {
        self.cfg = cfg; amazon = Amazon(cfg); router = Router(routes: cfg.routes)
    }

    func start() {
        Log.write("AlexaBridge started: \(cfg.device) on \(cfg.amazon), history every \(Int(cfg.pollSeconds)) s, "
                  + "quiet hours \(cfg.quietText), routes: " + cfg.routes.map { "\($0.app) \($0.keywords)" }.joined(separator: "; "))
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: Link.say, object: nil, queue: .main) { [weak self] n in
            let app = n.object as? String ?? "?", text = n.userInfo?["text"] as? String ?? ""
            MainActor.assumeIsolated { self?.alert(from: app, text) }
        })
        observers.append(dnc.addObserver(forName: Link.reply, object: nil, queue: .main) { [weak self] n in
            let id = n.userInfo?["id"] as? String ?? "", text = n.userInfo?["text"] as? String ?? ""
            MainActor.assumeIsolated { self?.replied(id, text) }
        })
        Task { await pollLoop() }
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
                    for r in said.reversed() where !seen.contains(r.key) { heard(r.transcript!) }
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
        var text = fold(transcript)
        if text.hasPrefix("alexa ") { text.removeFirst(6) }
        guard let app = router.app(for: text) else { Log.write("heard \"\(transcript)\" (not for us)"); return }
        Log.write("heard \"\(transcript)\" -> \(app)")
        guard Self.isRunning(app) else { speak("\(app) n'est pas lancé."); return }
        let id = UUID().uuidString
        pending[id] = (app, Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, self.pending.removeValue(forKey: id) != nil else { return }
            Log.write("\(app) did not answer")
            self.speak("\(app) ne répond pas.")
        })
        Link.post(Link.command, object: app, ["id": id, "text": text, "heard": transcript])
    }

    private func replied(_ id: String, _ text: String) {
        guard let p = pending.removeValue(forKey: id) else { return }
        p.timeout.cancel()
        Log.write("\(p.app) answers: \(text.isEmpty ? "(nothing to say)" : text)")
        if !text.isEmpty { speak(text) }
    }

    static func isRunning(_ app: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.localizedName == app || $0.bundleURL?.deletingPathExtension().lastPathComponent == app
        }
    }
}
