import SwiftUI

/// v0.7 additions: interface modes, danmaku overlay (sourced from the
/// comment list — the web client exposes no danmaku list endpoint),
/// watch-later, tag blocking and the instant-open feed cache.
/// Layout ideas follow DouDuo (GPL-3.0); code written for this app.

enum UIMode: String, CaseIterable {
    case standard = "默认"
    case clean = "简洁"
    case minimal = "极简"
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @Published var uiMode: UIMode {
        didSet { UserDefaults.standard.set(uiMode.rawValue, forKey: "ks_ui_mode") }
    }
    @Published var danmakuOn: Bool {
        didSet { UserDefaults.standard.set(danmakuOn, forKey: "ks_danmaku") }
    }
    @Published var ambientOn: Bool {
        didSet { UserDefaults.standard.set(ambientOn, forKey: "ks_ambient") }
    }

    private init() {
        uiMode = UIMode(rawValue:
            UserDefaults.standard.string(forKey: "ks_ui_mode") ?? "") ?? .standard
        danmakuOn = UserDefaults.standard.object(forKey: "ks_danmaku") as? Bool ?? true
        ambientOn = UserDefaults.standard.object(forKey: "ks_ambient") as? Bool ?? true
    }
}

enum WatchLater {
    private static let key = "ks_watch_later"

    static func toggle(_ item: FeedItem) -> Bool {
        var items = load()
        if items.contains(where: { $0.id == item.id }) {
            items.removeAll { $0.id == item.id }
            save(items)
            return false
        }
        items.insert(item, at: 0)
        save(Array(items.prefix(200)))
        return true
    }

    static func contains(_ id: String) -> Bool {
        load().contains { $0.id == id }
    }

    static func load() -> [FeedItem] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([FeedItem].self, from: data)
        else { return [] }
        return items
    }

    private static func save(_ items: [FeedItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Block videos whose caption carries a blocked #tag#.
enum BlockedTags {
    private static let key = "ks_blocked_tags"

    static func all() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func add(_ tag: String) {
        var tags = all()
        if !tags.contains(tag) {
            tags.append(tag)
            UserDefaults.standard.set(tags, forKey: key)
        }
    }

    static func remove(_ tag: String) {
        UserDefaults.standard.set(all().filter { $0 != tag }, forKey: key)
    }

    static func tags(in caption: String) -> [String] {
        var found: [String] = []
        var current = ""
        var inside = false
        for ch in caption {
            if ch == "#" {
                if inside, !current.isEmpty { found.append(current) }
                inside = !inside
                current = ""
            } else if inside {
                current.append(ch)
                if ch == " " || ch == "\n" {
                    if current.count > 1 {
                        found.append(String(current.dropLast()))
                    }
                    inside = false
                    current = ""
                }
            }
        }
        return found
    }

    static func isBlocked(_ item: FeedItem) -> Bool {
        let blocked = Set(all())
        if blocked.isEmpty { return false }
        return tags(in: item.caption).contains { blocked.contains($0) }
    }
}

/// Instant-open cache: last hot feed, shown immediately on launch while
/// the fresh request runs (DouDuo 秒开 behaviour).
enum FeedCache {
    private static let key = "ks_feed_cache"

    static func save(_ items: [FeedItem]) {
        let slice = Array(items.prefix(20))
        if let data = try? JSONEncoder().encode(slice) {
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

// MARK: - Danmaku overlay

/// Scrolling danmaku layer. The web client has no danmaku list
/// endpoint (only a danmakuSwitch flag), so lines are sourced from the
/// video's real comments; sending goes through the comment endpoint.
struct DanmakuOverlay: View {
    let photoId: String
    @State private var lines: [String] = []
    @State private var start = Date()

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let elapsed = context.date.timeIntervalSince(start)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, text in
                        let lane = i % 6
                        let speed = 55.0 + Double((i * 37) % 40)
                        let cycle = Double(geo.size.width + 320) / speed
                        let t = (elapsed + Double(i) * 1.7)
                            .truncatingRemainder(dividingBy: cycle)
                        let x = geo.size.width - CGFloat(t * speed)
                        Text(text)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(color: .black.opacity(0.7), radius: 2, y: 1)
                            .lineLimit(1)
                            .fixedSize()
                            .offset(x: x, y: CGFloat(lane) * 26 + 8)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .task(id: photoId) {
            lines = []
            start = Date()
            let resp = await KSAPI.post(
                path: "/rest/v/photo/comment/list",
                body: ["photoId": photoId, "pcursor": ""])
            let list = (resp.json["rootCommentsV2"] as? [[String: Any]])
                ?? (resp.json["rootComments"] as? [[String: Any]]) ?? []
            lines = list.compactMap { $0["content"] as? String }
                .filter { !$0.isEmpty && $0.count <= 40 }
                .prefix(30)
                .map { $0 }
        }
    }
}
