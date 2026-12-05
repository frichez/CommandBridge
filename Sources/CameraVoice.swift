import Foundation

/// "Alexa, quoi de neuf caméras / caméras en pause / caméras reprise" -> get / do CameraBar,
/// and the spoken alert for CameraBar's "incident" event.
@MainActor
struct CameraVoice {
    /// Camera 1 salon, 2 jardin/piscine, 3 terrasse, 4 allée.
    static func place(_ cam: Int) -> String {
        [1: "dans le salon", 2: "au jardin", 3: "sur la terrasse", 4: "dans l'allée"][cam] ?? "caméra \(cam)"
    }

    /// "du salon", "du jardin", "de la terrasse", "de l'allée" (for "Caméra du salon en pause").
    static func room(_ cam: Int) -> String {
        [1: "du salon", 2: "du jardin", 3: "de la terrasse", 4: "de l'allée"][cam] ?? "\(cam)"
    }

    private static let order = ["person", "vehicle", "cat", "dog"]
    private static let noun = ["person": "personne", "vehicle": "véhicule", "cat": "chat", "dog": "chien"]

    func answer(_ text: String) async -> String {
        if Speech.has(text, ["quoi de neuf", "du nouveau", "resume", "incident"]) {
            let r = await AppLink.get("CameraBar")
            guard let j = r.body else { return Speech.unreachable("CameraBar", r.error) }
            return Self.summary(j["incidents_today"] as? [[String: Any]] ?? [])
        }
        if Speech.has(text, ["pause", "arrete", "stop", "coupe"]) {
            let r = await AppLink.perform("CameraBar", "pause")
            return r.body != nil ? "Caméras en pause." : Speech.unreachable("CameraBar", r.error)
        }
        if Speech.has(text, ["reprise", "reprend", "relance", "active", "surveille", "remets"]) {
            let r = await AppLink.perform("CameraBar", "resume")
            return r.body != nil ? "Caméras relancées." : Speech.unreachable("CameraBar", r.error)
        }
        return "Pour les caméras, dites : quoi de neuf, en pause, ou reprise."
    }

    /// "2 incidents aujourd'hui. Dernier à 08 heures 57 : personne dans le salon." (real ones only)
    static func summary(_ incidents: [[String: Any]]) -> String {
        let real = incidents.filter { $0["real"] as? Bool == true }   // oldest first
        guard let last = real.last else { return "Aucun incident aujourd'hui." }
        let t = (last["start"] as? String)?.split(separator: "T").last.map(String.init) ?? ""
        let found = last["recognised"] as? [String] ?? []
        let what = order.filter { k in found.contains { $0.hasPrefix(k) } }.map { noun[$0]! }
        return "\(real.count) incident\(real.count > 1 ? "s" : "") aujourd'hui. Dernier à \(t.prefix(2)) heures \(t.dropFirst(3).prefix(2)) : "
            + "\(what.isEmpty ? "mouvement" : what.joined(separator: " et ")) \(place(last["camera"] as? Int ?? 0))."
    }

    /// CameraBar's "picture" event when lost -> "Les caméras n'ont plus d'image depuis 2 minutes."
    static func pictureLost(_ body: [String: Any]) -> String {
        if body["why"] as? String == "no_picture" { return "Les caméras n'ont plus d'image : le boîtier des caméras est éteint." }
        let minutes = max(1, (body["seconds"] as? Int ?? 120) / 60)
        return "Les caméras n'ont plus d'image depuis \(minutes) minute\(minutes > 1 ? "s" : "")."
    }

    /// CameraBar's "incident" event -> "Personne détectée dans l'allée.", or nil when not to be said
    /// (iPhone alerts switched off in CameraBar, or nothing worth saying).
    static func alert(_ body: [String: Any]) -> String? {
        guard body["alerts_on"] as? Bool != false, let found = body["found"] as? [String],
              let first = order.first(where: found.contains) else { return nil }
        let word = ["person": "Personne détectée", "vehicle": "Véhicule détecté", "cat": "Chat détecté", "dog": "Chien détecté"][first]!
        return "\(word) \(place(body["camera"] as? Int ?? 0))."
    }
}
