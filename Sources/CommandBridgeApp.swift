import AppKit

/// CommandBridge: the remote of CameraBar, PresenceBar and HeaterBar, by voice on the Echo and by Telegram commands.
/// It holds all the voice and chat handling and talks to the apps through their general-purpose AppLink API (AppLink.swift). No window, no menu bar icon.
///   open build/CommandBridge.app            run the bridge (stop it with: pkill -x CommandBridge)
///   CommandBridge say "texte"               speak on the Echo now (ignores quiet hours)
///   CommandBridge heard                     last sentence the Echo heard
///   CommandBridge history                   the Echo's entries of the last hour
///   CommandBridge devices                   Alexa devices on the account
///   CommandBridge ask "quoi de neuf caméras"  the running bridge answers a sentence as if heard (nothing is spoken)
///   CommandBridge alert "texte"             an alert through the running bridge (quiet hours and 30 s gap apply)
///   CommandBridge get PresenceBar           any app's AppLink state, as JSON
///   CommandBridge telegram "/heat office on"  what a Telegram command would answer (runs it; nothing is sent)
///   CommandBridge test-alert [seconds]      a test photo alert in the Telegram chat, sent the way CameraBar does
///                                           (the live picture through the running bridge; wait to lock the phone);
///                                           its buttons act on today's latest incident with a person or vehicle
@main @MainActor
enum CommandBridgeMain {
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
            guard !arg.isEmpty else { throw BridgeError("usage: CommandBridge say \"texte\"") }
            try await Amazon(cfg).speak(arg)
            print("spoken on \(cfg.device)")
        case "heard":
            let all = try await Amazon(cfg).ourHistory()
            if let r = all.first(where: { $0.transcript != nil }) {
                print("\(DateFormatter.localizedString(from: r.time, dateStyle: .none, timeStyle: .medium))  \(r.transcript!)"
                      + (all.first?.key == r.key ? "" : "   (answered since)"))
            } else { print("nothing heard on \(cfg.device) in the last hour") }
        case "history":  // the Echo's entries of the last hour, oldest first (key = Amazon's record key)
            for r in try await Amazon(cfg).ourHistory().reversed() {
                print("\(DateFormatter.localizedString(from: r.time, dateStyle: .none, timeStyle: .medium))  "
                      + "\(r.key.split(separator: "#").dropFirst().first ?? "")  \(r.transcript ?? "(no transcript: our speech or wake word)")"
                      + (r.kind.isEmpty ? "" : "   [\(r.kind)]") + (r.alexaSaid.map { "\n          Alexa: \($0)" } ?? ""))
            }
        case "devices":
            for d in try await Amazon(cfg).devices() { print(d) }
        case "ask":   // through the running bridge, exactly as a heard sentence, but nothing is spoken
            let r = await AppLink.perform("CommandBridge", "ask", ["text": arg], timeout: 20)
            guard let j = r.body else { throw BridgeError("CommandBridge: \(r.error ?? "?")") }
            print((j["app"] as? String).map { "-> \($0): \(j["answer"] as? String ?? "")" } ?? "not for us (no keyword matched)")
        case "alert":  // as an app would: the running bridge applies quiet hours and the 30 s gap
            let r = await AppLink.perform("CommandBridge", "say", ["text": arg, "alert": true])
            print(r.body != nil ? "alert sent to CommandBridge" : "CommandBridge: \(r.error ?? "?"): nothing spoken")
        case "get":    // any app's AppLink state, as JSON
            let r = await AppLink.get(arg)
            guard let j = r.body else { throw BridgeError("\(arg): \(r.error ?? "?")") }
            let d = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: d, as: UTF8.self))
        case "telegram":  // a Telegram command, run here; the reply is printed, not sent
            var words = arg.split(separator: " ").map(String.init)
            let c = words.isEmpty ? "help" : String(words.removeFirst().drop { $0 == "/" }).lowercased()
            switch await TelegramCommands.run(c, words) {
            case .text(let t): print(t)
            case .photo(let jpeg, let caption):
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-photo.jpg")
                try jpeg.write(to: out)
                print("photo (\(jpeg.count / 1024) KB) saved to \(out.path)\ncaption: \(caption)")
            case .video(let mp4, let caption):
                let out = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-video.mp4")
                try mp4.write(to: out)
                print("video (\(mp4.count / 1024) KB) saved to \(out.path)\ncaption: \(caption)")
            }
        case "test-alert":  // the live camera picture as an alert, through the running bridge, like CameraBar's
            if let s = Double(arg), s > 0 { print("sending in \(Int(s)) s - lock your phone now"); try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
            let p = await AppLink.perform("CameraBar", "photo")
            guard let path = p.body?["file"] as? String, URL(fileURLWithPath: path).lastPathComponent.hasPrefix("camerabar-photo-")
            else { throw BridgeError("CameraBar: \(p.error ?? "no picture")") }
            let alert = FileManager.default.temporaryDirectory.appendingPathComponent("camerabar-alert-test-\(UUID().uuidString).jpg")
            try FileManager.default.moveItem(at: URL(fileURLWithPath: path), to: alert)
            let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            // its buttons act on today's latest incident with a person or vehicle, if any
            let today = (await AppLink.get("CameraBar")).body?["incidents_today"] as? [[String: Any]] ?? []
            let incident = today.last { $0["real"] as? Bool == true }?["id"] as? String
            var a: [String: Any] = ["file": alert.path, "title": "Motion: Test", "text": "Test alert at \(time)"
                                    + (incident.map { "\nButtons: today's incident at \($0.split(separator: "_")[1].replacingOccurrences(of: "-", with: ":"))" } ?? "")]
            if let incident { a["incident"] = incident; print("its buttons act on \(incident)") }
            let r = await AppLink.perform("CommandBridge", "alert", a, timeout: 45)
            if r.body == nil { try? FileManager.default.removeItem(at: alert) }
            print(r.body != nil ? "test alert sent to Telegram" : "CommandBridge: \(r.error ?? "?")")
        default:
            throw BridgeError("unknown command \(cmd): use say, heard, history, devices, ask, alert, get, telegram or test-alert")
        }
    }

    static func runBridge() {
        let me = Bundle.main.bundleIdentifier ?? "be.home.CommandBridge"
        if NSRunningApplication.runningApplications(withBundleIdentifier: me).count > 1 {
            Log.write("CommandBridge is already running"); exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        do {
            let bridge = Bridge(try Config.load())
            bridge.start()
            withExtendedLifetime(bridge) { app.run() }
        } catch {
            Log.write("CommandBridge cannot start: \(error)")
            exit(1)
        }
    }
}
