import Foundation

/// French helpers shared by the voice files (PresenceVoice, CameraVoice, HeaterVoice).
enum Speech {
    /// Whether the heard sentence (lower case, no accents) has one of the words. A single word matches the start
    /// of a heard word ("allum" -> "allume"); several words match as they are.
    static func has(_ text: String, _ words: [String]) -> Bool {
        let heard = text.split(separator: " ")
        return words.contains { w in w.contains(" ") ? text.contains(w) : heard.contains { $0.hasPrefix(w) } }
    }

    /// "A", "A et B", "A, B et C".
    static func list(_ items: [String]) -> String {
        items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " et " + items.last!
    }

    /// 20.0 -> "20", 20.46 -> "20,5".
    static func number(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? "\(Int(r))" : String(format: "%.1f", r).replacingOccurrences(of: ".", with: ",")
    }
    static func degrees(_ v: Double) -> String { "\(number(v)) degrés" }

    /// "9 heures 05", "hier à 21 heures 30" or "le 26 à 8 heures".
    static func time(_ d: Date) -> String {
        let cal = Calendar.current, c = cal.dateComponents([.day, .hour, .minute], from: d)
        let hm = "\(c.hour!) heures" + (c.minute! == 0 ? "" : String(format: " %02d", c.minute!))
        if cal.isDateInToday(d) { return hm }
        if cal.isDateInYesterday(d) { return "hier à \(hm)" }
        return "le \(c.day!) à \(hm)"
    }

    static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// What the Echo says when an app can't be asked.
    static func unreachable(_ app: String, _ error: String?) -> String {
        error == "not running" ? "\(app) n'est pas lancé." : "\(app) ne répond pas."
    }

    /// "20", "a 20 degres" or "vingt et un" -> 20 / 21.
    static func integer(in text: String) -> Int? {
        if let r = text.range(of: #"\b\d{1,2}\b"#, options: .regularExpression) { return Int(text[r]) }
        let units = ["un": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7, "huit": 8, "neuf": 9]
        let teens = ["dix": 10, "onze": 11, "douze": 12, "treize": 13, "quatorze": 14, "quinze": 15, "seize": 16,
                     "dix sept": 17, "dix huit": 18, "dix neuf": 19]
        let w = " " + text + " "
        for (word, v) in teens.sorted(by: { $0.key.count > $1.key.count }) where w.contains(" \(word) ") { return v }
        for (tens, base) in [("trente", 30), ("vingt", 20)] where w.contains(" \(tens)") {
            for (u, n) in units where w.contains(" \(tens) et \(u) ") || w.contains(" \(tens) \(u) ") { return base + n }
            return base
        }
        for (u, n) in units where n >= 5 && w.contains(" \(u) degre") { return n }
        return nil
    }
}
