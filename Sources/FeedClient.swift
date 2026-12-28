import Foundation

struct FeedItem: Identifiable {
    let id: String
    let caption: String
    let authorName: String
    let coverURL: URL?
    let videoURL: URL?
    let likeCount: String
    let commentCount: String
    let avatarURL: URL?
    let collectCount: String
    let shareCount: String
}

struct FeedResult {
    var items: [FeedItem] = []
    var pcursor: String = ""
    var resultCode: Int? = nil
    var httpStatus: Int? = nil
    var errorText: String? = nil
    var rawPreview: String = ""
}

enum FeedClient {
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36"

    /// axios-style query encoding: encodeURIComponent but : $ , [ ] restored, %20 -> +
    static func axiosEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'():$,[]")
        let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
        return encoded.replacingOccurrences(of: "%20", with: "+")
    }

    /// POST /rest/v/feed/hot. First page: empty body. Continuation: "{}".
    static func fetchHot(continuation: Bool) async -> FeedResult {
        var result = FeedResult()
        let path = "/rest/v/feed/hot"
        let bodyJSON = continuation ? "{}" : nil
        let sig = FalconSigner.shared.sign(path: path, query: [], bodyJSON: bodyJSON)
        let query = "__NS_hxfalcon=\(axiosEncode(sig))&caver=2"
        guard let url = URL(string: "https://www.kuaishou.com\(path)?\(query)") else {
            result.errorText = "URL 构造失败"
            return result
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        if continuation {
            request.httpBody = Data("{}".utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8,zh-TW;q=0.7,ja;q=0.6",
                         forHTTPHeaderField: "Accept-Language")
        request.setValue("https://www.kuaishou.com/new-reco", forHTTPHeaderField: "Referer")
        request.setValue("https://www.kuaishou.com", forHTTPHeaderField: "Origin")
        request.setValue(GuestSession.shared.kww, forHTTPHeaderField: "kww")
        let cookie = await MainActor.run { Session.shared.cookieHeader }
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue("empty", forHTTPHeaderField: "Sec-Fetch-Dest")
        request.setValue("cors", forHTTPHeaderField: "Sec-Fetch-Mode")
        request.setValue("same-origin", forHTTPHeaderField: "Sec-Fetch-Site")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            result.httpStatus = (response as? HTTPURLResponse)?.statusCode
            let text = String(data: data, encoding: .utf8) ?? ""
            result.rawPreview = String(text.prefix(600))
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                result.errorText = "响应不是 JSON（HTTP \(result.httpStatus ?? -1)）"
                return result
            }
            result.resultCode = obj["result"] as? Int
            result.pcursor = (obj["pcursor"] as? String) ?? ""
            let feeds = obj["feeds"] as? [[String: Any]] ?? []
            result.items = feeds.compactMap(parseItem)
            if result.resultCode != 1 {
                let msg = (obj["error_msg"] as? String) ?? (obj["errorMsg"] as? String) ?? ""
                result.errorText = "result=\(result.resultCode.map(String.init) ?? "?") \(msg)"
            }
            return result
        } catch {
            result.errorText = "网络错误：\(error.localizedDescription)"
            return result
        }
    }

    private static func parseItem(_ feed: [String: Any]) -> FeedItem? {
        guard let photo = feed["photo"] as? [String: Any] else { return nil }
        let author = feed["author"] as? [String: Any]
        let id = (photo["id"] as? String) ?? UUID().uuidString
        let caption = (photo["caption"] as? String) ?? ""
        let cover = (photo["coverUrl"] as? String).flatMap(URL.init(string:))
        var video = (photo["photoUrl"] as? String).flatMap(URL.init(string:))
        if video == nil, let manifest = photo["manifest"] as? [String: Any],
           let sets = manifest["adaptationSet"] as? [[String: Any]],
           let reps = sets.first?["representation"] as? [[String: Any]],
           let urlStr = reps.first?["url"] as? String {
            video = URL(string: urlStr)
        }
        let likes = (photo["likeCount"] as? String)
            ?? (photo["likeCount"] as? Int).map(String.init) ?? ""
        let comments = (photo["commentCount"] as? String)
            ?? (photo["commentCount"] as? Int).map(String.init) ?? ""
        // Avatar / collect / share keys are best guesses; UI falls back
        // to an initial-letter avatar and hides empty counts.
        let avatar = ((author?["headUrl"] as? String)
            ?? (author?["headerUrl"] as? String)
            ?? (author?["avatar"] as? String)).flatMap(URL.init(string:))
        let collects = (photo["collectCount"] as? String)
            ?? (photo["collectCount"] as? Int).map(String.init) ?? ""
        let shares = (photo["shareCount"] as? String)
            ?? (photo["shareCount"] as? Int).map(String.init) ?? ""
        return FeedItem(id: id, caption: caption,
                        authorName: (author?["name"] as? String) ?? "",
                        coverURL: cover, videoURL: video,
                        likeCount: likes, commentCount: comments,
                        avatarURL: avatar, collectCount: collects,
                        shareCount: shares)
    }
}
