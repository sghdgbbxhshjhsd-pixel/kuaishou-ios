import SwiftUI
import AVKit
import MediaPlayer
import Photos

@MainActor
final class PlayerPool: ObservableObject {
    private var players: [String: AVPlayer] = [:]
    private var loopObservers: [String: NSObjectProtocol] = [:]
    var rate: Float = 1.0

    func player(for item: FeedItem) -> AVPlayer? {
        if let existing = players[item.id] { return existing }
        guard let url = item.videoURL else { return nil }
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = true
        loopObservers[item.id] = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak player] _ in
                player?.seek(to: .zero)
                player?.play()
            }
        players[item.id] = player
        return player
    }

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
            if id == item?.id {
                player.rate = rate
                player.play()
            } else {
                player.pause()
            }
        }
        if let item { updateNowPlaying(item) }
    }

    func pauseAll() {
        for player in players.values { player.pause() }
    }

    func setRate(_ newRate: Float, current: FeedItem?) {
        rate = newRate
        if let current, let player = players[current.id], player.rate != 0 {
            player.rate = newRate
        }
    }

    func seek(item: FeedItem, deltaSeconds: Double) {
        guard let player = players[item.id] else { return }
        let target = max(0, player.currentTime().seconds + deltaSeconds)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    private func updateNowPlaying(_ item: FeedItem) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.caption.isEmpty ? "快手视频" : item.caption,
            MPMediaItemPropertyArtist: item.authorName,
        ]
        if let player = players[item.id], let current = player.currentItem {
            let duration = current.duration.seconds
            if duration.isFinite, duration > 0 {
                info[MPMediaItemPropertyPlaybackDuration] = duration
            }
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] =
                player.currentTime().seconds
            info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

/// Full-screen vertical pager with DouDuo-style overlay and gestures:
/// swipe up/down to change video, tap pause, double-tap like with heart
/// burst, long-press 2x, horizontal drag to seek.
struct FeedPagerView: View {
    let items: [FeedItem]
    @Binding var index: Int
    var bottomInset: CGFloat = 0
    var isActive: Bool = true
    var onReachEnd: (() -> Void)? = nil
    var onAuthorTap: ((FeedItem) -> Void)? = nil
    var showToast: (String) -> Void = { _ in }

    @StateObject private var pool = PlayerPool()
    @ObservedObject private var session = Session.shared
    @State private var dragOffset: CGFloat = 0
    @State private var seekOffset: CGFloat = 0
    @State private var userPaused = false
    @State private var showComments = false
    @State private var likedIds: Set<String> = []
    @State private var collectedIds: Set<String> = []
    @State private var followingIds: Set<String> = []
    @State private var heartBurst = false
    @State private var rate: Float = 1.0
    @State private var showLogin = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                ForEach([index - 1, index, index + 1]
                            .filter { items.indices.contains($0) }, id: \.self) { i in
                    VideoPageView(
                        item: items[i],
                        player: pool.player(for: items[i]),
                        isCurrent: i == index,
                        userPaused: userPaused,
                        liked: likedIds.contains(items[i].id),
                        collected: collectedIds.contains(items[i].id),
                        following: followingIds.contains(items[i].authorId),
                        bottomInset: bottomInset,
                        onLike: { Task { await toggleLike(items[i]) } },
                        onCollect: { Task { await toggleCollect(items[i]) } },
                        onComment: { showComments = true },
                        onShare: { share(items[i]) },
                        onFollow: { Task { await toggleFollow(items[i]) } },
                        onAvatar: { onAuthorTap?(items[i]) },
                        onSave: { Task { await saveVideo(items[i]) } },
                        rate: rate,
                        onRate: { setRate($0) },
                        showToast: showToast)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .offset(y: CGFloat(i - index) * geo.size.height + dragOffset)
                }

                if heartBurst {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 96))
                        .foregroundColor(Color(red: 1.0, green: 0.19, blue: 0.33))
                        .shadow(color: .black.opacity(0.4), radius: 12, y: 2)
                        .scaleEffect(heartBurst ? 1.0 : 0.4)
                        .opacity(heartBurst ? 1 : 0)
                        .allowsHitTesting(false)
                }

                if abs(seekOffset) > 24 {
                    Text(seekOffset > 0 ? "快进 \(Int(abs(seekOffset) / 12)) 秒"
                                         : "快退 \(Int(abs(seekOffset) / 12)) 秒")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                }

                if rate != 1.0 {
                    VStack {
                        HStack {
                            Spacer()
                            Text("\(String(format: "%g", rate))x")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.black.opacity(0.5))
                                .clipShape(Capsule())
                                .padding(.trailing, 12)
                                .padding(.top, geo.safeAreaInsets.top + 52)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard items.indices.contains(index) else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                    heartBurst = true
                }
                Task {
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    withAnimation(.easeOut(duration: 0.25)) { heartBurst = false }
                }
                if !likedIds.contains(items[index].id) {
                    Task { await toggleLike(items[index]) }
                }
            }
            .onTapGesture {
                userPaused.toggle()
                syncPlayback()
            }
            .onLongPressGesture(minimumDuration: 0.45, pressing: { pressing in
                guard items.indices.contains(index) else { return }
                if pressing {
                    pool.setRate(2.0, current: items[index])
                } else {
                    pool.setRate(rate, current: items[index])
                }
            }, perform: {})
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onChanged { value in
                        if abs(value.translation.width) > abs(value.translation.height) * 1.4 {
                            seekOffset = value.translation.width
                            dragOffset = 0
                        } else {
                            seekOffset = 0
                            var offset = value.translation.height
                            if (index == 0 && offset > 0)
                                || (index == items.count - 1 && offset < 0) {
                                offset /= 3
                            }
                            dragOffset = offset
                        }
                    }
                    .onEnded { value in
                        if abs(seekOffset) > 24, items.indices.contains(index) {
                            pool.seek(item: items[index],
                                      deltaSeconds: Double(seekOffset) / 12.0)
                            seekOffset = 0
                            return
                        }
                        seekOffset = 0
                        let height = geo.size.height
                        let threshold = height * 0.18
                        let predicted = value.predictedEndTranslation.height
                        withAnimation(.easeOut(duration: 0.25)) {
                            if (dragOffset < -threshold || predicted < -height * 0.4),
                               index < items.count - 1 {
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
        .onAppear {
            syncPlayback()
            recordCurrent()
        }
        .onDisappear { pool.pauseAll() }
        .onChange(of: index) { _ in
            userPaused = false
            syncPlayback()
            if items.indices.contains(index) {
                WatchHistory.record(items[index])
            }
            if index >= items.count - 4 { onReachEnd?() }
        }
        .onChange(of: items.count) { _ in
            if index >= items.count { index = max(0, items.count - 1) }
            syncPlayback()
            // First loaded item counts as watched too (previously only
            // index changes recorded, so the first video never landed
            // in 历史).
            recordCurrent()
        }
        .onChange(of: isActive) { active in
            if active { syncPlayback() } else { pool.pauseAll() }
        }
        .sheet(isPresented: $showComments) {
            if items.indices.contains(index) {
                CommentsView(photoId: items[index].id)
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
                    .ksSheetCornerRadius()
            }
        }
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    private func recordCurrent() {
        if isActive, items.indices.contains(index) {
            WatchHistory.record(items[index])
        }
    }

    private func syncPlayback() {
        guard isActive, items.indices.contains(index) else {
            if !isActive { pool.pauseAll() }
            return
        }
        pool.prepare(items: items, around: index)
        if userPaused { pool.pauseAll() }
        else { pool.playOnly(item: items[index]) }
    }

    private func setRate(_ newRate: Float) {
        rate = newRate
        if items.indices.contains(index) {
            pool.setRate(newRate, current: items[index])
        }
        showToast("倍速 \(String(format: "%g", newRate))x")
    }

    private func share(_ item: FeedItem) {
        let text = "https://www.kuaishou.com/short-video/\(item.id)"
        UIPasteboard.general.string = text
        showToast("视频链接已复制")
    }

    @MainActor
    private func toggleLike(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        let cancel = likedIds.contains(item.id)
        let resp = await KSAPI.post(
            path: cancel ? "/rest/v/photo/like/cancel" : "/rest/v/photo/like",
            body: ["photoId": item.id])
        if resp.resultCode == 1 {
            if cancel { likedIds.remove(item.id) } else { likedIds.insert(item.id) }
        } else {
            showToast("点赞失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
        }
    }

    @MainActor
    private func toggleCollect(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        let cancel = collectedIds.contains(item.id)
        let resp = await KSAPI.post(
            path: cancel ? "/rest/v/collect/cancel" : "/rest/v/photo/collect",
            body: ["photoId": item.id])
        if resp.resultCode == 1 {
            if cancel { collectedIds.remove(item.id) } else { collectedIds.insert(item.id) }
            showToast(cancel ? "已取消收藏" : "收藏成功")
        } else {
            showToast("收藏失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
        }
    }

    @MainActor
    private func toggleFollow(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        guard !item.authorId.isEmpty else {
            showToast("这条没有作者 ID，关注不了")
            return
        }
        let cancel = followingIds.contains(item.authorId)
        let resp = await KSAPI.post(
            path: "/rest/v/relation/follow",
            body: ["userId": item.authorId, "followType": cancel ? 0 : 1])
        if resp.resultCode == 1 {
            if cancel { followingIds.remove(item.authorId) }
            else { followingIds.insert(item.authorId) }
            showToast(cancel ? "已取消关注" : "关注成功")
        } else {
            showToast("关注失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
        }
    }

    @MainActor
    private func saveVideo(_ item: FeedItem) async {
        guard let url = item.videoURL else {
            showToast("这条没有视频地址")
            return
        }
        showToast("下载中…")
        do {
            var request = URLRequest(url: url)
            request.setValue(FeedClient.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://www.kuaishou.com/", forHTTPHeaderField: "Referer")
            let (tempURL, _) = try await URLSession.shared.download(for: request)
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                showToast("没有相册权限，去设置里打开")
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tempURL)
            }
            showToast("已保存到相册")
        } catch {
            showToast("保存失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - One full-screen page (DouDuo-style overlay)

struct VideoPageView: View {
    let item: FeedItem
    let player: AVPlayer?
    let isCurrent: Bool
    let userPaused: Bool
    let liked: Bool
    let collected: Bool
    let following: Bool
    let bottomInset: CGFloat
    let onLike: () -> Void
    let onCollect: () -> Void
    let onComment: () -> Void
    let onShare: () -> Void
    let onFollow: () -> Void
    let onAvatar: () -> Void
    let onSave: () -> Void
    let rate: Float
    let onRate: (Float) -> Void
    var showToast: (String) -> Void = { _ in }

    @ObservedObject private var settings = AppSettings.shared
    @State private var atlasIndex = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if settings.ambientOn {
                    // Ambient light: blurred cover fills the surround.
                    CachedImage(url: item.coverURL)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 60)
                        .opacity(0.55)
                }
                CachedImage(url: item.coverURL)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()

                if item.isAtlas {
                    TabView(selection: $atlasIndex) {
                        ForEach(Array(item.imageURLs.enumerated()),
                                id: \.offset) { i, url in
                            CachedImage(url: url)
                                .frame(width: geo.size.width,
                                       height: geo.size.height)
                                .clipped()
                                .tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    VStack {
                        Spacer()
                        Text("\(atlasIndex + 1)/\(item.imageURLs.count)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.black.opacity(0.5),
                                        in: Capsule())
                            .padding(.bottom, bottomInset + 76)
                    }
                    .allowsHitTesting(false)
                } else if let player {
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

                if isCurrent && settings.danmakuOn
                    && settings.uiMode != .minimal {
                    DanmakuOverlay(photoId: item.id)
                        .padding(.top, geo.safeAreaInsets.top + 64)
                        .frame(height: 190)
                        .frame(maxHeight: .infinity, alignment: .top)
                }

                if isCurrent && userPaused && !item.isAtlas {
                    Image(systemName: "play.fill")
                        .font(.system(size: 56))
                        .foregroundColor(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
                }

                VStack(spacing: 0) {
                    Spacer()
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black.opacity(0.65)],
                        startPoint: .top, endPoint: .bottom)
                        .frame(height: 280)
                }
                .allowsHitTesting(false)

                // DouDuo default chrome: bottom-left info block (avatar +
                // name row, expandable caption) and a glass-capsule action
                // rail on the right, bottom-aligned with the info block.
                VStack(spacing: 0) {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 8) {
                        if settings.uiMode != .minimal {
                            infoBlock
                                .frame(maxWidth: max(0, geo.size.width - 96),
                                       alignment: .leading)
                        }
                        Spacer(minLength: 0)
                        if settings.uiMode == .standard {
                            actionRail
                        } else if settings.uiMode == .clean {
                            cleanRail
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 9)
                    .padding(.bottom, bottomInset + 14)
                }
                .foregroundColor(.white)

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

    /// DouDuo info(): 34 avatar with follow badge + subheadline semibold
    /// name, expandable 1-line caption below, media shadow.
    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    Button(action: onAvatar) {
                        AvatarView(url: item.avatarURL, name: item.authorName,
                                   size: 34, ring: true)
                    }
                    .buttonStyle(.plain)
                    Button(action: onFollow) {
                        KSFollowMark(followed: following)
                            .padding(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: 9, y: 9)
                }
                Button(action: onAvatar) {
                    Text(item.authorName.isEmpty ? "快手用户" : item.authorName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }
            if !item.caption.isEmpty {
                KSExpandableCaption(text: item.caption)
            }
        }
        .mediaShadow()
    }

    /// DouDuo actions(): glass capsule (like/comment/collect/share, line
    /// icons, count below) + standalone glass "more" circle, group
    /// spacing 12.
    private var actionRail: some View {
        VStack(spacing: KSTheme.actionGroupSpacing) {
            KSRailCapsule(slots: [
                KSRailSlot(id: "like",
                           icon: liked ? "heart.fill" : "heart",
                           text: formatCount(item.likeCount),
                           tint: liked ? KSTheme.accent : .white,
                           action: onLike),
                KSRailSlot(id: "comment", icon: "ellipsis.bubble",
                           text: formatCount(item.commentCount),
                           action: onComment),
                KSRailSlot(id: "collect",
                           icon: collected ? "star.fill" : "star",
                           text: formatCount(item.collectCount),
                           tint: collected ? KSTheme.collectYellow : .white,
                           action: onCollect),
                KSRailSlot(id: "share", icon: "arrowshape.turn.up.right",
                           text: formatCount(item.shareCount),
                           action: onShare),
            ])
            Menu {
                ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Button {
                        onRate(value)
                    } label: {
                        Label("\(String(format: "%g", value))x",
                              systemImage: rate == value ? "checkmark" : "gauge")
                    }
                }
                Divider()
                Button {
                    let added = WatchLater.toggle(item)
                    showToast(added ? "已加入稍后再看" : "已移出稍后再看")
                } label: {
                    Label(WatchLater.contains(item.id)
                            ? "移出稍后再看" : "稍后再看",
                          systemImage: "clock")
                }
                Button(action: onSave) {
                    Label("保存到相册", systemImage: "square.and.arrow.down")
                }
                Button(action: onAvatar) {
                    Label("作者主页", systemImage: "person.crop.circle")
                }
                Menu {
                    ForEach(BlockedTags.tags(in: item.caption), id: \.self) { tag in
                        Button {
                            BlockedTags.add(tag)
                            showToast("已屏蔽 #\(tag)，刷新后生效")
                        } label: {
                            Label("屏蔽 #\(tag)", systemImage: "eye.slash")
                        }
                    }
                    if BlockedTags.tags(in: item.caption).isEmpty {
                        Text("这条没有话题标签")
                    }
                } label: {
                    Label("按标签屏蔽", systemImage: "eye.slash")
                }
                Divider()
                Button {
                    settings.danmakuOn.toggle()
                    showToast(settings.danmakuOn ? "弹幕开" : "弹幕关")
                } label: {
                    Label(settings.danmakuOn ? "关闭弹幕" : "开启弹幕",
                          systemImage: "text.bubble")
                }
                Menu {
                    ForEach(UIMode.allCases, id: \.rawValue) { mode in
                        Button {
                            settings.uiMode = mode
                        } label: {
                            Label(mode.rawValue,
                                  systemImage: settings.uiMode == mode
                                    ? "checkmark" : "rectangle")
                        }
                    }
                } label: {
                    Label("界面模式", systemImage: "rectangle.on.rectangle")
                }
            } label: {
                KSRailMoreLabel()
            }
        }
        .mediaShadow()
    }
}

extension VideoPageView {
    /// 简洁 mode rail: bare icons, no glass capsule.
    var cleanRail: some View {
        VStack(spacing: 20) {
            cleanButton(icon: liked ? "heart.fill" : "heart",
                        text: formatCount(item.likeCount),
                        tint: liked ? KSTheme.accent : .white,
                        action: onLike)
            cleanButton(icon: "ellipsis.bubble",
                        text: formatCount(item.commentCount),
                        action: onComment)
            cleanButton(icon: collected ? "star.fill" : "star",
                        text: formatCount(item.collectCount),
                        tint: collected ? KSTheme.collectYellow : .white,
                        action: onCollect)
            cleanButton(icon: "arrowshape.turn.up.right",
                        text: formatCount(item.shareCount),
                        action: onShare)
        }
        .mediaShadow()
    }

    private func cleanButton(icon: String, text: String,
                             tint: Color = .white,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 27, weight: .regular,
                                  design: .rounded))
                if !text.isEmpty {
                    Text(text)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
            }
            .foregroundStyle(tint)
            .frame(width: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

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

/// Video grid used by author page, search results and profile lists.
/// Cell adapted from DouDuo DYGrid.cell: 3/4 cover, bottom gradient with
/// caption2 description (2 lines) over heart count.
struct VideoGridView: View {
    let items: [FeedItem]
    let onTap: (Int) -> Void

    private let columns = [GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { onTap(index) } label: {
                    cell(item)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func cell(_ item: FeedItem) -> some View {
        Color.black.opacity(0.4)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                CachedImage(url: item.coverURL)
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    if !item.caption.isEmpty {
                        Text(item.caption)
                            .font(.caption2)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Label(formatCount(item.likeCount), systemImage: "heart")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.8), radius: 2)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .top, endPoint: .bottom))
            }
            .clipped()
            .contentShape(Rectangle())
    }
}

/// Toast capsule shared by feed and pager sheet.
struct KSToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.white)
            .lineLimit(3)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Color.black.opacity(0.45), in: Capsule())
            .environment(\.colorScheme, .dark)
            .shadow(color: .black.opacity(0.3), radius: 10, y: 4)
            .padding(.horizontal, 24)
    }
}

/// Full-screen pager presented over grids (search/author/profile).
struct PagerSheetView: View {
    let items: [FeedItem]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss
    @State private var toast: String? = nil
    @State private var authorItem: FeedItem? = nil

    var body: some View {
        ZStack(alignment: .topLeading) {
            FeedPagerView(items: items, index: $index,
                          bottomInset: 24,
                          onAuthorTap: { authorItem = $0 },
                          showToast: showToast)
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .ksGlassCircle()
            }
            .buttonStyle(.plain)
            .mediaShadow()
            .padding(.leading, 12)
            .padding(.top, 54)
            if let toast {
                VStack {
                    Spacer()
                    KSToastView(text: toast)
                        .padding(.bottom, 48)
                }
                .frame(maxWidth: .infinity)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .animation(.snappy(duration: 0.25), value: toast)
        .sheet(item: $authorItem) { item in
            AuthorView(authorId: item.authorId, fallbackName: item.authorName,
                       fallbackAvatar: item.avatarURL)
                .ksSheetCornerRadius()
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if toast == text { toast = nil }
        }
    }
}
