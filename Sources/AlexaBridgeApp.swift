import AppKit

/// AlexaBridge: one shared Alexa link for CameraBar, PresenceBar and HeaterBar. No window, no menu bar icon.
///   open build/AlexaBridge.app            run the bridge (stop it with: pkill -x AlexaBridge)
///   AlexaBridge say "texte"               speak on the Echo now (ignores quiet hours)
///   AlexaBridge heard                     last sentence the Echo heard
///   AlexaBridge devices                   Alexa devices on the account
///   AlexaBridge ask "quoi de neuf caméras"  route a sentence to its app and print the answer (nothing is spoken)
///   AlexaBridge alert "texte"             send an alert like an app does (quiet hours and 30 s gap apply)
@main @MainActor
enum AlexaBridgeMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // When launched from Finder/open there are no arguments (or only -psn_… on old systems).
        guard let cmd = args.first, !cmd.hasPrefix("-psn") else { return runBridge() }
        Log.toFile = false
        Task { @MainActor in
            do {
                try await cli(cmd, Array(args.dropFirst()).joined(separator: " "))
                exit(0)
            } catch {
                FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
                exit(1)
            }
        }
        RunLoop.main.run()
    }

    @MainActor
    static func cli(_ cmd: String, _ arg: String) async throws {
        let cfg = try Config.load()
        switch cmd {
        case "say":
            guard !arg.isEmpty else { throw BridgeError("usage: AlexaBridge say \"texte\"") }
            try await Amazon(cfg).speak(arg)
            print("spoken on \(cfg.device)")
        case "heard":
            let all = try await Amazon(cfg).history().filter { $0.device == cfg.device }
            if let r = all.first(where: { $0.transcript != nil }) {
                print("\(DateFormatter.localizedString(from: r.time, dateStyle: .none, timeStyle: .medium))  \(r.transcript!)"
                      + (all.first?.key == r.key ? "" : "   (answered since)"))
            } else { print("nothing heard on \(cfg.device) in the last hour") }
        case "devices":
            for d in try await Amazon(cfg).devices() { print(d) }
        case "ask":
            try await ask(cfg, arg)
        case "alert":  // as an app would: the running bridge applies quiet hours and the 30 s gap
            Link.post(Link.say, object: "test", ["app": "test", "text": arg])
            print(Bridge.isRunning("AlexaBridge") ? "alert sent to AlexaBridge" : "AlexaBridge is not running: nothing spoken")
        default:
            throw BridgeError("unknown command \(cmd): use say, heard, devices, ask or alert")
        }
    }

    /// Same path as a heard sentence, minus Amazon: post the command and wait for the app's reply.
    @MainActor
    static func ask(_ cfg: Config, _ sentence: String) async throws {
        var text = fold(sentence)
        if text.hasPrefix("alexa ") { text.removeFirst(6) }
        guard let app = Router(routes: cfg.routes).app(for: text) else { print("not for us (no keyword matched)"); return }
        guard Bridge.isRunning(app) else { print("-> \(app), which is not running"); return }
        let id = UUID().uuidString
        let answer: String? = await withCheckedContinuation { cont in
            var done = false
            let obs = DistributedNotificationCenter.default().addObserver(forName: Link.reply, object: nil, queue: .main) { n in
                guard !done, n.userInfo?["id"] as? String == id else { return }
                done = true; cont.resume(returning: n.userInfo?["text"] as? String ?? "")
            }
            Link.post(Link.command, object: app, ["id": id, "text": text, "heard": sentence])
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                DistributedNotificationCenter.default().removeObserver(obs)
                if !done { done = true; cont.resume(returning: nil) }
            }
        }
        print("-> \(app): " + (answer.map { $0.isEmpty ? "(nothing to say)" : $0 } ?? "no answer within 10 s"))
    }

    static func runBridge() {
        let me = Bundle.main.bundleIdentifier ?? "be.home.AlexaBridge"
        if NSRunningApplication.runningApplications(withBundleIdentifier: me).count > 1 {
            Log.write("AlexaBridge is already running"); exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        do {
            let bridge = Bridge(try Config.load())
            bridge.start()
            withExtendedLifetime(bridge) { app.run() }
        } catch {
            Log.write("AlexaBridge cannot start: \(error)")
            exit(1)
        }
    }
}
