import Foundation

/// The Telegram chat of CameraBar's alert bot, as a remote for the apps (commands in TelegramCommands.swift).
/// The bot token and chat id are CameraBar's: `telegram_token` / `telegram_chat` in
/// ~/Projects/home-cameras/notify/notify.json (CameraBar still sends its alerts itself).
/// CommandBridge long-polls Telegram (getUpdates): outgoing only, nothing to open on the router. Telegram allows one
/// reader per bot, so nothing else may poll this bot while CommandBridge runs. Only the chat in `telegram_chat` is
/// answered; other chats are ignored, and so are commands older than 2 minutes (sent while CommandBridge wasn't
/// running). The URLs hold the bot token: never log them.
final class TelegramBot: @unchecked Sendable {
    enum Reply: Sendable { case text(String), photo(Data, caption: String) }
    typealias Handler = @MainActor (_ command: String, _ args: [String]) async -> Reply

    static let notifyFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Projects/home-cameras/notify/notify.json")

    private let token: String, chat: String
    private let handler: Handler
    private let session: URLSession
    private let sendQueue = DispatchQueue(label: "telegram.send")
    private let menu: [(String, String)]
    private var offset: Int64 = 0
    private let lock = NSLock()
    private var lastError: String?

    /// nil when notify.json has no Telegram bot.
    init?(menu: [(String, String)], handler: @escaping Handler) {
        guard let d = try? Data(contentsOf: Self.notifyFile),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let text = { (k: String) -> String? in
            if let n = j[k] as? NSNumber { return n.stringValue }  // a chat id may be written as a number
            return (j[k] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let token = text("telegram_token"), let chat = text("telegram_chat") else { return nil }
        self.token = token; self.chat = chat; self.menu = menu; self.handler = handler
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
            guard let r = call("getUpdates", ["offset": offset, "timeout": 50, "allowed_updates": ["message"]],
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
                handle(u["message"] as? [String: Any])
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

    // MARK: Bot API

    func send(_ reply: Reply) {
        sendQueue.async { [self] in
            switch reply {
            case .text(let t): _ = call("sendMessage", ["chat_id": chat, "text": t])
            case .photo(let jpeg, let caption): _ = sendPhoto(jpeg, caption: caption)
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

    private func sendPhoto(_ jpeg: Data, caption: String) -> [String: Any]? {
        let boundary = "alexabridge-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("chat_id", chat)
        field("caption", caption)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"cameras.jpg\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(jpeg)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        var req = URLRequest(url: URL(string: "https://api.telegram.org/bot\(token)/sendPhoto")!, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        return perform(req, "sendPhoto")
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
