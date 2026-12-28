import SwiftUI
import AVKit

@MainActor
final class FeedViewModel: ObservableObject {
    @Published var items: [FeedItem] = []
    @Published var loading = false
    @Published var statusText = "准备请求推荐流…"
    @Published var errorText: String? = nil
    @Published var rawPreview = ""
    private var loadedOnce = false

    func load(reset: Bool) async {
        if loading { return }
        loading = true
        defer { loading = false }
        if reset { loadedOnce = false }
        statusText = loadedOnce ? "加载更多…" : "请求 feed/hot 中…"
        let result = await FeedClient.fetchHot(continuation: loadedOnce)
        if let code = result.resultCode {
            statusText = "HTTP \(result.httpStatus ?? -1) · result=\(code) · 本批 \(result.items.count) 条 · pcursor=\(result.pcursor)"
        } else {
            statusText = "HTTP \(result.httpStatus ?? -1) · 无 result 码"
        }
        errorText = result.errorText
        rawPreview = result.rawPreview
        if reset { items = [] }
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
        if result.resultCode == 1 { loadedOnce = true }
    }
}

/// Keeps AVPlayers for the current page and its neighbours so swiping
/// starts playback instantly; everything else is released.
@MainActor
final class PlayerPool: ObservableObject {
    private var players: [String: AVPlayer] = [:]
    private var loopObservers: [String: NSObjectProtocol] = [:]

    func player(for item: FeedItem) -> AVPlayer? {
        if let existing = players[item.id] { return existing }
        guard let url = item.videoURL else { return nil }
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        loopObservers[item.id] = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
        players[item.id] = player
        return player
    }

    /// Prepare players around `index`, pause and drop the rest.
    func prepare(items: [FeedItem], around index: Int) {
        let keep = Set([index - 1, index, index + 1]
            .filter { items.indices.contains($0) }
            .map { items[$0].id })
        for (id, player) in players where !keep.contains(id) {
            player.pause()
            if let observer = loopObservers[id] {
                NotificationCenter.default.removeObserver(observer)
                loopObservers[id] = nil
            }
            players[id] = nil
        }
        for i in [index - 1, index, index + 1] where items.indices.contains(i) {
            _ = player(for: items[i])
        }
    }

    func playOnly(item: FeedItem?) {
        for (id, player) in players {
            if id == item?.id { player.play() } else { player.pause() }
        }
    }

    func pauseAll() {
        for player in players.values { player.pause() }
    }
}

// MARK: - Shared UI helpers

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
                AsyncImage(url: url) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    initial
                }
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

// MARK: - Root with bottom tab bar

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
    @StateObject private var pool = PlayerPool()
    @State private var tab: AppTab = .home
    @State private var index = 0
    @State private var dragOffset: CGFloat = 0
    @State private var userPaused = false
    @State private var showLogin = false
    @State private var showComments = false
    @State private var likedIds: Set<String> = []
    @State private var collectedIds: Set<String> = []
    @State private var toast: String? = nil
    @ObservedObject private var session = Session.shared

    /// Height reserved at the bottom for the tab bar (excluding the
    /// home-indicator safe area, which the bar itself absorbs).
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
                    SearchPlaceholderView()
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
        .task { await model.load(reset: true) }
        .onChange(of: model.items.count) { _ in
            if index >= model.items.count { index = max(0, model.items.count - 1) }
            syncPlayback()
        }
        .onChange(of: index) { _ in
            userPaused = false
            syncPlayback()
            maybeLoadMore()
        }
        .onChange(of: tab) { newTab in
            if newTab == .home {
                syncPlayback()
            } else {
                pool.pauseAll()
            }
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .sheet(isPresented: $showComments) {
            if model.items.indices.contains(index) {
                CommentsView(photoId: model.items[index].id)
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: Tab bar

    private func tabBar(safeBottom: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.rawValue) { item in
                Button {
                    if item == .home && tab == .home {
                        // Re-tapping 首页 refreshes the feed.
                        index = 0
                        Task { await model.load(reset: true) }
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

    // MARK: Home

    private func homeView(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if model.items.isEmpty {
                emptyView
            } else {
                pager(height: size.height, bottomInset: tabBarHeight + safeBottom)
            }
            topBar(safeTop: safeTop)
        }
        .frame(width: size.width, height: size.height)
    }

    private func topBar(safeTop: CGFloat) -> some View {
        VStack(spacing: 4) {
            ZStack {
                // Centered 推荐 with underline indicator.
                VStack(spacing: 5) {
                    Text("推荐")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.white)
                        .frame(width: 26, height: 3)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                }
                HStack {
                    Button {
                        index = 0
                        Task { await model.load(reset: true) }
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
            // Corner status: small, dim, but still readable for diagnosis.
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

    private func syncPlayback() {
        guard tab == .home, model.items.indices.contains(index) else { return }
        pool.prepare(items: model.items, around: index)
        if userPaused {
            pool.pauseAll()
        } else {
            pool.playOnly(item: model.items[index])
        }
    }

    private func maybeLoadMore() {
        if index >= model.items.count - 4 {
            Task { await model.load(reset: false) }
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toast == text { toast = nil }
        }
    }

    // Like/collect endpoint paths are best guesses (not in reference
    // material); result codes are toasted so misses are diagnosable.
    @MainActor
    private func toggleLike(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        let resp = await KSAPI.post(path: "/rest/v/photo/like",
                                    body: ["photoId": item.id])
        if resp.resultCode == 1 {
            if likedIds.contains(item.id) { likedIds.remove(item.id) }
            else { likedIds.insert(item.id) }
            showToast("点赞成功 result=1")
        } else {
            showToast("点赞失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(120))")
        }
    }

    @MainActor
    private func toggleCollect(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        let resp = await KSAPI.post(path: "/rest/v/photo/collect",
                                    body: ["photoId": item.id])
        if resp.resultCode == 1 {
            if collectedIds.contains(item.id) { collectedIds.remove(item.id) }
            else { collectedIds.insert(item.id) }
            showToast("收藏成功 result=1")
        } else {
            showToast("收藏失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(120))")
        }
    }

    // MARK: - Pager

    private func pager(height: CGFloat, bottomInset: CGFloat) -> some View {
        ZStack {
            ForEach([index - 1, index, index + 1].filter { model.items.indices.contains($0) },
                    id: \.self) { i in
                VideoPageView(item: model.items[i],
                              player: pool.player(for: model.items[i]),
                              isCurrent: i == index,
                              userPaused: userPaused,
                              liked: likedIds.contains(model.items[i].id),
                              collected: collectedIds.contains(model.items[i].id),
                              bottomInset: bottomInset,
                              onLike: { Task { await toggleLike(model.items[i]) } },
                              onCollect: { Task { await toggleCollect(model.items[i]) } },
                              onComment: { showComments = true },
                              onShare: { showToast("分享功能还没接，先占个位") },
                              onFollow: { showToast("关注功能还没接，先占个位") })
                    .frame(height: height)
                    .offset(y: CGFloat(i - index) * height + dragOffset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if model.items.indices.contains(index) {
                Task { await toggleLike(model.items[index]) }
            }
        }
        .onTapGesture {
            userPaused.toggle()
            syncPlayback()
        }
        .gesture(
            DragGesture(minimumDistance: 24)
                .onChanged { value in
                    var offset = value.translation.height
                    // Rubber-band at the ends.
                    if (index == 0 && offset > 0)
                        || (index == model.items.count - 1 && offset < 0) {
                        offset /= 3
                    }
                    dragOffset = offset
                }
                .onEnded { value in
                    let threshold = height * 0.18
                    let predicted = value.predictedEndTranslation.height
                    withAnimation(.easeOut(duration: 0.25)) {
                        if (dragOffset < -threshold || predicted < -height * 0.4),
                           index < model.items.count - 1 {
                            index += 1
                        } else if (dragOffset > threshold || predicted > height * 0.4),
                                  index > 0 {
                            index -= 1
                        }
                        dragOffset = 0
                    }
                }
        )
    }

    // MARK: - Empty state

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 120)
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 48))
                    .foregroundColor(.gray)
                Text(model.loading ? "加载中…" : "暂无视频")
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
                    Task { await model.load(reset: true) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.loading)
            }
            .padding()
            .padding(.bottom, tabBarHeight + 24)
        }
    }
}

// MARK: - Search / Profile placeholders

struct SearchPlaceholderView: View {
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.5))
                Text("搜索视频、用户")
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
            }
            .font(.system(size: 15))
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Color.white.opacity(0.1))
            .clipShape(Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 64)

            Spacer()
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 52))
                .foregroundColor(.white.opacity(0.25))
            Text("搜索还没接接口")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white.opacity(0.8))
            Text("先占个位，接口通了再填内容")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.45))
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

struct ProfileView: View {
    @ObservedObject private var session = Session.shared
    let onLogin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                AvatarView(url: nil,
                           name: session.isLoggedIn ? session.userName : "快",
                           size: 84)
                Text(session.isLoggedIn
                     ? (session.userName.isEmpty ? "已登录" : session.userName)
                     : "未登录")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
                Text(session.isLoggedIn ? "网页登录状态已保存" : "登录后可点赞、收藏、发评论")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))

                if session.isLoggedIn {
                    Button(role: .destructive) {
                        session.logout()
                        LoginWebView.clearWebCookies()
                    } label: {
                        Text("退出登录")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color(red: 1.0, green: 0.4, blue: 0.4))
                            .padding(.horizontal, 36).padding(.vertical, 11)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Capsule())
                    }
                } else {
                    Button(action: onLogin) {
                        Text("登录快手账号")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 36).padding(.vertical, 11)
                            .background(Color(red: 1.0, green: 0.19, blue: 0.33))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.top, 110)

            Spacer()
            Text("快手原型 v0.4.0")
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.35))
                .padding(.bottom, 90)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

// MARK: - One full-screen page

struct VideoPageView: View {
    let item: FeedItem
    let player: AVPlayer?
    let isCurrent: Bool
    let userPaused: Bool
    let liked: Bool
    let collected: Bool
    let bottomInset: CGFloat
    let onLike: () -> Void
    let onCollect: () -> Void
    let onComment: () -> Void
    let onShare: () -> Void
    let onFollow: () -> Void

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                // Cover placeholder, strictly bounded to the page size so
                // fill-mode images cannot widen the layout (v0.2 overflow).
                AsyncImage(url: item.coverURL) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.black
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()

                if let player {
                    PlayerLayerView(player: player)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundColor(.orange)
                        Text("这条没有可播放的视频地址")
                            .foregroundColor(.white.opacity(0.8))
                    }
                }

                if isCurrent && userPaused {
                    Image(systemName: "play.fill")
                        .font(.system(size: 56))
                        .foregroundColor(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
                }

                // Bottom gradient scrim for caption/rail readability.
                VStack(spacing: 0) {
                    Spacer()
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black.opacity(0.65)],
                        startPoint: .top, endPoint: .bottom)
                        .frame(height: 280)
                }
                .allowsHitTesting(false)

                // Bottom overlay: caption left (width-capped), action rail
                // right, both clear of the tab bar.
                VStack(spacing: 0) {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 8) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("@\(item.authorName)")
                                .font(.system(size: 17, weight: .bold))
                                .lineLimit(1)
                            if !item.caption.isEmpty {
                                Text(item.caption)
                                    .font(.system(size: 15))
                                    .lineSpacing(3)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: max(0, geo.size.width - 104), alignment: .leading)
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                        Spacer(minLength: 0)
                        actionRail
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .padding(.bottom, bottomInset + 16)
                }
                .foregroundColor(.white)

                // Thin playback progress line just above the tab bar.
                if isCurrent, let player {
                    VStack(spacing: 0) {
                        Spacer()
                        PlaybackProgressBar(player: player)
                            .padding(.bottom, bottomInset)
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }

    private var actionRail: some View {
        VStack(spacing: 20) {
            // Author avatar with red follow badge overlapping the bottom.
            ZStack(alignment: .bottom) {
                AvatarView(url: item.avatarURL, name: item.authorName, size: 48)
                Button(action: onFollow) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 18, height: 18)
                        .background(Color(red: 1.0, green: 0.19, blue: 0.33))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white, lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .offset(y: 9)
            }
            .padding(.bottom, 6)

            railButton(icon: "heart.fill", count: item.likeCount,
                       active: liked, activeColor: Color(red: 1.0, green: 0.19, blue: 0.33),
                       action: onLike)
            railButton(icon: "bubble.left.fill", count: item.commentCount,
                       active: false, activeColor: .white, action: onComment)
            railButton(icon: "star.fill", count: item.collectCount,
                       active: collected, activeColor: Color(red: 1.0, green: 0.78, blue: 0.15),
                       action: onCollect)
            railButton(icon: "arrowshape.turn.up.right.fill", count: item.shareCount,
                       active: false, activeColor: .white, action: onShare)
        }
        .frame(width: 60)
    }

    private func railButton(icon: String, count: String, active: Bool,
                            activeColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundColor(active ? activeColor : .white)
                    .shadow(color: .black.opacity(0.55), radius: 5, y: 1)
                let text = formatCount(count)
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                }
            }
            .frame(width: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 2pt progress line tracking the player's current time.
struct PlaybackProgressBar: View {
    let player: AVPlayer
    @State private var progress: Double = 0
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.22))
                Rectangle().fill(Color.white.opacity(0.9))
                    .frame(width: geo.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
        .frame(height: 2)
        .onReceive(timer) { _ in
            guard let item = player.currentItem else { progress = 0; return }
            let duration = item.duration.seconds
            let current = player.currentTime().seconds
            if duration.isFinite, duration > 0, current.isFinite {
                progress = current / duration
            } else {
                progress = 0
            }
        }
    }
}

/// AVPlayerLayer without system controls (VideoPlayer would show them).
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
