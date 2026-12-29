import SwiftUI
import AVFoundation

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

// MARK: - Danmaku overlay (ported DYDanmakuEngine)

/// Scrolling danmaku layer rendered by the ported DouDuo engine
/// (DouDuoPort/DYDanmakuEngine.swift). The Kuaishou web client exposes
/// no danmaku list endpoint (only a danmakuSwitch flag), so lines are
/// sourced from the video's real comments, staggered over the first
/// minute and looped with the video; sending goes through the comment
/// endpoint (comments sheet). Clock syncs to the AVPlayer every 0.25s
/// exactly like DouDuo's DYDanmakuClock usage.
struct DanmakuOverlay: View {
    let photoId: String
    var player: AVPlayer? = nil
    @State private var items: [DYDanmaku] = []
    @State private var clock = DYDanmakuClock()
    @AppStorage(DYDanmakuStyle.fontSizeKey) private var fontSize = DYDanmakuStyle.defaultFontSize
    @AppStorage(DYDanmakuStyle.opacityKey) private var opacity = DYDanmakuStyle.defaultOpacity
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let region = DYDanmakuPolicy.region(height: geo.size.height,
                                                topInset: 0, density: .standard)
            DYDanmakuLiveSurface(items: items, clock: clock,
                                 regionTop: region.top,
                                 regionHeight: max(0, region.bottom - region.top),
                                 lanes: max(1, region.lanes),
                                 density: .standard, deduplicate: true,
                                 fontSize: CGFloat(fontSize), opacity: CGFloat(opacity))
        }
        .allowsHitTesting(false)
        .onReceive(timer) { _ in
            guard let player else {
                clock.sync(clock.now(Date()), playing: true, rate: 1)
                return
            }
            let t = player.currentTime().seconds
            clock.sync(t.isFinite ? t : 0,
                       playing: player.rate != 0,
                       rate: Double(max(player.rate, 0.25)))
        }
        .task(id: photoId) {
            items = []
            clock = DYDanmakuClock()
            let resp = await KSAPI.post(
                path: "/rest/v/photo/comment/list",
                body: ["photoId": photoId, "pcursor": ""])
            let list = (resp.json["rootCommentsV2"] as? [[String: Any]])
                ?? (resp.json["rootComments"] as? [[String: Any]]) ?? []
            let texts = list.compactMap { $0["content"] as? String }
                .filter { !$0.isEmpty && $0.count <= 40 }
                .prefix(40)
            // No per-line timestamps exist; stagger evenly across the
            // first minute so the engine schedules them like native
            // danmaku. They replay when the video loops (clock wraps,
            // engine restart is driven by seek epoch on page change).
            items = texts.enumerated().map { i, text in
                DYDanmaku(id: "\(photoId)-dm-\(i)", text: text,
                          offset: Double(i) * 1.6)
            }
        }
    }
}
