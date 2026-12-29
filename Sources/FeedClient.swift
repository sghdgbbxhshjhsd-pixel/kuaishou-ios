import Foundation

struct FeedItem: Identifiable, Codable {
    let id: String
    let caption: String
    let authorName: String
    let authorId: String
    let coverURL: URL?
    let videoURL: URL?
    let likeCount: String
    let commentCount: String
    let avatarURL: URL?
    let collectCount: String
    let shareCount: String
    var imageURLs: [URL] = []
    var isAtlas: Bool { !imageURLs.isEmpty }

    init(id: String, caption: String, authorName: String, authorId: String,
         coverURL: URL?, videoURL: URL?, likeCount: String,
         commentCount: String, avatarURL: URL?, collectCount: String,
         shareCount: String, imageURLs: [URL] = []) {
        self.id = id; self.caption = caption; self.authorName = authorName
        self.authorId = authorId; self.coverURL = coverURL
        self.videoURL = videoURL; self.likeCount = likeCount
        self.commentCount = commentCount; self.avatarURL = avatarURL
        self.collectCount = collectCount; self.shareCount = shareCount
        self.imageURLs = imageURLs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        authorName = try c.decodeIfPresent(String.self, forKey: .authorName) ?? ""
        authorId = try c.decodeIfPresent(String.self, forKey: .authorId) ?? ""
        coverURL = try c.decodeIfPresent(URL.self, forKey: .coverURL)
        videoURL = try c.decodeIfPresent(URL.self, forKey: .videoURL)
        likeCount = try c.decodeIfPresent(String.self, forKey: .likeCount) ?? ""
        commentCount = try c.decodeIfPresent(String.self, forKey: .commentCount) ?? ""
        avatarURL = try c.decodeIfPresent(URL.self, forKey: .avatarURL)
        collectCount = try c.decodeIfPresent(String.self, forKey: .collectCount) ?? ""
        shareCount = try c.decodeIfPresent(String.self, forKey: .shareCount) ?? ""
        imageURLs = try c.decodeIfPresent([URL].self, forKey: .imageURLs) ?? []
    }
}

struct FeedResult {
    var items: [FeedItem] = []
    var pcursor: String = ""
    var resultCode: Int? = nil
    var httpStatus: Int? = nil
    var errorText: String? = nil
    var rawPreview: String = ""
    var searchSessionId: String = ""
}

struct AuthorInfo: Identifiable {
    let id: String
    let name: String
    let avatarURL: URL?
    let fanCount: String
    let followCount: String
    let likeCount: String
    let description: String
    let verified: Bool
}

enum FeedChannel: String, CaseIterable {
    case hot = "推荐"
    case follow = "关注"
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

    /// Generic feed fetch: signed POST, parse {result, pcursor, feeds}.
    static func fetchFeed(path: String, body: [String: Any]?,
                          referer: String = "https://www.kuaishou.com/new-reco") async -> FeedResult {
        let resp = await KSAPI.post(path: path, body: body, referer: referer)
        var result = FeedResult()
        result.httpStatus = resp.httpStatus
        result.resultCode = resp.resultCode
        result.rawPreview = resp.rawPreview
        result.errorText = resp.errorText
        result.searchSessionId = (resp.json["searchSessionId"] as? String) ?? ""
        result.pcursor = (resp.json["pcursor"] as? String)
            ?? (resp.json["pcursor"] as? Int).map(String.init) ?? ""
        let feeds = (resp.json["feeds"] as? [[String: Any]])
            ?? (resp.json["photos"] as? [[String: Any]]) ?? []
        result.items = feeds.compactMap(parseItem)
        return result
    }

    static func fetchHot(continuation: Bool) async -> FeedResult {
        // First page: empty body. Continuation: "{}" (captured contract).
        await fetchFeed(path: "/rest/v/feed/hot", body: continuation ? [:] : nil)
    }

    /// 关注流. Web follow page primarily uses GraphQL likeDataQuery;
    /// the REST sibling /rest/v/feed/myfollow is tried here and the
    /// result code is surfaced for diagnosis.
    static func fetchFollow(pcursor: String) async -> FeedResult {
        await fetchFeed(path: "/rest/v/feed/myfollow",
                        body: pcursor.isEmpty ? [:] : ["pcursor": pcursor],
                        referer: "https://www.kuaishou.com/myFollow")
    }

    static func searchFeed(keyword: String, pcursor: String,
                           searchSessionId: String = "") async -> FeedResult {
        let body: [String: Any] = pcursor.isEmpty
            ? ["keyword": keyword, "page": "search", "webPageArea": "", "pcursor": ""]
            : ["keyword": keyword, "pcursor": pcursor,
               "searchSessionId": searchSessionId]
        let referer = "https://www.kuaishou.com/search/video?searchKey="
            + (keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        return await fetchFeed(path: "/rest/v/search/feed", body: body, referer: referer)
    }

    static func searchUsers(keyword: String, pcursor: String,
                            searchSessionId: String = "") async
        -> (users: [AuthorInfo], pcursor: String, resultCode: Int?, errorText: String?, raw: String) {
        // Captured contract: search/user is fired from the search/video
        // page, so its Referer is search/video, not search/user.
        let referer = "https://www.kuaishou.com/search/video?searchKey="
            + (keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        let resp = await KSAPI.post(path: "/rest/v/search/user",
                                    body: ["keyword": keyword, "pcursor": pcursor,
                                           "searchSessionId": searchSessionId],
                                    referer: referer)
        let list = (resp.json["users"] as? [[String: Any]])
            ?? (resp.json["authors"] as? [[String: Any]]) ?? []
        return (list.compactMap(parseAuthor),
                (resp.json["pcursor"] as? String) ?? "",
                resp.resultCode, resp.errorText, resp.rawPreview)
    }

    /// Hot search words; endpoint is a best guess, failure is non-fatal.
    static func hotSearchWords() async -> [String] {
        let resp = await KSAPI.post(path: "/rest/v/search/hot", body: [:],
                                    referer: "https://www.kuaishou.com/search")
        let list = (resp.json["hotSearch"] as? [[String: Any]])
            ?? (resp.json["list"] as? [[String: Any]]) ?? []
        return list.compactMap { ($0["keyword"] as? String) ?? ($0["title"] as? String) }
    }

    static func profileFeed(userId: String, pcursor: String) async -> FeedResult {
        await fetchFeed(path: "/rest/v/profile/feed",
                        body: ["user_id": userId, "pcursor": pcursor, "page": "profile"],
                        referer: "https://www.kuaishou.com/profile/\(userId)")
    }

    static func likedFeed(pcursor: String, userId: String = "") async -> FeedResult {
        await fetchFeed(path: "/rest/v/feed/liked",
                        body: ["pcursor": pcursor, "page": "profile"],
                        referer: userId.isEmpty
                            ? "https://www.kuaishou.com/profile"
                            : "https://www.kuaishou.com/profile/\(userId)")
    }

    static func collectFeed(userId: String, pcursor: String) async -> FeedResult {
        await fetchFeed(path: "/rest/v/collect/list",
                        body: ["userId": userId, "pcursor": pcursor, "page": "collect"],
                        referer: "https://www.kuaishou.com/profile/\(userId)")
    }

    static func parseAuthor(_ dict: [String: Any]) -> AuthorInfo? {
        let id = (dict["eid"] as? String) ?? (dict["id"] as? String)
            ?? (dict["userId"] as? String)
            ?? (dict["userId"] as? Int).map(String.init) ?? ""
        let name = (dict["name"] as? String) ?? (dict["userName"] as? String) ?? ""
        if id.isEmpty && name.isEmpty { return nil }
        func count(_ keys: [String]) -> String {
            for key in keys {
                if let s = dict[key] as? String { return s }
                if let n = dict[key] as? Int { return String(n) }
            }
            return ""
        }
        let avatar = ((dict["headUrl"] as? String) ?? (dict["headerUrl"] as? String)
            ?? (dict["avatar"] as? String)).flatMap(URL.init(string:))
        return AuthorInfo(
            id: id, name: name, avatarURL: avatar,
            fanCount: count(["fanCount", "fansCount", "followerCount"]),
            followCount: count(["followCount", "followingCount"]),
            likeCount: count(["likeCount", "likedCount"]),
            description: (dict["description"] as? String)
                ?? (dict["userText"] as? String) ?? "",
            verified: (dict["verified"] as? Bool) ?? false)
    }

    static func parseItem(_ feed: [String: Any]) -> FeedItem? {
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
        func count(_ key: String) -> String {
            (photo[key] as? String) ?? (photo[key] as? Int).map(String.init) ?? ""
        }
        let avatar = ((author?["headUrl"] as? String)
            ?? (author?["headerUrl"] as? String)
            ?? (author?["avatar"] as? String)).flatMap(URL.init(string:))
        let authorId = (author?["eid"] as? String) ?? (author?["id"] as? String)
            ?? (author?["userId"] as? String) ?? ""
        // Atlas (image set): photo.atlas {cdn, list[]}; photoType is
        // not a discriminator. Comment count on feed/hot lives in the
        // top-level comment.us_c, not photo.commentCount.
        var images: [URL] = []
        if let atlas = photo["atlas"] as? [String: Any],
           let list = atlas["list"] as? [String] {
            let cdn = (atlas["cdn"] as? String)
                ?? (atlas["cdn"] as? [String])?.first ?? ""
            images = list.compactMap { path in
                if path.hasPrefix("http") { return URL(string: path) }
                return cdn.isEmpty ? nil : URL(string: "https://\(cdn)\(path)")
            }
        }
        var commentCount = count("commentCount")
        if commentCount.isEmpty,
           let comment = feed["comment"] as? [String: Any] {
            commentCount = (comment["us_c"] as? String)
                ?? (comment["us_c"] as? Int).map(String.init) ?? ""
        }
        return FeedItem(id: id, caption: caption,
                        authorName: (author?["name"] as? String) ?? "",
                        authorId: authorId,
                        coverURL: cover, videoURL: video,
                        likeCount: count("likeCount"),
                        commentCount: commentCount,
                        avatarURL: avatar,
                        collectCount: count("collectCount"),
                        shareCount: count("shareCount"),
                        imageURLs: images)
    }
}

/// Local watch history (server history endpoint is offline).
enum WatchHistory {
    private static let key = "ks_watch_history"
    private static let limit = 100

    static func record(_ item: FeedItem) {
        var items = load()
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        items = Array(items.prefix(limit))
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func load() -> [FeedItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([FeedItem].self, from: data)
        else { return [] }
        return items
    }
}
