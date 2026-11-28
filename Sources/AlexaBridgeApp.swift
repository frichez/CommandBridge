import AppKit

/// AlexaBridge: the voice of CameraBar, PresenceBar and HeaterBar on the Echo. It holds all the voice handling and
/// talks to the apps through their general-purpose AppLink API (AppLink.swift). No window, no menu bar icon.
///   open build/AlexaBridge.app            run the bridge (stop it with: pkill -x AlexaBridge)
///   AlexaBridge say "texte"               speak on the Echo now (ignores quiet hours)
///   AlexaBridge heard                     last sentence the Echo heard
///   AlexaBridge history                   the Echo's entries of the last hour
///   AlexaBridge devices                   Alexa devices on the account
///   AlexaBridge ask "quoi de neuf caméras"  the running bridge answers a sentence as if heard (nothing is spoken)
///   AlexaBridge alert "texte"             an alert through the running bridge (quiet hours and 30 s gap apply)
///   AlexaBridge get PresenceBar           any app's AppLink state, as JSON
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
        case "history":  // the Echo's entries of the last hour, oldest first (key = Amazon's record key)
            for r in try await Amazon(cfg).history().filter({ $0.device == cfg.device }).reversed() {
                print("\(DateFormatter.localizedString(from: r.time, dateStyle: .none, timeStyle: .medium))  "
                      + "\(r.key.split(separator: "#").dropFirst().first ?? "")  \(r.transcript ?? "(no transcript: our speech or wake word)")"
                      + (r.kind.isEmpty ? "" : "   [\(r.kind)]") + (r.alexaSaid.map { "\n          Alexa: \($0)" } ?? ""))
            }
        case "devices":
            for d in try await Amazon(cfg).devices() { print(d) }
        case "ask":   // through the running bridge, exactly as a heard sentence, but nothing is spoken
            let r = await AppLink.perform("AlexaBridge", "ask", ["text": arg], timeout: 20)
            guard let j = r.body else { throw BridgeError("AlexaBridge: \(r.error ?? "?")") }
            print((j["app"] as? String).map { "-> \($0): \(j["answer"] as? String ?? "")" } ?? "not for us (no keyword matched)")
        case "alert":  // as an app would: the running bridge applies quiet hours and the 30 s gap
            let r = await AppLink.perform("AlexaBridge", "say", ["text": arg, "alert": true])
            print(r.body != nil ? "alert sent to AlexaBridge" : "AlexaBridge: \(r.error ?? "?"): nothing spoken")
        case "get":    // any app's AppLink state, as JSON
            let r = await AppLink.get(arg)
            guard let j = r.body else { throw BridgeError("\(arg): \(r.error ?? "?")") }
            let d = try JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: d, as: UTF8.self))
        default:
            throw BridgeError("unknown command \(cmd): use say, heard, history, devices, ask, alert or get")
        }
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
