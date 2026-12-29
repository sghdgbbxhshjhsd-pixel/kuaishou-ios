import Foundation

/// Login state: cookies harvested from the web login page, persisted in
/// UserDefaults, merged into every API request on top of guest cookies.
@MainActor
final class Session: ObservableObject {
    static let shared = Session()

    @Published var userName: String = ""
    @Published var userId: String = ""
    @Published var avatarURL: URL? = nil
    @Published var isLoggedIn: Bool = false
    private(set) var loginCookies: [String: String] = [:]

    private let defaults = UserDefaults.standard

    private init() {
        if let saved = defaults.dictionary(forKey: "ks_login_cookies") as? [String: String] {
            loginCookies = saved
        }
        userName = defaults.string(forKey: "ks_user_name") ?? ""
        userId = defaults.string(forKey: "ks_user_id") ?? ""
        avatarURL = defaults.string(forKey: "ks_avatar").flatMap(URL.init(string:))
        isLoggedIn = loginCookies.keys.contains { $0.hasSuffix("_st") }
    }

    func save(cookies: [String: String]) {
        for (k, v) in cookies where !v.isEmpty {
            loginCookies[k] = v
        }
        defaults.set(loginCookies, forKey: "ks_login_cookies")
        isLoggedIn = loginCookies.keys.contains { $0.hasSuffix("_st") }
    }

    func setUserName(_ name: String) {
        userName = name
        defaults.set(name, forKey: "ks_user_name")
        if !name.isEmpty { isLoggedIn = true }
    }

    func setProfile(id: String, avatar: String) {
        if !id.isEmpty { userId = id; defaults.set(id, forKey: "ks_user_id") }
        if !avatar.isEmpty {
            avatarURL = URL(string: avatar)
            defaults.set(avatar, forKey: "ks_avatar")
        }
    }

    func logout() {
        loginCookies = [:]
        userName = ""
        userId = ""
        avatarURL = nil
        isLoggedIn = false
        defaults.removeObject(forKey: "ks_login_cookies")
        defaults.removeObject(forKey: "ks_user_name")
        defaults.removeObject(forKey: "ks_user_id")
        defaults.removeObject(forKey: "ks_avatar")
    }

    /// Guest cookies with login cookies overlaid (login wins on conflict).
    var cookieHeader: String {
        var pairs: [(String, String)] = []
        var seen = Set<String>()
        for (k, v) in loginCookies.sorted(by: { $0.key < $1.key }) {
            pairs.append((k, v)); seen.insert(k)
        }
        for part in GuestSession.shared.cookieHeader.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let name = kv[0].trimmingCharacters(in: .whitespaces)
            if !seen.contains(name) {
                pairs.append((name, String(kv[1])))
            }
        }
        return pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "; ")
    }
}

/// Generic signed POST/GET to www.kuaishou.com web APIs.
enum KSAPI {
    struct Response {
        var httpStatus: Int? = nil
        var resultCode: Int? = nil
        var json: [String: Any] = [:]
        var rawPreview: String = ""
        var errorText: String? = nil
    }

    static func post(path: String, body: [String: Any]?,
                     referer: String = "https://www.kuaishou.com/new-reco") async -> Response {
        var bodyJSON: String? = nil
        var bodyData: Data? = nil
        if let body {
            bodyData = try? JSONSerialization.data(withJSONObject: body)
            bodyJSON = bodyData.flatMap { String(data: $0, encoding: .utf8) }
        }
        let sig = FalconSigner.shared.sign(path: path, query: [], bodyJSON: bodyJSON)
        let query = "__NS_hxfalcon=\(FeedClient.axiosEncode(sig))&caver=2"
        guard let url = URL(string: "https://www.kuaishou.com\(path)?\(query)") else {
            return Response(errorText: "URL 构造失败")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return await send(request, referer: referer)
    }

    static func get(path: String,
                    referer: String = "https://www.kuaishou.com/new-reco") async -> Response {
        let sig = FalconSigner.shared.sign(path: path, query: [], bodyJSON: nil)
        let query = "__NS_hxfalcon=\(FeedClient.axiosEncode(sig))&caver=2"
        guard let url = URL(string: "https://www.kuaishou.com\(path)?\(query)") else {
            return Response(errorText: "URL 构造失败")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        return await send(request, referer: referer)
    }

    /// Unsigned POST (GraphQL): no __NS_hxfalcon, cookies + kww still sent.
    static func postUnsigned(path: String, body: [String: Any],
                             referer: String) async -> Response {
        guard let url = URL(string: "https://www.kuaishou.com\(path)") else {
            return Response(errorText: "URL 构造失败")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return await send(request, referer: referer, expectResultCode: false)
    }


    /// Request to another kuaishou host (live.kuaishou.com). Cookies and
    /// kww are shared; signing only when `signed` (live list endpoints
    /// are unsigned per captured contracts, websocketinfo is signed).
    static func request(host: String, path: String, method: String = "GET",
                        body: [String: Any]? = nil, referer: String,
                        signed: Bool = false) async -> Response {
        var bodyJSON: String? = nil
        var bodyData: Data? = nil
        if let body {
            bodyData = try? JSONSerialization.data(withJSONObject: body)
            bodyJSON = bodyData.flatMap { String(data: $0, encoding: .utf8) }
        }
        var urlString = "https://\(host)\(path)"
        if signed {
            let sig = FalconSigner.shared.sign(path: path, query: [],
                                               bodyJSON: bodyJSON)
            urlString += (path.contains("?") ? "&" : "?")
                + "__NS_hxfalcon=\(FeedClient.axiosEncode(sig))&caver=2"
        }
        guard let url = URL(string: urlString) else {
            return Response(errorText: "URL 构造失败")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        if let bodyData {
            request.httpBody = bodyData
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return await send(request, referer: referer,
                          origin: "https://\(host)")
    }

    /// Raw text fetch (live room page HTML for play URL extraction).
    static func fetchText(urlString: String, referer: String) async
        -> (text: String, status: Int?) {
        guard let url = URL(string: urlString) else { return ("", nil) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(FeedClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let cookie = await MainActor.run { Session.shared.cookieHeader }
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request)
        else { return ("", nil) }
        return (String(data: data, encoding: .utf8) ?? "",
                (response as? HTTPURLResponse)?.statusCode)
    }

    private static func send(_ request: URLRequest, referer: String,
                             expectResultCode: Bool = true,
                             origin: String = "https://www.kuaishou.com") async -> Response {
        var result = Response()
        var req = request
        req.setValue(FeedClient.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue(origin, forHTTPHeaderField: "Origin")
        req.setValue(GuestSession.shared.kww, forHTTPHeaderField: "kww")
        let cookie = await MainActor.run { Session.shared.cookieHeader }
        req.setValue(cookie, forHTTPHeaderField: "Cookie")
        req.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        req.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        req.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: req)
            result.httpStatus = (response as? HTTPURLResponse)?.statusCode
            let text = String(data: data, encoding: .utf8) ?? ""
            result.rawPreview = String(text.prefix(600))
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result.json = obj
                result.resultCode = obj["result"] as? Int
                if expectResultCode && result.resultCode != 1 {
                    let msg = (obj["error_msg"] as? String) ?? (obj["errorMsg"] as? String) ?? ""
                    result.errorText = "result=\(result.resultCode.map(String.init) ?? "?") \(msg)"
                }
            } else {
                result.errorText = "响应不是 JSON（HTTP \(result.httpStatus ?? -1)）"
            }
        } catch {
            result.errorText = "网络错误：\(error.localizedDescription)"
        }
        return result
    }

    /// Depth-first search for the first non-empty string (or number)
    /// value under any of `keys`, at any nesting level. profile/get nests
    /// eid/headUrl below the top level, which is why top-level-only reads
    /// left userId empty and the whole 我的 page blank.
    static func findString(in value: Any, keys: [String]) -> String {
        if let dict = value as? [String: Any] {
            for key in keys {
                if let s = dict[key] as? String, !s.isEmpty { return s }
                if let n = dict[key] as? Int { return String(n) }
            }
            for child in dict.values {
                let found = findString(in: child, keys: keys)
                if !found.isEmpty { return found }
            }
        } else if let array = value as? [Any] {
            for child in array {
                let found = findString(in: child, keys: keys)
                if !found.isEmpty { return found }
            }
        }
        return ""
    }

    /// Fetch own identity. Primary path is the web GraphQL userInfoQuery
    /// (unsigned; data.userInfo.{eid,name,avatar}) — /rest/v/* bodies want
    /// the eid, and profile/get does not reliably expose it at top level.
    /// Falls back to profile/get with recursive field search. The returned
    /// Response carries both attempts' diagnostics when eid stays empty.
    @MainActor
    static func refreshProfile() async -> Response {
        var notes: [String] = []

        let gql = await postUnsigned(
            path: "/graphql",
            body: ["operationName": "userInfoQuery",
                   "variables": [String: Any](),
                   "query": "query userInfoQuery {\n  userInfo {\n    id\n    name\n    avatar\n    eid\n    userId\n    __typename\n  }\n}\n"],
            referer: "https://www.kuaishou.com/myFollow")
        let info = ((gql.json["data"] as? [String: Any])?["userInfo"]
                    as? [String: Any]) ?? [:]
        var eid = (info["eid"] as? String) ?? ""
        if eid.isEmpty {
            eid = (info["userId"] as? String)
                ?? (info["userId"] as? Int).map(String.init) ?? ""
        }
        var name = (info["name"] as? String) ?? ""
        var avatar = (info["avatar"] as? String) ?? ""
        if eid.isEmpty {
            notes.append("GraphQL userInfoQuery 没拿到 eid"
                         + "（HTTP \(gql.httpStatus ?? -1)）：\(gql.rawPreview.prefix(300))")
        }

        var fallback: Response? = nil
        if eid.isEmpty || name.isEmpty {
            let resp = await get(path: "/rest/v/profile/get")
            fallback = resp
            if resp.resultCode == 1 {
                if eid.isEmpty {
                    eid = findString(in: resp.json,
                                     keys: ["eid", "userDefineId", "userId"])
                }
                if name.isEmpty {
                    name = findString(in: resp.json,
                                      keys: ["userName", "name"])
                }
                if avatar.isEmpty {
                    avatar = findString(in: resp.json,
                                        keys: ["headUrl", "headerUrl", "avatar"])
                }
            }
            if eid.isEmpty {
                notes.append("profile/get 也没拿到 eid"
                             + "（result=\(resp.resultCode.map(String.init) ?? "?")）："
                             + "\(resp.rawPreview.prefix(300))")
            }
        }

        if !name.isEmpty { Session.shared.setUserName(name) }
        Session.shared.setProfile(id: eid, avatar: avatar)

        var result = fallback ?? gql
        if eid.isEmpty {
            result.errorText = notes.joined(separator: "\n")
            result.rawPreview = notes.joined(separator: "\n")
        } else {
            result.resultCode = 1
            result.errorText = nil
        }
        return result
    }
}
