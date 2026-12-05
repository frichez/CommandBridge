import Foundation

/// The Telegram bot: CameraBar's photo alerts (sendAlert, asked through AppLink) and the chat's commands for the
/// apps (TelegramCommands.swift). Bot token and chat id: `telegram_token` / `telegram_chat` in
/// ~/.config/home-alexa/telegram.json (chmod 600; until 29/11 in CameraBar's notify/notify.json).
/// CommandBridge long-polls Telegram (getUpdates): outgoing only, nothing to open on the router. Telegram allows one
/// reader per bot, so nothing else may poll this bot while CommandBridge runs. Only the chat in `telegram_chat` is
/// answered; other chats are ignored, and so are commands older than 2 minutes (sent while CommandBridge wasn't
/// running). The URLs hold the bot token: never log them.
/// Each alert has two buttons (inline keyboard): **Video** and **False alarm**; a tap comes as a callback_query
/// whose data is "v:", "f:" (mark) or "u:" (undo) + the incident id (TelegramCommands.button).
final class TelegramBot: @unchecked Sendable {
    enum Reply: Sendable { case text(String), photo(Data, caption: String), video(Data, caption: String) }
    typealias Handler = @MainActor (_ command: String, _ args: [String]) async -> Reply
    /// A tap on an alert's button: what to answer (`answer` stops the button's spinner, with a short notice or not)
    struct Tap: Sendable { let query: String, message: Int, bot: TelegramBot }
    typealias ButtonHandler = @MainActor (_ kind: String, _ incident: String, _ tap: Tap) async -> Void

    static let settingsFile = Config.folder.appendingPathComponent("telegram.json")

    private let token: String, chat: String
    private let handler: Handler
    private let buttons: ButtonHandler
    private let session: URLSession
    private let sendQueue = DispatchQueue(label: "telegram.send")
    private let menu: [(String, String)]
    private var offset: Int64 = 0
    private let lock = NSLock()
    private var lastError: String?

    /// nil when telegram.json has no bot.
    init?(menu: [(String, String)], handler: @escaping Handler, buttons: @escaping ButtonHandler) {
        guard let d = try? Data(contentsOf: Self.settingsFile),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let text = { (k: String) -> String? in
            if let n = j[k] as? NSNumber { return n.stringValue }  // a chat id may be written as a number
            return (j[k] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let token = text("telegram_token"), let chat = text("telegram_chat") else { return nil }
        self.token = token; self.chat = chat; self.menu = menu; self.handler = handler; self.buttons = buttons
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 70
        session = URLSession(configuration: c)
    }

    func start() {
        Thread.detachNewThread { [self] in loop() }
    }

    private func loop() {
        _ = call("setMyCommands", ["commands": menu.map { ["command": $0.0, "description": $0.1] }])
        Log.write("Telegram commands: on (" + menu.map { "/\($0.0)" }.joined(separator: " ") + ")")
        var failures = 0
        while true {
            guard let r = call("getUpdates", ["offset": offset, "timeout": 50, "allowed_updates": ["message", "callback_query"]],
                               timeout: 65),
                  r["ok"] as? Bool == true, let updates = r["result"] as? [[String: Any]] else {
                failures += 1
                Thread.sleep(forTimeInterval: min(60, Double(failures) * 5))
                continue
            }
            if failures > 0, clearError() { Log.write("Telegram commands: working again") }
            failures = 0
            for u in updates {
                if let id = (u["update_id"] as? NSNumber)?.int64Value { offset = max(offset, id + 1) }
                if let q = u["callback_query"] as? [String: Any] { handleTap(q) } else { handle(u["message"] as? [String: Any]) }
            }
        }
    }

    private func handle(_ msg: [String: Any]?) {
        guard let msg, let from = (msg["chat"] as? [String: Any])?["id"] as? NSNumber else { return }
        guard from.stringValue == chat else { Log.write("Telegram: ignored a message from another chat"); return }
        let sent = (msg["date"] as? NSNumber)?.doubleValue ?? 0
        guard Date().timeIntervalSince1970 - sent < 120 else { return }  // sent while CommandBridge was off
        let text = (msg["text"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        var words = text.split(separator: " ").map(String.init)
        var cmd = "help"
        if let first = words.first, first.hasPrefix("/") {
            cmd = String(words.removeFirst().dropFirst()).lowercased()
            if let at = cmd.firstIndex(of: "@") { cmd = String(cmd[..<at]) }  // /photo@MyBot
        } else { words = [] }
        Log.write("Telegram: /\(([cmd] + words).joined(separator: " "))")
        let handler = handler, args = words
        Task { @MainActor in
            let reply = await handler(cmd, args)
            self.send(reply)
        }
    }

    private func handleTap(_ q: [String: Any]) {
        guard let id = q["id"] as? String else { return }
        let msg = q["message"] as? [String: Any]
        guard let from = (msg?["chat"] as? [String: Any])?["id"] as? NSNumber, from.stringValue == chat,
              let message = (msg?["message_id"] as? NSNumber)?.intValue, let data = q["data"] as? String,
              let colon = data.firstIndex(of: ":"), case let incident = String(data[data.index(after: colon)...]),
              Self.isIncidentID(incident) else {
            answer(Tap(query: id, message: 0, bot: self), nil)
            Log.write("Telegram: ignored a button from another chat or an unknown one"); return
        }
        let kind = String(data[..<colon])
        Log.write("Telegram: button \(["v": "Video", "f": "False alarm", "u": "False alarm undo"][kind] ?? kind) for \(incident)")
        let buttons = buttons, tap = Tap(query: id, message: message, bot: self)
        Task { @MainActor in await buttons(kind, incident, tap) }
    }

    /// "2026-11-30/incident_07-18-38_cam4": CameraBar's name for an incident (its folder).
    static func isIncidentID(_ s: String) -> Bool {
        s.range(of: #"^\d{4}-\d{2}-\d{2}/incident_\d{2}-\d{2}-\d{2}_cam\d$"#, options: .regularExpression) != nil
    }

    /// An alert's buttons: Video, and False alarm (or its undo once marked).
    static func keyboard(_ incident: String, falseAlarm: Bool) -> [String: Any] {
        ["inline_keyboard": [[
            ["text": "▶️ Video", "callback_data": "v:\(incident)"],
            falseAlarm ? ["text": "✅ False alarm (tap to undo)", "callback_data": "u:\(incident)"]
                       : ["text": "🚫 False alarm", "callback_data": "f:\(incident)"],
        ]]]
    }

    /// Stops a button's spinner; `text` shows briefly at the top of the chat.
    func answer(_ tap: Tap, _ text: String?) {
        sendQueue.async { [self] in
            var p: [String: Any] = ["callback_query_id": tap.query]
            if let text { p["text"] = text }
            _ = call("answerCallbackQuery", p)
        }
    }

    /// The alert's buttons after a False alarm tap.
    func setButtons(_ tap: Tap, incident: String, falseAlarm: Bool) {
        sendQueue.async { [self] in
            _ = call("editMessageReplyMarkup", ["chat_id": chat, "message_id": tap.message,
                                                "reply_markup": Self.keyboard(incident, falseAlarm: falseAlarm)])
        }
    }

    // MARK: Bot API

    /// A camera alert: the photo with the title in bold. `done` gets nil when Telegram took it, else the reason.
    func sendAlert(_ jpeg: Data, title: String, text: String, filename: String, incident: String?,
                   done: @escaping @Sendable (String?) -> Void) {
        let esc = { (s: String) in s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;") }
        sendQueue.async { [self] in
            let r = sendMedia("sendPhoto", field: "photo", jpeg, type: "image/jpeg", filename: filename,
                              caption: "<b>\(esc(title))</b>\n\(esc(text))", html: true,
                              markup: incident.map { Self.keyboard($0, falseAlarm: false) })
            done(r == nil ? "network error" : r?["ok"] as? Bool == true ? nil : (r?["description"] as? String ?? "refused"))
        }
    }

    /// `replyTo`: shown as an answer to that message (an alert, for its video).
    func send(_ reply: Reply, replyTo: Int? = nil) {
        sendQueue.async { [self] in
            var text = ["chat_id": chat] as [String: Any]
            if let replyTo { text["reply_parameters"] = ["message_id": replyTo] }
            switch reply {
            case .text(let t): text["text"] = t; _ = call("sendMessage", text)
            case .photo(let jpeg, let caption): _ = sendPhoto(jpeg, caption: caption)
            case .video(let mp4, let caption):
                if sendMedia("sendVideo", field: "video", mp4, type: "video/mp4", filename: "incident.mp4",
                             caption: caption, timeout: 180, replyTo: replyTo)?["ok"] as? Bool != true {
                    text["text"] = "The video could not be sent (\(mp4.count / 1024) KB)."
                    _ = call("sendMessage", text)
                }
            }
        }
    }

    /// POSTs JSON; the reply's JSON (Telegram answers errors in JSON too), nil on a network error.
    private func call(_ method: String, _ params: [String: Any], timeout: TimeInterval = 30) -> [String: Any]? {
        var req = URLRequest(url: URL(string: "https://api.telegram.org/bot\(token)/\(method)")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: params)
        return perform(req, method)
    }

    private func sendPhoto(_ jpeg: Data, caption: String, html: Bool = false,
                           filename: String = "cameras.jpg") -> [String: Any]? {
        sendMedia("sendPhoto", field: "photo", jpeg, type: "image/jpeg", filename: filename, caption: caption, html: html)
    }

    /// A file upload (multipart): sendPhoto with "photo", sendVideo with "video" (bots may send up to 50 MB).
    private func sendMedia(_ method: String, field file: String, _ bytes: Data, type: String, filename: String,
                           caption: String, html: Bool = false, timeout: TimeInterval = 30,
                           markup: [String: Any]? = nil, replyTo: Int? = nil) -> [String: Any]? {
        let boundary = "commandbridge-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("chat_id", chat)
        field("caption", caption)
        if html { field("parse_mode", "HTML") }
        if file == "video" { field("supports_streaming", "true") }
        if let markup, let j = try? JSONSerialization.data(withJSONObject: markup) { field("reply_markup", String(decoding: j, as: UTF8.self)) }
        if let replyTo { field("reply_parameters", "{\"message_id\":\(replyTo)}") }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(type)\r\n\r\n".data(using: .utf8)!)
        body.append(bytes)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var req = URLRequest(url: URL(string: "https://api.telegram.org/bot\(token)/\(method)")!, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return perform(req, method)
    }

    /// Runs the request; logs a failure once (not again until it changes), never the URL.
    private func perform(_ req: URLRequest, _ method: String) -> [String: Any]? {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [String: Any]?
        nonisolated(unsafe) var problem: String?
        session.dataTask(with: req) { data, _, e in
            if let e {
                problem = (e as? URLError).map { "network error \($0.code.rawValue)" } ?? "network error"
            } else if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                out = j
                if j["ok"] as? Bool != true { problem = j["description"] as? String ?? "refused" }
            } else { problem = "unreadable reply" }
            done.signal()
        }.resume()
        done.wait()
        if let problem, !(method == "getUpdates" && problem == "network error -1001") {  // -1001: poll timeout
            let text = "Telegram \(method): \(problem)"
            lock.lock(); let new = text != lastError; lastError = text; lock.unlock()
            if new { Log.write(text) }
        }
        return out
    }

    private func clearError() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let had = lastError != nil
        lastError = nil
        return had
    }
}
