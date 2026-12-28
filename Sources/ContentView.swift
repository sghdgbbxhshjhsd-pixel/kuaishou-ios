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
            items = []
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
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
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
        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
    }

    private var initial: some View {
        Text(String(name.prefix(1)).isEmpty ? "快" : String(name.prefix(1)))
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundColor(.white)
    }
}

enum AppTab: Int, CaseIterable {
    case home, search, profile

    var title: String {
        switch self {
        case .home: return "首页"
        case .search: return "搜索"
        case .profile: return "我"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .profile: return "person.fill"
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

    private let tabBarHeight: CGFloat = 52

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.black.ignoresSafeArea()

                switch tab {
                case .home:
                    homeView(size: geo.size, safeTop: geo.safeAreaInsets.top,
                             safeBottom: geo.safeAreaInsets.bottom)
                case .search:
                    SearchView()
                case .profile:
                    ProfileView(onLogin: { showLogin = true })
                }

                VStack(spacing: 0) {
                    if let toast {
                        Text(toast)
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Color.black.opacity(0.75))
                            .cornerRadius(10)
                            .padding(.bottom, 12)
                    }
                    tabBar(safeBottom: geo.safeAreaInsets.bottom)
                }
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .task { await model.load(channel: .hot, reset: true) }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(item: $authorItem) { item in
            AuthorView(authorId: item.authorId, fallbackName: item.authorName,
                       fallbackAvatar: item.avatarURL)
        }
    }

    private func tabBar(safeBottom: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.rawValue) { item in
                Button {
                    if item == .home && tab == .home {
                        index = 0
                        Task { await model.load(channel: channel, reset: true) }
                    }
                    tab = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 21, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10, weight: tab == item ? .bold : .regular))
                    }
                    .foregroundColor(tab == item ? .white : .white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .frame(height: tabBarHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, safeBottom)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Color.black.opacity(0.55))
            }
            .overlay(alignment: .top) {
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
            }
        )
        .environment(\.colorScheme, .dark)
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
                    showToast: showToast)
            }
            topBar(safeTop: safeTop)
        }
        .frame(width: size.width, height: size.height)
    }

    private func topBar(safeTop: CGFloat) -> some View {
        VStack(spacing: 4) {
            ZStack {
                // 关注 / 推荐 channel switch, DouDuo-style centered tabs.
                HStack(spacing: 30) {
                    ForEach(FeedChannel.allCases.reversed(), id: \.rawValue) { item in
                        Button { switchChannel(item) } label: {
                            VStack(spacing: 5) {
                                Text(item.rawValue)
                                    .font(.system(size: 17,
                                                  weight: channel == item ? .bold : .semibold))
                                    .foregroundColor(channel == item
                                                     ? .white : .white.opacity(0.55))
                                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(channel == item ? Color.white : Color.clear)
                                    .frame(width: 26, height: 3)
                                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                            }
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
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .disabled(model.loading)
                    Spacer()
                    if session.isLoggedIn {
                        Button { tab = .profile } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "person.crop.circle.fill")
                                Text(session.userName.isEmpty ? "已登录" : session.userName)
                                    .lineLimit(1)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                            .frame(maxWidth: 110, alignment: .trailing)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button("登录") { showLogin = true }
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Color(red: 1.0, green: 0.19, blue: 0.33))
                            .clipShape(Capsule())
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                    }
                }
            }
            HStack(spacing: 6) {
                if model.loading {
                    ProgressView().scaleEffect(0.65).tint(.white.opacity(0.7))
                }
                Text(statusLine)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                Spacer()
            }
            if let error = model.errorText {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 1.0, green: 0.45, blue: 0.45))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, safeTop + 6)
        .background(
            LinearGradient(colors: [.black.opacity(0.45), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: safeTop + 110)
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
                    .font(.system(size: 48))
                    .foregroundColor(.gray)
                Text(model.loading ? "加载中…"
                     : (channel == .follow ? "关注流暂无内容" : "暂无视频"))
                    .foregroundColor(.gray)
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
