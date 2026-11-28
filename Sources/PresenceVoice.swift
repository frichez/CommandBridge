import Foundation

/// "Alexa, qui est à la maison ?" -> get PresenceBar. Read-only: it reports the last check, it never starts one.
/// Names are said as `spoken_names` in config.json has them (e.g. a short name -> the full one), else as PresenceBar has them.
@MainActor
struct PresenceVoice {
    let names: [String: String]

    /// PresenceBar's "change" events from one check -> "Bienvenue Alice et Bob. Au revoir Charlie.", or nil.
    /// Every change is said, as soon as PresenceBar sees it (its checks are every 5 minutes).
    func greeting(_ changes: [[String: Any]]) -> String? {
        let who = { (event: String) in changes.filter { $0["event"] as? String == event }
            .compactMap { $0["who"] as? String }.map { names[$0] ?? $0 } }
        var parts: [String] = []
        if !who("home").isEmpty { parts.append("Bienvenue \(Speech.list(who("home"))).") }
        if !who("away").isEmpty { parts.append("Au revoir \(Speech.list(who("away"))).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    func answer(_ text: String) async -> String {
        let r = await AppLink.get("PresenceBar")
        guard let j = r.body else { return Speech.unreachable("PresenceBar", r.error) }
        let people = j["people"] as? [[String: Any]] ?? []
        guard !people.isEmpty else { return "PresenceBar n'a pas encore de résultat." }
        let name = { (p: [String: Any]) in let who = p["who"] as? String ?? "?"; return names[who] ?? who }
        let home = people.filter { $0["home"] as? Bool == true }.map(name)
        let away = people.filter { $0["home"] as? Bool != true }
        var say: String
        if home.isEmpty { say = "Personne n'est à la maison." }
        else if away.isEmpty { say = "Tout le monde est à la maison : \(Speech.list(home))." }
        else {
            say = "À la maison : \(Speech.list(home)). Absent\(away.count > 1 ? "s" : "") : " + Speech.list(away.map { p in
                (p["since"] as? Double).map { "\(name(p)) depuis \(Speech.time(Date(timeIntervalSince1970: $0)))" } ?? name(p)
            }) + "."
        }
        if let checked = j["checked_at"] as? Double, Date().timeIntervalSince1970 - checked > 15 * 60 {
            say += " Dernière vérification à \(Speech.time(Date(timeIntervalSince1970: checked)))."
        }
        if j["paused"] as? Bool == true { say += " PresenceBar est en pause." }
        return say
    }
}
