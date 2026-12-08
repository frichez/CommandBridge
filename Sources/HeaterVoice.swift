import Foundation

/// "Alexa, température… / chauffage…" -> get / do HeaterBar. Heater commands are done at once, with no
/// confirmation (your choice, 2026-11-28); the answer says once the heater accepted.
@MainActor
final class HeaterVoice {

    /// HeaterBar's names -> what is said and heard in French. "Living room" is the salon's Nest thermostat
    /// (`living_room` in HeaterBar's state); "bedroom" and "outdoor" are read-only.
    private static let rooms: [(key: String, spoken: String, of: String, heard: [String])] = [
        ("Office", "bureau", "du bureau", ["bureau"]),
        ("Bathroom", "salle de bain", "de la salle de bain", ["salle de bain", "salle de bains", "salle d'eau"]),
        ("Living room", "salon", "du salon", ["salon", "sejour"]),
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

    /// HeaterBar's "air" event -> (start, end): "L'air de la chambre est à renouveler : CO2 1530." when high,
    /// nil and "L'air de la chambre est renouvelé : CO2 950. Vous pouvez fermer la fenêtre." when back.
    static func airAlert(_ body: [String: Any]) -> (String?, String) {
        let room = body["room"] as? String == "bedroom" ? "de la chambre" : "du salon"
        let co2 = (body["co2"] as? Int).map { " : CO2 \($0)" } ?? ""
        return (body["high"] as? Bool == true ? "L'air \(room) est à renouveler\(co2)." : nil,
                "L'air \(room) est renouvelé\(co2). Vous pouvez fermer la fenêtre.")
    }

    /// HeaterBar's "frost" event -> "Il gèle dehors : -0,4 degrés."
    static func frostAlert(_ body: [String: Any]) -> String {
        "Il gèle dehors" + ((body["temperature"] as? Double).map { " : \(Speech.degrees($0))" } ?? "") + "."
    }

    /// HeaterBar's "fire" event -> "Le feu du salon s'éteint : 21,3 degrés." when out, nil when lit.
    static func fireOutAlert(_ body: [String: Any]) -> String? {
        guard body["fire"] as? Bool == false else { return nil }
        return "Le feu du salon s'éteint" + ((body["room_temperature"] as? Double).map { " : \(Speech.degrees($0))" } ?? "") + "."
    }

    /// HeaterBar's "power" event -> "Le chauffage de la salle de bain vient d'être allumé, sur l'appareil ou dans
    /// l'app Philips : 18 degrés." Only a switch HeaterBar didn't make (its button or the Philips app): the
    /// panel's, Alexa's, the auto-off and the timers are not said.
    static func powerAlert(_ body: [String: Any]) -> String? {
        guard body["by"] as? String == "heater", let on = body["on"] as? Bool,
              let room = rooms.first(where: { $0.key == body["heater"] as? String }) else { return nil }
        let now = (body["room_temperature"] as? Double).map { " : \(Speech.degrees($0))" } ?? ""
        return "Le chauffage \(room.of) vient d'être \(on ? "allumé" : "éteint"), sur l'appareil ou dans l'app Philips\(now)."
    }

    func answer(_ text: String) async -> String {
        let has = { (w: [String]) in Speech.has(text, w) }
        let r = await AppLink.get("HeaterBar")
        guard let j = r.body else { return Speech.unreachable("HeaterBar", r.error) }
        let heaters = j["heaters"] as? [[String: Any]] ?? []
        let room = Self.rooms.first { has($0.heard) }
        let livingRoom = j["living_room"] as? [String: Any]
        let heater: [String: Any]? = room.flatMap { r in r.key == "Living room" ? livingRoom : heaters.first { $0["name"] as? String == r.key } }
        let on = has(["allum", "demarr", "mets en marche", "en route"]), off = has(["etein", "arret", "coupe", "stop"])
        let degrees = Speech.integer(in: text)
        let rangeOf = { (h: [String: Any]?) -> [Int] in
            ((h?["target_range"] ?? j["target_range"]) as? [NSNumber])?.map(\.intValue) ?? [5, 37]
        }

        guard on || off || (degrees != nil && text.contains("chauffage")) else { return temperatures(j, only: room?.key) }
        let switchable = Self.rooms.filter { r in r.key == "Living room" ? livingRoom != nil : heaters.contains { $0["name"] as? String == r.key } }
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
        // "Éteins" is HeaterBar's eco mode, "allume" ends it: what eco does (a temperature, lower by a degree,
        // switch off, how long) is HeaterBar's business, not known here. The salon's Nest is never switched off.
        if room.key == "Living room" {
            let what = on ? "chauffage du salon sur son programme" : "chauffage du salon en mode éco"
            return await run(what, "set_eco", ["heater": name, "on": !on, "by": "Alexa"])
        }
        let ecoHeld = heater?["eco_held"] as? Bool == true
        if off {
            if ecoHeld { return "Le chauffage \(room.of) est déjà en mode éco." }
            let r = await AppLink.perform("HeaterBar", "set_eco", ["heater": name, "on": true, "by": "Alexa"])
            guard let body = r.body else { return failed("chauffage \(room.of) en mode éco", r.error) }
            // A heater with no eco chosen in HeaterBar (its leaf menu) stays as it is.
            let now = (body["heaters"] as? [[String: Any]])?.first { $0["name"] as? String == name }
            guard now?["eco_held"] as? Bool == true else {
                return "Le chauffage \(room.of) n'a pas de mode éco réglé : choisissez-le dans HeaterBar."
            }
            return "C'est fait : chauffage \(room.of) en mode éco."
        }
        // "Allume": out of eco if it is in eco, else switched on.
        if ecoHeld { return await run("chauffage \(room.of) hors mode éco", "set_eco", ["heater": name, "on": false, "by": "Alexa"]) }
        if heater?["on"] as? Bool == true { return "Le chauffage \(room.of) est déjà allumé." }
        return await run("chauffage \(room.of) allumé", "set_power", ["heater": name, "on": true])
    }

    private func failed(_ what: String, _ error: String?) -> String {
        error == "not running" || error == "no answer" ? Speech.unreachable("HeaterBar", error)
            : "Le chauffage n'a pas accepté : \(what)."
    }

    private func run(_ what: String, _ action: String, _ args: [String: Any]) async -> String {
        let r = await AppLink.perform("HeaterBar", action, args)
        if r.body != nil { return "C'est fait : \(what)." }
        return failed(what, r.error)
    }

    /// ", humidité 51 pour cent, CO2 757, air bon" from a room's "humidity" and "co2" (Netatmo, ppm), when known.
    /// Under 1000 ppm good, under 1500 average, above that the room needs airing.
    static func air(_ room: [String: Any]) -> String {
        var say = ""
        if let h = room["humidity"] as? Double { say += ", humidité \(Int(h.rounded())) pour cent" }
        if let co2 = room["co2"] as? Int { say += ", CO2 \(co2), air \(airWord(co2))" }
        return say
    }
    static func airWord(_ co2: Int) -> String { co2 < 1000 ? "bon" : co2 < 1500 ? "moyen" : "mauvais, à aérer" }

    /// For the global status: "Températures : salon 20,5, bureau 18, salle de bain 19, chambre 17,
    /// dehors 3 degrés. Chauffage allumé : salon, il chauffe."
    func brief() async -> String {
        let r = await AppLink.get("HeaterBar")
        guard let j = r.body else { return Speech.unreachable("HeaterBar", r.error) }
        var temps: [String] = [], on: [String] = [], heating: [String] = []
        for room in Self.rooms {
            let h: [String: Any]? = switch room.key {
            case "Living room": j["living_room"] as? [String: Any]
            case "bedroom", "outdoor": j[room.key] as? [String: Any]
            default: (j["heaters"] as? [[String: Any]])?.first { $0["name"] as? String == room.key }
            }
            guard let h, let t = (h["room_temperature"] ?? h["temperature"]) as? Double else { continue }
            temps.append("\(room.spoken) \(Speech.number(t))")
            if h["on"] as? Bool == true && h["stale"] as? Bool != true {
                on.append(room.spoken)
                if h["heating"] as? Bool == true { heating.append(room.spoken) }
            }
        }
        guard !temps.isEmpty else { return "HeaterBar n'a pas encore de mesure." }
        let stale = Self.rooms.filter { r in
            ((r.key == "Living room" ? j["living_room"] : j[r.key]) as? [String: Any])?["co2"] as? Int ?? 0 >= 1500 }
        var say = "Températures : \(temps.joined(separator: ", ")) degrés."
        if on.isEmpty { say += " Tous les chauffages sont éteints." }
        else {
            say += " Chauffage allumé : \(Speech.list(on))"
            if !heating.isEmpty { say += ", \(heating.count == 1 && on.count == 1 ? "il chauffe" : "chauffe en ce moment : " + Speech.list(heating))" }
            say += "."
        }
        if !stale.isEmpty { say += " Air à renouveler : \(Speech.list(stale.map(\.spoken)))." }
        return say
    }

    /// "Bureau 16,8 degrés, chauffage éteint. … Salon 20,7 degrés, consigne 20. … Dehors -0,8 degrés."
    private func temperatures(_ j: [String: Any], only: String?) -> String {
        var parts: [String] = []
        for r in Self.rooms where only == nil || only == r.key {
            let label = Speech.capitalized(r.spoken)
            switch r.key {
            case "Living room":
                guard let n = j["living_room"] as? [String: Any], let t = n["room_temperature"] as? Double else { continue }
                let state = n["on"] as? Bool == true
                    ? (n["target"] as? Double).map { ", consigne \(Speech.number($0))" } ?? "" : ", éteint"
                parts.append("\(label) \(Speech.degrees(t))\(state)" + (n["heating"] as? Bool == true ? ", il chauffe" : "") + Self.air(n))
            case "bedroom", "outdoor":
                guard let t = (j[r.key] as? [String: Any])?["temperature"] as? Double else { continue }
                parts.append("\(label) \(Speech.degrees(t))" + (r.key == "bedroom" ? Self.air(j[r.key] as? [String: Any] ?? [:]) : ""))
            default:
                guard let h = (j["heaters"] as? [[String: Any]])?.first(where: { $0["name"] as? String == r.key }) else { continue }
                let t = (h["room_temperature"] as? Double).map(Speech.degrees) ?? "température inconnue"
                let state = h["stale"] as? Bool == true || !(h["on"] is Bool) ? "injoignable"
                    : h["on"] as! Bool ? "allumé" + ((h["target"] as? Int).map { ", consigne \($0)" } ?? "")
                        + (h["heating"] as? Bool == true ? ", il chauffe" : "")
                    : "éteint"
                parts.append("\(label) \(t), chauffage \(state)" + Self.air(h))
            }
        }
        if parts.isEmpty { return only == nil ? "HeaterBar n'a pas encore de mesure." : "Je n'ai pas de mesure pour cette pièce." }
        return parts.joined(separator: ". ") + "."
    }
}
