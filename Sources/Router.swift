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
