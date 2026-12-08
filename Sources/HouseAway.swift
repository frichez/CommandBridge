import Foundation

/// Switches the salon Nest's eco on when PresenceBar says nobody is home, and off when someone is back
/// (`do HeaterBar set_eco {"heater": "Living room", "on"}`): HeaterBar asks no app who is home. After each batch of
/// PresenceBar's "change" events, one read of PresenceBar says whether anyone is home now; eco is sent only when that
/// changes (also across restarts), so a target set by hand for a guest without a phone isn't undone.
@MainActor
enum HouseAway {
    /// A PresenceBar result older than this is not acted on (its router reads stuck, or it is paused).
    private static let maxAge: TimeInterval = 25 * 60
    private static let sentKey = "ecoSentNobodyHome"

    static func update(_ why: String) async {
        let r = await AppLink.get("PresenceBar", timeout: 10)
        guard let j = r.body, let people = j["people"] as? [[String: Any]], !people.isEmpty else {
            return Log.write("eco for HeaterBar (\(why)): PresenceBar has no result (\(r.error ?? "empty")), nothing sent")
        }
        guard j["router_ok"] as? Bool != false else {
            return Log.write("eco for HeaterBar (\(why)): PresenceBar can't read the router, nothing sent")
        }
        if let checked = j["checked_at"] as? Double, Date().timeIntervalSince1970 - checked > maxAge {
            return Log.write("eco for HeaterBar (\(why)): PresenceBar's result is \(Int((Date().timeIntervalSince1970 - checked) / 60)) min old, nothing sent")
        }
        let nobody = !people.contains { $0["home"] as? Bool == true }
        let defaults = UserDefaults.standard
        if defaults.object(forKey: sentKey) != nil, defaults.bool(forKey: sentKey) == nobody { return }
        let reply = await AppLink.perform("HeaterBar", "set_eco", ["heater": "Living room", "on": nobody, "by": "CommandBridge"])
        Log.write("eco for HeaterBar (\(why)): " + (nobody ? "nobody home, eco on" : "someone home, eco off") + " -> "
                  + (reply.body?["done"] as? String ?? reply.error ?? "?"))
        // Remembered once HeaterBar has it, so a HeaterBar not running gets it at the next change or launch.
        if reply.body != nil { defaults.set(nobody, forKey: sentKey) }
    }
}
