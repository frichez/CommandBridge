import Foundation

/// Picks the app for a heard sentence: the keyword that comes first in the sentence wins
/// ("quoi de neuf caméras" -> CameraBar, "température du salon" -> HeaterBar). Nothing matched = not for us.
struct Router {
    let routes: [Config.Route]

    func app(for folded: String) -> String? {
        var best: (app: String, at: String.Index)?
        for r in routes {
            for k in r.keywords {
                if let at = folded.range(of: k)?.lowerBound, best == nil || at < best!.at { best = (r.app, at) }
            }
        }
        return best?.app
    }
}

/// The three distributed-notification names shared with AlexaLink.swift in each app.
enum Link {
    static let say = Notification.Name("be.home.alexa.say")          // app -> bridge: {app, text}
    static let command = Notification.Name("be.home.alexa.command")  // bridge -> app (object = app name): {id, text, heard}
    static let reply = Notification.Name("be.home.alexa.reply")      // app -> bridge: {app, id, text}

    static func post(_ name: Notification.Name, object: String, _ info: [String: String]) {
        DistributedNotificationCenter.default().postNotificationName(name, object: object, userInfo: info, deliverImmediately: true)
    }
}
