import Foundation

/// The unofficial Alexa web API, ported from adn77's alexa_remote_control.sh (v0.23):
/// refresh token -> cookies (renewed daily), csrf, customer id, device ids, Alexa.Speak, voice history.
/// The token and cookies stay in memory and in session.json (chmod 600); they are never logged.
@MainActor
final class Amazon: NSObject, URLSessionTaskDelegate {
    struct Record { let key: String; let time: Date; let device: String; let transcript: String?; var alexaSaid: String? = nil; var kind = "" }

    private let cfg: Config
    private var cookies: [String: String] = [:]
    private var created = Date.distantPast
    private var customerId = "", deviceType = "", serial = ""
    private var activityCSRF: String?
    private static let lifetime: TimeInterval = 24 * 3600
    private static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) CommandBridge/1.0"
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()
    private var alexa: String { "https://alexa.\(cfg.amazon)" }

    init(_ cfg: Config) {
        self.cfg = cfg
        super.init()
        loadSession()
    }

    // MARK: public calls

    func speak(_ text: String) async throws {
        try await ensureSession()
        let payload: [String: Any] = ["deviceType": deviceType, "deviceSerialNumber": serial, "customerId": customerId,
                                      "locale": cfg.locale, "textToSpeak": text]
        let node: [String: Any] = ["@type": "com.amazon.alexa.behaviors.model.OpaquePayloadOperationNode",
                                   "type": "Alexa.Speak", "operationPayload": payload]
        let seq: [String: Any] = ["@type": "com.amazon.alexa.behaviors.model.Sequence",
                                  "startNode": ["@type": "com.amazon.alexa.behaviors.model.ParallelNode", "nodesToExecute": [node]]]
        let seqJSON = String(data: try JSONSerialization.data(withJSONObject: seq), encoding: .utf8)!
        let body = try JSONSerialization.data(withJSONObject: ["behaviorId": "PREVIEW", "sequenceJson": seqJSON, "status": "ENABLED"])
        let (code, data) = try await call("\(alexa)/api/behaviors/preview", method: "POST", body: body, renewOnAuthError: true)
        guard code == 200 else { throw BridgeError("speak: HTTP \(code) \(String(decoding: data.prefix(200), as: UTF8.self))") }
    }

    func devices() async throws -> [String] {
        try await ensureSession()
        let (_, data) = try await call("\(alexa)/api/devices-v2/device?cached=false", renewOnAuthError: true)
        let j = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (j?["devices"] as? [[String: Any]] ?? []).map {
            "\($0["accountName"] as? String ?? "?")  (\($0["deviceFamily"] as? String ?? "?"))"
        }
    }

    /// The voice history of our Echo only, found by its serial number (the end of each record key), so renaming
    /// the Echo in the Alexa app changes nothing.
    func ourHistory() async throws -> [Record] {
        let all = try await history()
        return all.filter { $0.key.split(separator: "#").last.map(String.init) == serial }
    }

    /// Voice history of the last hour, newest first. Our own Alexa.Speak entries have no customer transcript.
    func history() async throws -> [Record] {
        try await ensureSession()
        for attempt in 0..<2 {
            if activityCSRF == nil || attempt == 1 { activityCSRF = try await fetchActivityCSRF() }
            let start = Int64((Date().timeIntervalSince1970 - 3600) * 1000)
            let url = "https://www.\(cfg.amazon)/alexa-privacy/apd/rvh/customer-history-records-v2/"
                + "?startTime=\(start)&endTime=2147483647000&pageType=VOICE_HISTORY"
            let (code, data) = try await call(url, method: "POST", body: Data(#"{"previousRequestToken": null}"#.utf8),
                                              extra: ["anti-csrftoken-a2z": activityCSRF ?? ""], renewOnAuthError: attempt == 1)
            guard code == 200 else { if attempt == 0 { continue }; throw BridgeError("history: HTTP \(code)") }
            let j = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return (j?["customerHistoryRecords"] as? [[String: Any]] ?? []).compactMap { r in
                guard let key = r["recordKey"] as? String, let ts = r["timestamp"] as? Double else { return nil }
                let items = r["voiceHistoryRecordItems"] as? [[String: Any]] ?? []
                let said = items.first { $0["recordItemType"] as? String == "CUSTOMER_TRANSCRIPT" }?["transcriptText"] as? String
                let dev = (r["device"] as? [String: Any])?["deviceName"] as? String ?? ""
                let reply = items.first { $0["recordItemType"] as? String == "ALEXA_RESPONSE" }?["transcriptText"] as? String
                return Record(key: key, time: Date(timeIntervalSince1970: ts / 1000), device: dev,
                              transcript: (said?.isEmpty ?? true) ? nil : said, alexaSaid: reply,
                              kind: [r["utteranceType"] as? String, r["domain"] as? String, r["skillName"] as? String]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / "))
            }.sorted { $0.time > $1.time }
        }
        return []
    }

    // MARK: session

    private func ensureSession() async throws {
        if cookies["csrf"] == nil || serial.isEmpty || Date().timeIntervalSince(created) > Self.lifetime {
            try await renew()
        }
    }

    private func renew() async throws {
        Log.write("renewing the Amazon cookies (\(cfg.amazon))")
        cookies = [:]; activityCSRF = nil
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "app_name", value: "Amazon Alexa"),
                           URLQueryItem(name: "requested_token_type", value: "auth_cookies"),
                           URLQueryItem(name: "domain", value: "www.\(cfg.amazon)"),
                           URLQueryItem(name: "source_token_type", value: "refresh_token"),
                           URLQueryItem(name: "source_token", value: cfg.refreshToken)]
        let body = form.percentEncodedQuery!.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "|", with: "%7C")
        var req = URLRequest(url: URL(string: "https://api.\(cfg.amazon)/ap/exchangetoken/cookies")!)
        req.httpMethod = "POST"; req.httpBody = Data(body.utf8)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("api.\(cfg.amazon)", forHTTPHeaderField: "x-amzn-identity-auth-domain")
        let (data, resp) = try await session.data(for: req)
        let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let domains = ((j?["response"] as? [String: Any])?["tokens"] as? [String: Any])?["cookies"] as? [String: Any] ?? [:]
        for (_, list) in domains {
            for c in list as? [[String: Any]] ?? [] {
                if let n = c["Name"] as? String, let v = c["Value"] as? String { cookies[n] = v }
            }
        }
        guard cookies.keys.contains(where: { $0.hasPrefix("at-") }) else {
            throw BridgeError("cookie exchange failed (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)): is the refresh token still valid?")
        }
        _ = try await call("\(alexa)/api/language")
        if cookies["csrf"] == nil { _ = try await call("\(alexa)/api/devices-v2/device?cached=false") }
        guard cookies["csrf"] != nil else { throw BridgeError("no csrf cookie received") }

        let (_, me) = try await call("\(alexa)/api/users/me")
        customerId = (try? JSONSerialization.jsonObject(with: me) as? [String: Any])?["id"] as? String ?? ""
        let (_, dl) = try await call("\(alexa)/api/devices-v2/device?cached=false")
        let list = (try? JSONSerialization.jsonObject(with: dl) as? [String: Any])?["devices"] as? [[String: Any]] ?? []
        // By name, else by the serial known from before (the Echo was renamed in the Alexa app).
        guard let d = list.first(where: { $0["accountName"] as? String == cfg.device })
                ?? list.first(where: { !serial.isEmpty && $0["serialNumber"] as? String == serial }) else {
            throw BridgeError("device \"\(cfg.device)\" not found; try: CommandBridge devices")
        }
        if let name = d["accountName"] as? String, name != cfg.device {
            Log.write("the Echo is now called \"\(name)\" (config.json says \"\(cfg.device)\"): using it by its serial number")
        }
        deviceType = d["deviceType"] as? String ?? ""; serial = d["serialNumber"] as? String ?? ""
        guard !customerId.isEmpty, !serial.isEmpty else { throw BridgeError("no customer id or device serial") }
        created = Date()
        saveSession()
        Log.write("Amazon session ready (\(cfg.device))")
    }

    private func fetchActivityCSRF() async throws -> String {
        let (_, data) = try await call("https://www.\(cfg.amazon)/alexa-privacy/apd/activity?ref=activityHistory")
        let html = String(decoding: data, as: UTF8.self)
        guard let r = html.range(of: #"meta name="csrf-token" content="([^"]+)""#, options: .regularExpression) else {
            throw BridgeError("no activity csrf token")
        }
        let tag = html[r]
        return String(tag.split(separator: "\"")[3])
    }

    /// One request with the cookie jar; Set-Cookie (also on redirects) goes back into the jar.
    private func call(_ url: String, method: String = "GET", body: Data? = nil, extra: [String: String] = [:],
                      renewOnAuthError: Bool = false) async throws -> (Int, Data) {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = method; req.httpBody = body
        req.setValue(Self.browser, forHTTPHeaderField: "User-Agent")
        req.setValue("1", forHTTPHeaderField: "DNT")
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        if url.hasPrefix(alexa) {  // like the script: only the Alexa host gets Referer/Origin
            req.setValue("\(alexa)/spa/index.html", forHTTPHeaderField: "Referer")
            req.setValue(alexa, forHTTPHeaderField: "Origin")
        }
        if let c = cookies["csrf"] { req.setValue(c, forHTTPHeaderField: "csrf") }
        for (k, v) in extra { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        let (data, resp) = try await session.data(for: req)
        let http = resp as! HTTPURLResponse
        absorb(http)
        if renewOnAuthError && (http.statusCode == 401 || http.statusCode == 403) {
            try await renew()
            if extra["anti-csrftoken-a2z"] != nil { return (http.statusCode, data) }  // history() fetches a new token
            return try await call(url, method: method, body: body, extra: extra)
        }
        return (http.statusCode, data)
    }

    private var cookieHeader: String { cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ") }

    nonisolated private func setCookies(_ resp: HTTPURLResponse) -> [(String, String)] {
        guard let url = resp.url else { return [] }
        let fields = resp.allHeaderFields.reduce(into: [String: String]()) { $0["\($1.key)"] = "\($1.value)" }
        return HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).map { ($0.name, $0.value) }
    }

    private func absorb(_ resp: HTTPURLResponse) {
        for (n, v) in setCookies(resp) { cookies[n] = v }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest) async -> URLRequest? {
        let got = setCookies(response)
        return await MainActor.run {
            for (n, v) in got { cookies[n] = v }
            var r = request
            r.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            return r
        }
    }

    // MARK: session.json

    private func loadSession() {
        guard let d = try? Data(contentsOf: Config.stateFile),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              j["amazon"] as? String == cfg.amazon, j["device"] as? String == cfg.device else { return }
        cookies = j["cookies"] as? [String: String] ?? [:]
        created = Date(timeIntervalSince1970: j["created"] as? Double ?? 0)
        customerId = j["customer_id"] as? String ?? ""
        deviceType = j["device_type"] as? String ?? ""; serial = j["serial"] as? String ?? ""
    }

    private func saveSession() {
        let j: [String: Any] = ["amazon": cfg.amazon, "device": cfg.device, "created": created.timeIntervalSince1970,
                                "cookies": cookies, "customer_id": customerId, "device_type": deviceType, "serial": serial]
        guard let d = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys]) else { return }
        FileManager.default.createFile(atPath: Config.stateFile.path, contents: d, attributes: [.posixPermissions: 0o600])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Config.stateFile.path)
    }
}
