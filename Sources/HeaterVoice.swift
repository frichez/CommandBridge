import Foundation

/// "Alexa, température… / chauffage…" -> get / do HeaterBar. Heater commands are done at once, with no
/// confirmation (your choice, 2026-11-28); the answer says once the heater accepted.
@MainActor
final class HeaterVoice {

    /// HeaterBar's names -> what is said and heard in French. "nest" is the salon's Nest thermostat (HeaterBar's
    /// "Living room"); "bedroom" and "outdoor" are read-only.
    private static let rooms: [(key: String, spoken: String, of: String, heard: [String])] = [
        ("Office", "bureau", "du bureau", ["bureau"]),
        ("Bathroom", "salle de bain", "de la salle de bain", ["salle de bain", "salle de bains", "salle d'eau"]),
        ("nest", "salon", "du salon", ["salon", "sejour"]),
        ("bedroom", "chambre", "de la chambre", ["chambre"]),
        ("outdoor", "dehors", "dehors", ["dehors", "exterieur"]),
    ]

    /// HeaterBar's "heating" event -> "Le chauffage du salon démarre : 18,6 degrés, consigne 19.", only when the
    /// salon's Nest starts heating (a stop is not said).
    static func heatingAlert(_ body: [String: Any]) -> String? {
        guard body["heating"] as? Bool == true, body["heater"] as? String == "Living room" else { return nil }
        let now = (body["room_temperature"] as? Double).map { " : \(Speech.degrees($0))" } ?? ""
        let target = (body["target"] as? Double).map { ", consigne \(Speech.number($0))" } ?? ""
        return "Le chauffage du salon démarre\(now)\(target)."
    }

    func answer(_ text: String) async -> String {
        let has = { (w: [String]) in Speech.has(text, w) }
        let r = await AppLink.get("HeaterBar")
        guard let j = r.body else { return Speech.unreachable("HeaterBar", r.error) }
        let heaters = j["heaters"] as? [[String: Any]] ?? []
        let room = Self.rooms.first { has($0.heard) }
        let nest = j["nest"] as? [String: Any]
        let heater: [String: Any]? = room.flatMap { r in r.key == "nest" ? nest : heaters.first { $0["name"] as? String == r.key } }
        let on = has(["allum", "demarr", "mets en marche", "en route"]), off = has(["etein", "arret", "coupe", "stop"])
        let degrees = Speech.integer(in: text)
        let rangeOf = { (h: [String: Any]?) -> [Int] in
            ((h?["target_range"] ?? j["target_range"]) as? [NSNumber])?.map(\.intValue) ?? [5, 37]
        }

        guard on || off || (degrees != nil && text.contains("chauffage")) else { return temperatures(j, only: room?.key) }
        let switchable = Self.rooms.filter { r in r.key == "nest" ? nest != nil : heaters.contains { $0["name"] as? String == r.key } }
        if room != nil && heater == nil {
            return "Je ne commande que " + Speech.list(switchable.map { "le chauffage \($0.of)" }) + "."
        }
        guard let room, let name = heater?["name"] as? String else {
            return "Pour quel chauffage ? Dites par exemple : chauffage \(switchable.first?.spoken ?? "bureau") allumé."
        }
        if let t = degrees, !on, !off {
            let range = rangeOf(heater)
            guard range.count == 2, (range[0]...range[1]).contains(t) else {
                return "La consigne doit être entre \(range.first ?? 5) et \(range.last ?? 37) degrés."
            }
            return await run("chauffage \(room.of) à \(t) degrés", "set_target", ["heater": name, "target": t])
        }
        let what = "chauffage \(room.of) \(on ? "allumé" : "éteint")", args: [String: Any] = ["heater": name, "on": on]
        return await run(what, "set_power", args)
    }

    private func run(_ what: String, _ action: String, _ args: [String: Any]) async -> String {
        let r = await AppLink.perform("HeaterBar", action, args)
        if r.body != nil { return "C'est fait : \(what)." }
        return r.error == "not running" || r.error == "no answer" ? Speech.unreachable("HeaterBar", r.error)
            : "Le chauffage n'a pas accepté : \(what)."
    }

    /// "Bureau 16,8 degrés, chauffage éteint. … Salon 20,7 degrés, consigne 20. … Dehors -0,8 degrés."
    private func temperatures(_ j: [String: Any], only: String?) -> String {
        var parts: [String] = []
        for r in Self.rooms where only == nil || only == r.key {
            let label = Speech.capitalized(r.spoken)
            switch r.key {
            case "nest":
                guard let n = j["nest"] as? [String: Any], let t = n["room_temperature"] as? Double else { continue }
                let state = n["on"] as? Bool == true
                    ? (n["target"] as? Double).map { ", consigne \(Speech.number($0))" } ?? "" : ", éteint"
                parts.append("\(label) \(Speech.degrees(t))\(state)" + (n["heating"] as? Bool == true ? ", il chauffe" : ""))
            case "bedroom", "outdoor":
                guard let t = (j[r.key] as? [String: Any])?["temperature"] as? Double else { continue }
                parts.append("\(label) \(Speech.degrees(t))")
            default:
                guard let h = (j["heaters"] as? [[String: Any]])?.first(where: { $0["name"] as? String == r.key }) else { continue }
                let t = (h["room_temperature"] as? Double).map(Speech.degrees) ?? "température inconnue"
                let state = h["stale"] as? Bool == true || !(h["on"] is Bool) ? "injoignable"
                    : h["on"] as! Bool ? "allumé" + ((h["target"] as? Int).map { ", consigne \($0)" } ?? "")
                        + (h["heating"] as? Bool == true ? ", il chauffe" : "")
                    : "éteint"
                parts.append("\(label) \(t), chauffage \(state)")
            }
        }
        if parts.isEmpty { return only == nil ? "HeaterBar n'a pas encore de mesure." : "Je n'ai pas de mesure pour cette pièce." }
        return parts.joined(separator: ". ") + "."
    }
}
