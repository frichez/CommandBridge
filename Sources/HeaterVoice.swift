import Foundation

/// "Alexa, température… / chauffage…" -> get / do HeaterBar. Temperatures are read-only. A heater command is
/// repeated back first and only sent after "Alexa, chauffage oui" within a minute: it switches a real device.
@MainActor
final class HeaterVoice {
    private var pending: (what: String, expires: Date, action: String, args: [String: Any])?

    /// HeaterBar's names -> what is said and heard in French. "nest" is the salon's Nest thermostat (HeaterBar's
    /// "Living room"); "bedroom" and "outdoor" are read-only.
    private static let rooms: [(key: String, spoken: String, of: String, heard: [String])] = [
        ("Office", "bureau", "du bureau", ["bureau"]),
        ("Bathroom", "salle de bain", "de la salle de bain", ["salle de bain", "salle de bains", "salle d'eau"]),
        ("nest", "salon", "du salon", ["salon", "sejour", "living"]),
        ("bedroom", "chambre", "de la chambre", ["chambre"]),
        ("outdoor", "dehors", "dehors", ["dehors", "exterieur"]),
    ]

    func answer(_ text: String) async -> String {
        let has = { (w: [String]) in Speech.has(text, w) }
        if let p = pending, Date() > p.expires { pending = nil }
        if has(["oui", "confirm", "d'accord", "vas y", "ok"]) {
            guard let p = pending else { return "Il n'y a rien à confirmer." }
            pending = nil
            let r = await AppLink.perform("HeaterBar", p.action, p.args)
            if r.body != nil { return "C'est fait : \(p.what)." }
            return r.error == "not running" || r.error == "no answer" ? Speech.unreachable("HeaterBar", r.error)
                : "Le chauffage n'a pas accepté : \(p.what)."
        }
        if has(["non", "annule", "laisse"]), pending != nil { pending = nil; return "Annulé, je ne change rien." }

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
            return ask("chauffage \(room.of) à \(t) degrés", "set_target", ["heater": name, "target": t])
        }
        return ask("chauffage \(room.of) \(on ? "allumé" : "éteint")", "set_power", ["heater": name, "on": on])
    }

    private func ask(_ what: String, _ action: String, _ args: [String: Any]) -> String {
        pending = (what, Date().addingTimeInterval(60), action, args)
        return "\(Speech.capitalized(what)) ? Pour confirmer, dites : Alexa, chauffage oui."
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
