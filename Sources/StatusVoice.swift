import Foundation

/// "Alexa, statut maison / bilan / état de la maison" -> one short answer from the three apps: who is home,
/// the cameras (watching, paused, incidents today) and the temperatures. Read-only.
@MainActor
struct StatusVoice {
    let presence: PresenceVoice
    let heater: HeaterVoice

    func answer() async -> String {
        async let home = presence.answer("")
        async let cams = cameras()
        async let temps = heater.brief()
        return [await home, await cams, await temps].joined(separator: " ")
    }

    /// "Les 4 caméras surveillent. 2 incidents aujourd'hui. Dernier à …" or
    /// "Caméra du salon en pause, quelqu'un est à la maison. Aucun incident aujourd'hui."
    private func cameras() async -> String {
        let r = await AppLink.get("CameraBar")
        guard let j = r.body else { return Speech.unreachable("CameraBar", r.error) }
        let incidents = CameraVoice.summary(j["incidents_today"] as? [[String: Any]] ?? [])
        if j["no_dazzle"] as? Bool == true { return "Caméras sans image : le Dazzle est débranché. " + incidents }
        if j["no_picture"] as? Bool == true { return "Caméras sans image : le boîtier des caméras est éteint. " + incidents }
        let status = j["camera_status"] as? [String: String] ?? [:]
        let cams = (j["cameras"] as? [Int] ?? []).sorted()
        let held = cams.filter { status["\($0)"]?.hasPrefix("held") == true }
        let paused = cams.filter { status["\($0)"]?.hasPrefix("paused") == true }
        let where_ = { (c: [Int]) in Speech.list(c.map { CameraVoice.room($0) }) }
        var parts: [String] = []
        if held.isEmpty && paused.isEmpty { parts.append("Les \(cams.count) caméras surveillent.") }
        if !held.isEmpty {
            parts.append("Caméra\(held.count > 1 ? "s" : "") \(where_(held)) en pause, quelqu'un est à la maison.")
        }
        if !paused.isEmpty { parts.append("Caméra\(paused.count > 1 ? "s" : "") \(where_(paused)) en pause.") }
        if j["problem"] is String { parts.append("Les caméras ont un problème.") }
        if j["alerts_on"] as? Bool == false { parts.append("Les alertes sont coupées.") }
        parts.append(incidents)
        return parts.joined(separator: " ")
    }
}
