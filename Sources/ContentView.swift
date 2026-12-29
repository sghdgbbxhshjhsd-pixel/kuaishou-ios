import SwiftUI
import AVKit

@MainActor
final class FeedViewModel: ObservableObject {
    @Published var items: [FeedItem] = []
    @Published var loading = false
    @Published var statusText = "准备请求推荐流…"
    @Published var errorText: String? = nil
    @Published var rawPreview = ""
    private(set) var channel: FeedChannel = .hot
    private var pcursor = ""
    private var loadedOnce = false

    func load(channel: FeedChannel, reset: Bool) async {
        if loading { return }
        if channel != self.channel || reset {
            pcursor = ""
            loadedOnce = false
            // Instant-open: show last cached hot feed while refreshing.
            items = (channel == .hot && reset)
                ? FeedCache.load().filter { !BlockedTags.isBlocked($0) }
                : []
        }
        self.channel = channel
        loading = true
        defer { loading = false }
        statusText = loadedOnce ? "加载更多…" : "请求\(channel.rawValue)流中…"
        let result: FeedResult
        switch channel {
        case .hot:
            result = await FeedClient.fetchHot(continuation: loadedOnce)
        case .follow:
            result = await FeedClient.fetchFollow(pcursor: loadedOnce ? pcursor : "")
        }
        if let code = result.resultCode {
            statusText = "HTTP \(result.httpStatus ?? -1) · result=\(code) · 本批 \(result.items.count) 条 · pcursor=\(result.pcursor)"
        } else {
            statusText = "HTTP \(result.httpStatus ?? -1) · 无 result 码"
        }
        errorText = result.errorText
        rawPreview = result.rawPreview
        let fresh = result.items.filter { !BlockedTags.isBlocked($0) }
        if reset && result.resultCode == 1 && !fresh.isEmpty {
            items = fresh
            if channel == .hot { FeedCache.save(fresh) }
        } else {
            let existing = Set(items.map(\.id))
            items += fresh.filter { !existing.contains($0.id) }
        }
        pcursor = result.pcursor
        if result.resultCode == 1 { loadedOnce = true }
    }
}

/// "12345" -> "1.2万", "123456789" -> "1.2亿"; already-formatted
/// strings (containing 万/亿) pass through unchanged.
func formatCount(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.isEmpty { return "" }
    if trimmed.contains("万") || trimmed.contains("亿") { return trimmed }
    guard let value = Int(trimmed.replacingOccurrences(of: ",", with: "")) else {
        return trimmed
    }
    if value >= 100_000_000 {
        return String(format: "%.1f亿", Double(value) / 100_000_000)
    }
    if value >= 10_000 {
        return String(format: "%.1f万", Double(value) / 10_000)
    }
    return String(value)
}

/// Circular avatar; falls back to the author's first character.
struct AvatarView: View {
    let url: URL?
    let name: String
    var size: CGFloat = 48
    var ring: Bool = true

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.18))
            if let url {
                CachedImage(url: url)
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if ring {
                Circle().stroke(Color.white.opacity(0.9), lineWidth: 1)
            }
        }
    }

    private var initial: some View {
        Text(String(name.prefix(1)).isEmpty ? "快" : String(name.prefix(1)))
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundColor(.white)
    }
}

enum AppTab: Int, CaseIterable {
    case home, live, search, messages, profile

    var title: String {
        switch self {
        case .home: return "首页"
        case .live: return "直播"
        case .search: return "搜索"
        case .messages: return "消息"
        case .profile: return "我"
        }
    }

}

struct ContentView: View {
    @StateObject private var model = FeedViewModel()
    @State private var tab: AppTab = .home
    @State private var channel: FeedChannel = .hot
    @State private var index = 0
    @State private var showLogin = false
    @State private var authorItem: FeedItem? = nil
    @State private var toast: String? = nil
    @ObservedObject private var session = Session.shared

    private let tabBarHeight: CGFloat = 50

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()

                switch tab {
                case .home:
                    homeView(size: geo.size, safeTop: geo.safeAreaInsets.top,
                             safeBottom: geo.safeAreaInsets.bottom)
                case .live:
                    LiveView(onLogin: { showLogin = true })
                case .search:
                    SearchView()
                case .messages:
                    MessagesView(onLogin: { showLogin = true })
                case .profile:
                    ProfileView(onLogin: { showLogin = true })
                }

                VStack(spacing: 0) {
                    if let toast {
                        KSToastView(text: toast)
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom)
                                .combined(with: .opacity))
                    }
                    tabBar(safeBottom: geo.safeAreaInsets.bottom)
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .animation(.snappy(duration: 0.25), value: toast)
        }
        .task {
            DDAppearance.applyToWindows(
                UserDefaults.standard.string(forKey: DDAppearance.key)
                    ?? DDAppearance.dark.rawValue)
            await model.load(channel: .hot, reset: true)
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(item: $authorItem) { item in
            AuthorView(authorId: item.authorId, fallbackName: item.authorName,
                       fallbackAvatar: item.avatarURL)
                .ksSheetCornerRadius()
        }
    }

    /// DouDuo DYClassicBottomBar: text-only tabs, 17pt semibold/regular,
    /// ink opacity 1 / 0.6, height 50, transparent over video with media
    /// shadow; material backing on search/profile pages.
    private func tabBar(safeBottom: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.rawValue) { item in
                Button {
                    if item == .home && tab == .home {
                        index = 0
                        Task { await model.load(channel: channel, reset: true) }
                    }
                    withAnimation(.easeOut(duration: 0.2)) { tab = item }
                } label: {
                    Text(item.title)
                        .font(.system(size: 17,
                                      weight: tab == item ? .semibold : .regular))
                        .foregroundStyle(.white.opacity(tab == item ? 1 : 0.6))
                        .shadow(color: .black.opacity(tab == .home ? 0.45 : 0),
                                radius: 3, y: 1)
                        .frame(maxWidth: .infinity, minHeight: tabBarHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, safeBottom)
        .background {
            if tab != .home {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Rectangle().fill(Color.black.opacity(0.55))
                }
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.white.opacity(0.12))
                        .frame(height: 0.5)
                }
                .environment(\.colorScheme, .dark)
                .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func homeView(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if model.items.isEmpty {
                emptyView
            } else {
                FeedPagerView(
                    items: model.items, index: $index,
                    bottomInset: tabBarHeight + safeBottom,
                    isActive: tab == .home && authorItem == nil && !showLogin,
                    onReachEnd: {
                        Task { await model.load(channel: channel, reset: false) }
                    },
                    onAuthorTap: { authorItem = $0 },
                    onSettings: { tab = .profile },
                    showToast: showToast)
            }
            topBar(safeTop: safeTop)
        }
        .frame(width: size.width, height: size.height)
    }

    /// DouDuo default top bar: headline channel tabs (bold/medium,
    /// opacity 1 / 0.62, 16x3 capsule underline, generous hit area),
    /// refresh at left, own avatar (我的) or login pill at right.
    private func topBar(safeTop: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 14) {
                    ForEach(FeedChannel.allCases.reversed(), id: \.rawValue) { item in
                        Button { switchChannel(item) } label: {
                            VStack(spacing: 3) {
                                Text(item.rawValue)
                                    .font(.headline.weight(
                                        channel == item ? .bold : .medium))
                                    .foregroundStyle(.white.opacity(
                                        channel == item ? 1 : 0.62))
                                    .lineLimit(1).fixedSize()
                                Capsule()
                                    .fill(.white)
                                    .frame(width: 16, height: 3)
                                    .opacity(channel == item ? 1 : 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Button {
                        index = 0
                        Task { await model.load(channel: channel, reset: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .medium,
                                          design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.loading)
                    Spacer()
                    if session.isLoggedIn {
                        Button { tab = .profile } label: {
                            AvatarView(url: session.avatarURL,
                                       name: session.userName, size: 22,
                                       ring: false)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 12)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button("登录") { showLogin = true }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 7)
                            .background(KSTheme.accent, in: Capsule())
                    }
                }
            }
            .mediaShadow()
            .frame(minHeight: 54)
            .padding(.horizontal, 8)

            HStack(spacing: 6) {
                if model.loading {
                    ProgressView().scaleEffect(0.65)
                        .tint(.white.opacity(0.7))
                }
                Text(statusLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                Spacer()
            }
            .mediaShadow()
            .padding(.horizontal, 16)
            if let error = model.errorText {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .mediaShadow()
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
            }
        }
        .padding(.top, safeTop + 2)
        .background(
            LinearGradient(colors: [.black.opacity(0.4), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: safeTop + 120)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
        )
    }

    private var statusLine: String {
        var line = model.statusText
        if !model.items.isEmpty {
            line += " · \(index + 1)/\(model.items.count)"
        }
        return line
    }

    private func switchChannel(_ item: FeedChannel) {
        guard item != channel else { return }
        if item == .follow && !session.isLoggedIn {
            showLogin = true
            showToast("关注流需要先登录")
            return
        }
        channel = item
        index = 0
        Task { await model.load(channel: item, reset: true) }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toast == text { toast = nil }
        }
    }

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 140)
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(.white.opacity(0.3))
                Text(model.loading ? "加载中…"
                     : (channel == .follow ? "关注流暂无内容" : "暂无视频"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                if !model.rawPreview.isEmpty {
                    Text("响应原文（前 600 字）：")
                        .font(.caption.bold())
                        .foregroundColor(.white)
                    Text(model.rawPreview)
                        .font(.caption2.monospaced())
                        .foregroundColor(.white.opacity(0.8))
                        .textSelection(.enabled)
                        .padding(8)
                        .background(Color.white.opacity(0.1))
                        .cornerRadius(8)
                }
                Button("重新请求") {
                    Task { await model.load(channel: channel, reset: true) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.loading)
            }
            .padding()
            .padding(.bottom, tabBarHeight + 24)
        }
    }
}
