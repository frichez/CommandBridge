import Foundation

/// ~/.config/home-alexa/config.json (chmod 600). Holds the Amazon refresh token, so it is never logged.
struct Config {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/home-alexa")
    static let file = folder.appendingPathComponent("config.json")
    static let stateFile = folder.appendingPathComponent("session.json")  // cookies, customer id, device ids

    struct Route { let app: String; let keywords: [String] }

    var refreshToken: String
    var amazon = "amazon.fr"          // amazon.com.be has no Alexa API; amazon.fr works with the same account
    var device = "Salon Echo"
    var locale = "fr-FR"
    var quietFrom = 22 * 60, quietTo = 7 * 60   // minutes after midnight: no unsolicited alerts
    var pollSeconds = 10.0
    var alertGapSeconds = 30.0
    var routes: [Route] = []
    var spokenNames: [String: String] = [:]   // how Alexa says a name from PresenceBar (e.g. a short name -> the full one)

    static func load() throws -> Config {
        guard let data = try? Data(contentsOf: file),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BridgeError("cannot read \(file.path)")
        }
        guard let token = j["refresh_token"] as? String, token.hasPrefix("Atnr|") else {
            throw BridgeError("no refresh_token in \(file.path)")
        }
        var c = Config(refreshToken: token)
        if let s = j["amazon"] as? String { c.amazon = s }
        if let s = j["device"] as? String { c.device = s }
        if let s = j["locale"] as? String { c.locale = s }
        if let q = j["quiet_hours"] as? String {  // "22:00-07:00"
            let parts = q.split(separator: "-").map { $0.split(separator: ":").compactMap { Int($0) } }
            if parts.count == 2, parts.allSatisfy({ $0.count == 2 }) {
                c.quietFrom = parts[0][0] * 60 + parts[0][1]; c.quietTo = parts[1][0] * 60 + parts[1][1]
            }
        }
        if let n = j["poll_seconds"] as? Double, n >= 5 { c.pollSeconds = n }
        if let n = j["alert_gap_seconds"] as? Double, n >= 0 { c.alertGapSeconds = n }
        c.spokenNames = j["spoken_names"] as? [String: String] ?? [:]
        for r in j["routes"] as? [[String: Any]] ?? [] {
            if let app = r["app"] as? String, let k = r["keywords"] as? [String] {
                c.routes.append(Route(app: app, keywords: k.map(fold)))
            }
        }
        return c
    }

    func isQuiet(_ date: Date = Date()) -> Bool {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        let m = comps.hour! * 60 + comps.minute!
        return quietFrom <= quietTo ? (m >= quietFrom && m < quietTo) : (m >= quietFrom || m < quietTo)
    }
    var quietText: String { String(format: "%02d:%02d-%02d:%02d", quietFrom / 60, quietFrom % 60, quietTo / 60, quietTo % 60) }
}

/// Lower case, no accents, single spaces: "Quoi de neuf, Caméras ?" -> "quoi de neuf cameras".
func fold(_ s: String) -> String {
    let f = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
    let cleaned = f.map { $0.isLetter || $0.isNumber || $0 == "'" ? $0 : " " }
    return String(cleaned).split(separator: " ").joined(separator: " ")
}

struct BridgeError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

/// ~/Library/Logs/CommandBridge.log (also printed). Never put the token or cookies in here.
enum Log {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CommandBridge.log")
    private static let time: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
    }()
    static var toFile = true

    static func write(_ text: String) {
        let line = "\(time.string(from: Date()))  \(text)\n"
        if toFile {
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        }
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }
}
