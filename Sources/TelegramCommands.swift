import Foundation

/// The Telegram chat's commands (TelegramBot.swift), in English; the Echo's answers stay French in *Voice.swift.
/// Like the voice files, they only turn a command into AppLink calls and the JSON answers into text.
///   /photo [1-4]   CameraBar's live picture: all 4 cameras, or one bigger
///   /status        cameras, lamp, today's incidents, who is home, temperatures
///   /video         the video of the latest incident with a person or vehicle
///   the buttons under each alert (button): Video, and False alarm (CameraBar keeps it as an example)
///   /home          who is home (PresenceBar)
///   /heat          temperatures; /heat office on|off, /heat bathroom 22, /heat salon 20 (the Nest)
///   /lamp [on|off] the Wi-Fi lamp (through CameraBar)
///   /pause [n], /resume [n]   CameraBar's motion detection, all cameras or one
@MainActor
enum TelegramCommands {
    static let menu: [(String, String)] = [
        ("photo", "Picture of the 4 cameras (/photo 2: one camera)"),
        ("status", "Cameras, lamp, incidents, who is home, temperatures"),
        ("video", "Video of the latest incident (or tap Video under an alert)"),
        ("home", "Who is home"),
        ("heat", "Temperatures; /heat office on, /heat salon 20"),
        ("lamp", "Lamp state; /lamp on, /lamp off"),
        ("pause", "Pause all cameras (/pause 1: one camera)"),
        ("resume", "Resume the paused cameras (/resume 1: one)"),
        ("help", "The commands"),
    ]
    static var help: String {
        "Commands:\n" + menu.map { "/\($0.0) – \($0.1)" }.joined(separator: "\n")
            + "\n\nHeaters: office, bathroom, salon (the Nest)."
    }

    static func run(_ cmd: String, _ args: [String]) async -> TelegramBot.Reply {
        switch cmd {
        case "photo", "pic", "picture": return await photo(args)
        case "video", "clip": return await video(args)
        case "status": return .text(await status())
        case "cameras", "cams": return .text(await cameras())
        case "home", "who": return .text(await home())
        case "heat", "heating", "heater", "temp": return .text(await heat(args))
        case "lamp", "light": return .text(await lamp(args))
        case "pause", "resume": return .text(await pause(cmd == "pause", args))
        case "start", "help": return .text(help)
        default: return .text("Unknown command /\(cmd).\n\n" + help)
        }
    }

    // MARK: CameraBar

    private static func photo(_ args: [String]) async -> TelegramBot.Reply {
        var a: [String: Any] = [:]
        if let w = args.first {
            guard let n = Int(w) else { return .text("Use /photo, or /photo 1 to /photo 4 for one camera.") }
            a["camera"] = n
        }
        let r = await AppLink.perform("CameraBar", "photo", a)
        guard let j = r.body, let path = j["file"] as? String else { return .text(problem("CameraBar", r.error)) }
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent.hasPrefix("camerabar-photo-") else { return .text("CameraBar sent an odd file name.") }
        defer { try? FileManager.default.removeItem(at: url) }  // CameraBar's temporary picture, used once
        guard let jpeg = try? Data(contentsOf: url) else { return .text("CameraBar's picture could not be read.") }
        return .photo(jpeg, caption: j["caption"] as? String ?? "")
    }

    private static func video(_ args: [String]) async -> TelegramBot.Reply {
        guard args.isEmpty else { return .text("Use /video for the latest incident, or tap Video under an alert.") }
        return videoReply(await AppLink.perform("CameraBar", "video"))
    }

    /// A tap on an alert's button (TelegramBot.keyboard): "v" Video, "f" False alarm, "u" its undo.
    static func button(_ kind: String, _ incident: String, _ tap: TelegramBot.Tap) async {
        let bot = tap.bot
        switch kind {
        case "v":
            var r = await AppLink.perform("CameraBar", "video", ["incident": incident])
            if r.body?["still_filming"] as? Bool == true {
                bot.answer(tap, "Still filming: the video comes when the incident ends (60 s after the last motion).")
                r = await AppLink.perform("CameraBar", "video", ["incident": incident, "wait": true], timeout: 21 * 60)
            } else { bot.answer(tap, nil) }
            bot.send(videoReply(r), replyTo: tap.message)
        case "f", "u":
            let r = await AppLink.perform("CameraBar", "false_alarm", ["incident": incident, "false": kind == "f", "why": "Telegram"])
            guard let on = r.body?["false_alarm"] as? Bool else { return bot.answer(tap, problem("CameraBar", r.error)) }
            bot.answer(tap, on ? "Marked as a false alarm: CameraBar keeps it as an example." : "No longer a false alarm.")
            bot.setButtons(tap, incident: incident, falseAlarm: on)
        default: bot.answer(tap, nil)
        }
    }

    private static func videoReply(_ r: AppLink.Response) -> TelegramBot.Reply {
        guard let j = r.body, let path = j["file"] as? String else { return .text(problem("CameraBar", r.error)) }
        let url = URL(fileURLWithPath: path)
        guard url.lastPathComponent.hasPrefix("camerabar-video-") else { return .text("CameraBar sent an odd file name.") }
        defer { try? FileManager.default.removeItem(at: url) }  // CameraBar's temporary copy, used once
        guard let mp4 = try? Data(contentsOf: url) else { return .text("CameraBar's video could not be read.") }
        guard mp4.count < 49 * 1024 * 1024 else { return .text("That video is too big for Telegram (\(mp4.count / 1_048_576) MB).") }
        return .video(mp4, caption: j["caption"] as? String ?? "")
    }

    private static func cameras(_ j: [String: Any]? = nil) async -> String {
        var state = j
        if state == nil {
            let r = await AppLink.get("CameraBar")
            guard let b = r.body else { return problem("CameraBar", r.error) }
            state = b
        }
        let s = state!
        let names = s["names"] as? [String: String] ?? [:], status = s["camera_status"] as? [String: String] ?? [:]
        let name = { (c: Int) in names["\(c)"] ?? "Camera \(c)" }
        var lines = (s["cameras"] as? [Int] ?? []).map { "\($0) \(name($0)): \(status["\($0)"] ?? "?")" }
        if s["no_dazzle"] as? Bool == true { lines.append("No picture: the Dazzle is not plugged in.") }
        else if s["no_picture"] as? Bool == true { lines.append("No picture: the CS74Q is off.") }
        if let p = s["problem"] as? String { lines.append("Problem: \(p)") }
        if let now = s["motion_now"] as? [Int], !now.isEmpty { lines.append("Motion now: " + now.map(name).joined(separator: ", ")) }
        if let l = s["lamp"] as? [String: Any] {
            let state = (l["on"] as? Bool).map { $0 ? "on" : "off" } ?? (l["problem"] as? String ?? "unknown")
            lines.append("Lamp: \(state)" + (l["auto"] as? Bool == true ? " (Auto)" : ""))
        }
        lines.append("Alerts: \(s["alerts_on"] as? Bool == false ? "off" : "on")")
        let today = s["incidents_today"] as? [[String: Any]] ?? []   // oldest first
        let real = today.filter { $0["real"] as? Bool == true }
        var inc = "Today: \(real.count) incident\(real.count == 1 ? "" : "s") with a person or vehicle"
        if today.count > real.count { inc += ", \(today.count - real.count) with nothing recognised" }
        lines.append(inc)
        for i in real.suffix(5).reversed() {
            let t = (i["start"] as? String)?.split(separator: "T").last?.prefix(5) ?? "?"
            let what = (i["recognised"] as? [String] ?? []).joined(separator: " + ")
            lines.append("  \(t) \(name(i["camera"] as? Int ?? 0)): \(what)" + (i["false_alarm"] as? Bool == true ? " (false alarm)" : ""))
        }
        return lines.joined(separator: "\n")
    }

    private static func lamp(_ args: [String]) async -> String {
        var a: [String: Any] = ["why": "Telegram"]
        switch args.first.map(fold) {
        case nil: break
        case "on": a["on"] = true
        case "off": a["on"] = false
        default: return "Use /lamp, /lamp on or /lamp off."
        }
        let r = await AppLink.perform("CameraBar", "lamp", a)
        guard let j = r.body, let on = j["on"] as? Bool else { return problem("CameraBar", r.error) }
        return "Lamp: \(on ? "on" : "off")" + (j["auto"] as? Bool == true ? " (Auto: it follows camera 1)" : "")
    }

    private static func pause(_ pause: Bool, _ args: [String]) async -> String {
        let cams = args.compactMap { Int($0) }
        guard cams.count == args.count else { return "Use /\(pause ? "pause" : "resume") or /\(pause ? "pause" : "resume") 1." }
        let r = await AppLink.perform("CameraBar", pause ? "pause" : "resume", cams.isEmpty ? [:] : ["cameras": cams])
        guard let j = r.body else { return problem("CameraBar", r.error) }
        return await cameras(j)
    }

    // MARK: PresenceBar

    private static func home() async -> String {
        let r = await AppLink.get("PresenceBar")
        guard let j = r.body else { return problem("PresenceBar", r.error) }
        let people = j["people"] as? [[String: Any]] ?? []
        guard !people.isEmpty else { return "PresenceBar has no result yet." }
        let home = people.filter { $0["home"] as? Bool == true }.compactMap { $0["who"] as? String }
        let away = people.filter { $0["home"] as? Bool != true }.map { p in
            (p["who"] as? String ?? "?") + ((p["since"] as? Double).map { " since \(time($0))" } ?? "")
        }
        var lines = [home.isEmpty ? "Nobody home" : "Home: " + home.joined(separator: ", ")]
        if !away.isEmpty { lines.append("Away: " + away.joined(separator: ", ")) }
        if let checked = j["checked_at"] as? Double, Date().timeIntervalSince1970 - checked > 15 * 60 {
            lines.append("Last check at \(time(checked)).")
        }
        if j["paused"] as? Bool == true { lines.append("PresenceBar is paused.") }
        return lines.joined(separator: "\n")
    }

    // MARK: HeaterBar

    /// HeaterBar's names and what can be typed for them.
    private static let heaters: [(name: String, words: [String])] = [
        ("Office", ["office", "bureau"]),
        ("Bathroom", ["bathroom", "bath", "salle de bain", "sdb"]),
        ("Living room", ["salon", "living", "living room", "lounge"]),
    ]

    private static func heat(_ args: [String]) async -> String {
        guard !args.isEmpty else { return await temperatures() }
        let last = fold(args.last!), roomText = fold(args.dropLast().joined(separator: " "))
        let usage = "Use /heat, /heat office on|off or /heat salon 20 (heaters: office, bathroom, salon)."
        guard let heater = heaters.first(where: { $0.words.contains(roomText) }) else { return usage }
        let what: String, action: String, a: [String: Any]
        if last == "on" || last == "off", heater.name == "Living room" {
            // The salon's Nest is never switched off: off is eco (held), on is back to the program.
            (what, action, a) = (last == "off" ? "Living room eco on" : "Living room eco off (program)", "set_eco",
                                 ["heater": heater.name, "on": last == "off", "by": "Telegram"])
        } else if last == "on" || last == "off" {
            (what, action, a) = ("\(heater.name) \(last)", "set_power", ["heater": heater.name, "on": last == "on"])
        } else if let t = Double(last.replacingOccurrences(of: ",", with: ".")) {
            let target: Any = t == t.rounded() ? Int(t) : t
            (what, action, a) = ("\(heater.name) set to \(number(t)) °C", "set_target", ["heater": heater.name, "target": target])
        } else { return usage }
        let r = await AppLink.perform("HeaterBar", action, a)
        return r.body != nil ? "Done: \(what)." : problem("HeaterBar", r.error)
    }

    private static func temperatures() async -> String {
        let r = await AppLink.get("HeaterBar")
        guard let j = r.body else { return problem("HeaterBar", r.error) }
        var lines: [String] = []
        for h in j["heaters"] as? [[String: Any]] ?? [] {
            let t = (h["room_temperature"] as? Double).map(degrees) ?? "?"
            let state = h["stale"] as? Bool == true || !(h["on"] is Bool) ? "unreachable"
                : h["on"] as! Bool ? "on" + ((h["target"] as? Double).map { ", target \(number($0))" } ?? "")
                    + (h["heating"] as? Bool == true ? ", heating" : "")
                : "off"
            lines.append("\(h["name"] as? String ?? "?"): \(t), \(state)")
        }
        if let n = j["living_room"] as? [String: Any], let t = n["room_temperature"] as? Double {
            let state = n["on"] as? Bool == true ? (n["target"] as? Double).map { "target \(number($0))" } ?? "on" : "off"
            lines.append("Living room (Nest): \(degrees(t)), \(state)" + (n["heating"] as? Bool == true ? ", heating" : "")
                         + (n["eco"] as? Bool == true ? ", eco" : ""))
        }
        if let t = (j["bedroom"] as? [String: Any])?["temperature"] as? Double { lines.append("Bedroom: \(degrees(t))") }
        if let t = (j["outdoor"] as? [String: Any])?["temperature"] as? Double { lines.append("Outdoor: \(degrees(t))") }
        return lines.isEmpty ? "HeaterBar has no readings yet." : lines.joined(separator: "\n")
    }

    // MARK: all

    private static func status() async -> String {
        [await cameras(), await home(), await temperatures()].joined(separator: "\n\n")
    }

    // MARK: helpers

    private static func problem(_ app: String, _ error: String?) -> String {
        switch error {
        case "not running": "\(app) is not running."
        case "no answer": "\(app) doesn't answer."
        default: "\(app): \(error ?? "no answer")"
        }
    }

    private static func number(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }
    private static func degrees(_ v: Double) -> String { String(format: "%.1f °C", v) }
    private static let hm: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()
    private static func time(_ t: Double) -> String { hm.string(from: Date(timeIntervalSince1970: t)) }
}
