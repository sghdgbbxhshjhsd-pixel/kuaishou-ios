import SwiftUI
import AVKit
import MediaPlayer
import Photos

/// Player pool + full-screen pager. v0.8: chrome/gestures are the
/// ported DouDuo components (DYRailColumn/DYMoreBubble rail,
/// PlayerGestureView UIKit gesture host, DYLikeBurst hearts,
/// DYVideoOptionsPanel, DYDanmakuEngine, DYPhotoViewer,
/// DYIslandProgressRing, DYActionHUD toasts); data ops unchanged.
@MainActor
final class PlayerPool: ObservableObject {
    private var players: [String: AVPlayer] = [:]
    private var loopObservers: [String: NSObjectProtocol] = [:]
    var rate: Float = 1.0
    var muted = false
    /// Fired when the current item ends and auto-next is on.
    var onEnded: ((String) -> Void)? = nil
    var autoNext = false

    func player(for item: FeedItem) -> AVPlayer? {
        if let existing = players[item.id] { return existing }
        guard let url = item.videoURL else { return nil }
        let player = AVPlayer(url: url)
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = true
        player.isMuted = muted
        loopObservers[item.id] = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak self, weak player] _ in
                guard let self else { return }
                if self.autoNext, let onEnded = self.onEnded {
                    onEnded(item.id)
                } else {
                    player?.seek(to: .zero)
                    player?.play()
                }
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
                player.isMuted = muted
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

    func setMuted(_ value: Bool) {
        muted = value
        for player in players.values { player.isMuted = value }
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

/// Full-screen vertical pager, DouDuo default-mode chrome: paging
/// ScrollView (PlayerGestureView leaks vertical pans to it), glass
/// rail capsule + more bubble, left-bottom info block, danmaku
/// engine layer, island progress ring in minimal mode.
struct FeedPagerView: View {
    let items: [FeedItem]
    @Binding var index: Int
    var bottomInset: CGFloat = 0
    var isActive: Bool = true
    var onReachEnd: (() -> Void)? = nil
    var onAuthorTap: ((FeedItem) -> Void)? = nil
    var onSettings: (() -> Void)? = nil
    var onEdgeBack: (() -> Void)? = nil
    var showToast: (String) -> Void = { _ in }

    @StateObject private var pool = PlayerPool()
    @StateObject private var boost = DYBoostControl()
    @ObservedObject private var session = Session.shared
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.scenePhase) private var scenePhase

    // Same @AppStorage keys DYVideoOptionsPanel writes.
    @AppStorage("ks_muted_v1") private var muted = false
    @AppStorage("ks_playback_rate_v1") private var playbackRate = 1.0
    @AppStorage("ks_bg_play_v1") private var backgroundPlay = false
    @AppStorage("ks_autoplay_v1") private var autoNext = false
    @AppStorage(DYVideoFit.preferenceKey) private var fillWidth = true
    @AppStorage(DYCameraCutout.key) private var islandRing = true

    @State private var scrollIndex: Int? = nil
    @State private var seekOffset: CGFloat = 0
    @State private var userPaused = false
    @State private var showComments = false
    @State private var showOptions = false
    @State private var photoTarget: DYPhotoViewerTarget? = nil
    @State private var likedIds: Set<String> = []
    @State private var collectedIds: Set<String> = []
    @State private var followingIds: Set<String> = []
    @State private var boostLocked = false
    @State private var pinchScale: CGFloat = 1
    @State private var showLogin = false

    private var currentItem: FeedItem? {
        items.indices.contains(index) ? items[index] : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            page(item, at: i, size: geo.size)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $scrollIndex, anchor: .top)
                .scrollIndicators(.hidden)
                .onChange(of: scrollIndex) { _, newValue in
                    if let newValue, newValue != index { index = newValue }
                }

                if abs(seekOffset) > 24 {
                    Text(seekOffset > 0 ? "快进 \(Int(abs(seekOffset) / 12)) 秒"
                                         : "快退 \(Int(abs(seekOffset) / 12)) 秒")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.black.opacity(0.6), in: Capsule())
                        .allowsHitTesting(false)
                }

                if boostLocked || playbackRate != 1.0 {
                    VStack {
                        HStack {
                            Spacer()
                            Text(boostLocked ? "2x 已锁定"
                                 : "\(String(format: "%g", playbackRate))x")
                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundColor(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.black.opacity(0.5), in: Capsule())
                                .padding(.trailing, 12)
                                .padding(.top, geo.safeAreaInsets.top + 52)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // DouDuo shows the island ring in immersive mode only.
                if islandRing && settings.uiMode == .minimal {
                    DYIslandProgressRing()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .onAppear {
            scrollIndex = index
            boost.press = { pressing in setBoost(pressing) }
            pool.onEnded = { endedId in
                guard currentItem?.id == endedId, index < items.count - 1 else {
                    if let item = currentItem { pool.seek(item: item, deltaSeconds: -1e9) }
                    syncPlayback()
                    return
                }
                withAnimation(.easeOut(duration: 0.25)) { index += 1 }
            }
            applyPreferences()
            syncPlayback()
            recordCurrent()
        }
        .onDisappear { pool.pauseAll() }
        .onChange(of: index) { _, newIndex in
            if scrollIndex != newIndex { scrollIndex = newIndex }
            userPaused = false
            boostLocked = false
            syncPlayback()
            if items.indices.contains(newIndex) {
                WatchHistory.record(items[newIndex])
            }
            if newIndex >= items.count - 4 { onReachEnd?() }
        }
        .onChange(of: items.count) { _, _ in
            if index >= items.count { index = max(0, items.count - 1) }
            syncPlayback()
            recordCurrent()
        }
        .onChange(of: isActive) { _, active in
            if active { syncPlayback() } else { pool.pauseAll() }
        }
        .onChange(of: scenePhase) { _, phase in
            // 听书模式 (backgroundPlay): keep audio going off-screen.
            if phase != .active && !backgroundPlay { pool.pauseAll() }
            if phase == .active && isActive { syncPlayback() }
        }
        .onChange(of: muted) { _, _ in applyPreferences() }
        .onChange(of: playbackRate) { _, _ in applyPreferences() }
        .onChange(of: autoNext) { _, _ in applyPreferences() }
        .sheet(isPresented: $showComments) {
            if let item = currentItem {
                CommentsView(photoId: item.id)
                    .presentationDetents([.fraction(0.62), .large])
                    .presentationDragIndicator(.visible)
                    .ksSheetCornerRadius()
            }
        }
        .sheet(isPresented: $showOptions) {
            DYVideoOptionsPanel(
                onDislike: { dislikeCurrent() },
                onSendDanmaku: { showComments = true },
                onWatchLater: { toggleWatchLater() },
                onSettings: onSettings)
                .presentationDetents([.fraction(0.55), .large])
                .presentationDragIndicator(.visible)
                .ksSheetCornerRadius()
                .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $showLogin) { LoginView() }
        .dyPhotoViewer($photoTarget)
    }

    private func page(_ item: FeedItem, at i: Int, size: CGSize) -> some View {
        VideoPageView(
            item: item,
            player: pool.player(for: item),
            isCurrent: i == index,
            userPaused: userPaused,
            liked: likedIds.contains(item.id),
            collected: collectedIds.contains(item.id),
            following: followingIds.contains(item.authorId),
            bottomInset: bottomInset,
            fillWidth: fillWidth,
            pinchScale: i == index ? pinchScale : 1,
            boost: boost,
            gestures: i == index ? gestureView(for: item) : nil,
            onLike: { Task { await toggleLike(item) } },
            onCollect: { Task { await toggleCollect(item) } },
            onComment: { showComments = true },
            onShare: { share(item) },
            onFollow: { Task { await toggleFollow(item) } },
            onAvatar: { onAuthorTap?(item) },
            moreItems: { moreItems(for: item) })
    }

    /// Ported DouDuo gesture host: tap pause / double-tap like with
    /// heart burst / side long-press 2x (slide down locks, up unlocks)
    /// / center long-press video options / horizontal seek / pinch
    /// fit-fill / left-edge back. Vertical pans leak to the pager.
    private func gestureView(for item: FeedItem) -> PlayerGestureView {
        PlayerGestureView(
            onSingleTap: {
                if item.isAtlas {
                    photoTarget = DYPhotoViewerTarget(urls: item.imageURLs, start: 0)
                } else {
                    userPaused.toggle()
                    syncPlayback()
                }
            },
            onDoubleTap: {
                if !likedIds.contains(item.id) {
                    Task { await toggleLike(item) }
                }
            },
            onLongPress: { pressing in setBoost(pressing) },
            onLongPressLock: {
                boostLocked = true
                pool.setRate(2.0, current: currentItem)
                DYActionHUD.show("2x 已锁定", icon: "lock.fill")
            },
            onLongPressUnlock: {
                boostLocked = false
                pool.setRate(Float(playbackRate), current: currentItem)
                DYActionHUD.show("已恢复 \(String(format: "%g", playbackRate))x",
                                 icon: "lock.open.fill")
            },
            onContextMenu: { showOptions = true },
            onSeekBegan: {},
            onSeekChanged: { dx, _ in seekOffset = dx },
            onSeekEnded: {
                if abs(seekOffset) > 24 {
                    pool.seek(item: item, deltaSeconds: Double(seekOffset) / 12.0)
                }
                seekOffset = 0
            },
            onEdgeChanged: { _ in },
            onEdgeEnded: { dx, velocity, _ in
                if dx > 70 || velocity > 700 { onEdgeBack?() }
            },
            verticalFirst: true,
            onPinchBegan: {},
            onPinchChanged: { pinchScale = $0 },
            onPinchEnded: { scale in
                if let fill = DYVideoFit.pinchCommit(magnitude: scale) {
                    fillWidth = fill
                    DYActionHUD.toggled(DYVideoFit.title, fill)
                }
                withAnimation(.easeOut(duration: 0.2)) { pinchScale = DYVideoFit.releasedScale }
            },
            onPinchCancelled: {
                withAnimation(.easeOut(duration: 0.2)) { pinchScale = DYVideoFit.releasedScale }
            })
    }

    /// DYMoreBubble grid (DouDuo three-column glass bubble). Every
    /// tile is wired to a real action; Douyin-only entries (私信转发/
    /// 电视) are omitted rather than faked.
    private func moreItems(for item: FeedItem) -> [DYConceptMoreItem] {
        var items: [DYConceptMoreItem] = [
            DYConceptMoreItem(id: "ks.more.save", title: "保存到相册",
                              icon: "square.and.arrow.down") {
                Task { await saveVideo(item) }
            },
            DYConceptMoreItem(id: "ks.more.watchlater", title: "稍后再看",
                              icon: "clock", isOn: WatchLater.contains(item.id),
                              closes: false) {
                _ = WatchLater.toggle(item)
            },
            DYConceptMoreItem(id: "ks.more.danmaku", title: "弹幕",
                              icon: "text.bubble", isOn: settings.danmakuOn,
                              closes: false) {
                settings.danmakuOn.toggle()
            },
            DYConceptMoreItem(id: "ks.more.ambient", title: "环境光",
                              icon: "lightbulb", isOn: settings.ambientOn,
                              closes: false) {
                settings.ambientOn.toggle()
            },
            DYConceptMoreItem(id: DYVideoFit.moreIdentifier, title: DYVideoFit.title,
                              icon: "rectangle.expand.vertical", isOn: fillWidth,
                              closes: false) {
                fillWidth.toggle()
            },
            DYConceptMoreItem(id: "ks.more.mode", title: "界面模式",
                              icon: "rectangle.on.rectangle") {
                let all = UIMode.allCases
                let next = all[(all.firstIndex(of: settings.uiMode).map { $0 + 1 } ?? 0) % all.count]
                settings.uiMode = next
                DYActionHUD.show("界面模式：\(next.rawValue)", icon: "rectangle.on.rectangle")
            },
            DYConceptMoreItem(id: "ks.more.options", title: "视频设置",
                              icon: "slider.horizontal.3") {
                showOptions = true
            },
            DYConceptMoreItem(id: "ks.more.author", title: "作者主页",
                              icon: "person.crop.circle") {
                onAuthorTap?(item)
            },
            DYConceptMoreItem(id: "ks.more.copy", title: "复制链接",
                              icon: "link") {
                share(item)
            },
        ]
        let tags = BlockedTags.tags(in: item.caption)
        if let tag = tags.first {
            items.append(DYConceptMoreItem(
                id: "ks.more.block", title: "屏蔽 #\(tag)", icon: "eye.slash") {
                BlockedTags.add(tag)
                DYActionHUD.show("已屏蔽 #\(tag)，刷新后生效", icon: "eye.slash")
            })
        }
        items.append(DYConceptMoreItem(
            id: "ks.dislike", title: "不感兴趣", icon: "hand.thumbsdown") {
            dislikeCurrent()
        })
        return items
    }

    private func dislikeCurrent() {
        guard let item = currentItem else { return }
        let tags = BlockedTags.tags(in: item.caption)
        if let tag = tags.first {
            BlockedTags.add(tag)
            DYActionHUD.show("已屏蔽 #\(tag)，刷新后生效", icon: "hand.thumbsdown")
        } else {
            DYActionHUD.show("这条没有话题标签，屏蔽不了", icon: "hand.thumbsdown")
        }
        if index < items.count - 1 {
            withAnimation(.easeOut(duration: 0.25)) { index += 1 }
        }
    }

    private func toggleWatchLater() {
        guard let item = currentItem else { return }
        let added = WatchLater.toggle(item)
        DYActionHUD.show(added ? "已加入稍后再看" : "已移出稍后再看", icon: "clock")
    }

    private func setBoost(_ pressing: Bool) {
        boost.boosting = pressing
        if pressing {
            pool.setRate(2.0, current: currentItem)
        } else if !boostLocked {
            pool.setRate(Float(playbackRate), current: currentItem)
        }
    }

    private func applyPreferences() {
        pool.setMuted(muted)
        pool.autoNext = autoNext
        if !boostLocked {
            pool.setRate(Float(playbackRate), current: currentItem)
        }
    }

    private func recordCurrent() {
        if isActive, let item = currentItem {
            WatchHistory.record(item)
        }
    }

    private func syncPlayback() {
        guard isActive, let item = currentItem else {
            if !isActive { pool.pauseAll() }
            return
        }
        pool.prepare(items: items, around: index)
        if userPaused { pool.pauseAll() }
        else { pool.playOnly(item: item) }
    }

    private func share(_ item: FeedItem) {
        UIPasteboard.general.string = "https://www.kuaishou.com/short-video/\(item.id)"
        DYActionHUD.show("视频链接已复制", icon: "link")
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
            DYActionHUD.show(cancel ? "已取消收藏" : "收藏成功", icon: "star.fill")
        } else {
            showToast("收藏失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
        }
    }

    @MainActor
    private func toggleFollow(_ item: FeedItem) async {
        guard session.isLoggedIn else { showLogin = true; return }
        guard !item.authorId.isEmpty else {
            DYActionHUD.show("这条没有作者 ID，关注不了", icon: "person.crop.circle.badge.xmark")
            return
        }
        let cancel = followingIds.contains(item.authorId)
        let resp = await KSAPI.post(
            path: "/rest/v/relation/follow",
            body: ["userId": item.authorId, "followType": cancel ? 0 : 1])
        if resp.resultCode == 1 {
            if cancel { followingIds.remove(item.authorId) }
            else { followingIds.insert(item.authorId) }
            DYActionHUD.show(cancel ? "已取消关注" : "关注成功", icon: "person.crop.circle.badge.checkmark")
        } else {
            showToast("关注失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
        }
    }

    @MainActor
    private func saveVideo(_ item: FeedItem) async {
        guard let url = item.videoURL else {
            DYActionHUD.show("这条没有视频地址", icon: "exclamationmark.triangle")
            return
        }
        DYActionHUD.show("下载中…", icon: "arrow.down.circle")
        do {
            var request = URLRequest(url: url)
            request.setValue(FeedClient.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://www.kuaishou.com/", forHTTPHeaderField: "Referer")
            let (tempURL, _) = try await URLSession.shared.download(for: request)
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                DYActionHUD.show("没有相册权限，去设置里打开", icon: "photo.badge.exclamationmark")
                return
            }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tempURL)
            }
            DYActionHUD.show("已保存到相册", icon: "checkmark.circle.fill")
        } catch {
            showToast("保存失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - One full-screen page (DouDuo default chrome)

struct VideoPageView: View {
    let item: FeedItem
    let player: AVPlayer?
    let isCurrent: Bool
    let userPaused: Bool
    let liked: Bool
    let collected: Bool
    let following: Bool
    let bottomInset: CGFloat
    var fillWidth: Bool = true
    var pinchScale: CGFloat = 1
    var boost: DYBoostControl? = nil
    var gestures: PlayerGestureView? = nil
    let onLike: () -> Void
    let onCollect: () -> Void
    let onComment: () -> Void
    let onShare: () -> Void
    let onFollow: () -> Void
    let onAvatar: () -> Void
    var moreItems: () -> [DYConceptMoreItem] = { [] }

    @ObservedObject private var settings = AppSettings.shared
    @State private var atlasIndex = 0
    @State private var photoTarget: DYPhotoViewerTarget? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if settings.ambientOn {
                    CachedImage(url: item.coverURL)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 60)
                        .opacity(0.55)
                }
                media(size: geo.size)
                    .scaleEffect(pinchScale)

                // Gesture host sits under the chrome so rail/info taps
                // land on the buttons, everything else on the gestures.
                if isCurrent, let gestures {
                    gestures
                        .frame(width: geo.size.width, height: geo.size.height)
                }

                if isCurrent && settings.danmakuOn && settings.uiMode != .minimal {
                    DanmakuOverlay(photoId: item.id, player: player)
                        .padding(.top, geo.safeAreaInsets.top + 64)
                        .frame(height: 260)
                        .frame(maxHeight: .infinity, alignment: .top)
                }

                if isCurrent && userPaused && !item.isAtlas {
                    Image(systemName: "play.fill")
                        .font(.system(size: 56))
                        .foregroundColor(.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
                        .allowsHitTesting(false)
                }

                VStack(spacing: 0) {
                    Spacer()
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black.opacity(0.65)],
                        startPoint: .top, endPoint: .bottom)
                        .frame(height: 280)
                }
                .allowsHitTesting(false)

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
                        PlaybackProgressBar(player: player, itemId: item.id)
                            .padding(.bottom, bottomInset)
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .dyPhotoViewer($photoTarget)
    }

    @ViewBuilder
    private func media(size: CGSize) -> some View {
        if item.isAtlas {
            ZStack(alignment: .bottom) {
                TabView(selection: $atlasIndex) {
                    ForEach(Array(item.imageURLs.enumerated()), id: \.offset) { i, url in
                        CachedImage(url: url, contentMode: fillWidth ? .fill : .fit)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                Text("\(atlasIndex + 1)/\(item.imageURLs.count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.black.opacity(0.5), in: Capsule())
                    .padding(.bottom, bottomInset + 76)
                    .allowsHitTesting(false)
            }
        } else if let player {
            ZStack {
                CachedImage(url: item.coverURL)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                PlayerLayerView(player: player,
                                gravity: fillWidth ? .resizeAspectFill : .resizeAspect)
                    .frame(width: size.width, height: size.height)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundColor(.orange)
                Text("这条没有可播放的视频地址")
                    .foregroundColor(.white.opacity(0.8))
            }
            .frame(width: size.width, height: size.height)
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

    /// Ported DYRailColumn: glass capsule (like/comment/collect/share,
    /// 27pt line glyphs in a 44 capsule / 54 column, count below) +
    /// standalone glass "more" circle opening DYMoreBubble.
    private var actionRail: some View {
        DYRailColumn(
            slots: [
                DYRailSlot(id: "ks.like",
                           icon: liked ? "heart.fill" : "heart",
                           text: formatCount(item.likeCount),
                           tint: liked ? KSTheme.accent : .white,
                           label: "点赞", action: onLike),
                DYRailSlot(id: "ks.comment", icon: "ellipsis.bubble",
                           text: formatCount(item.commentCount),
                           tint: .white, label: "评论", action: onComment),
                DYRailSlot(id: "ks.collect",
                           icon: collected ? "star.fill" : "star",
                           text: formatCount(item.collectCount),
                           tint: collected ? KSTheme.collectYellow : .white,
                           label: "收藏", action: onCollect),
                DYRailSlot(id: "ks.share", icon: "arrowshape.turn.up.right",
                           text: formatCount(item.shareCount),
                           tint: .white, label: "分享", action: onShare),
            ],
            tint: .white, moreID: "ks.more", more: moreItems)
    }
}

extension VideoPageView {
    /// 简洁 mode rail: bare icons, no glass capsule (DouDuo clean mode).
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
            DYMoreBubbleButton(id: "ks.more", items: moreItems) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 23, weight: .regular, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 52, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .mediaShadow()
    }

    private func cleanButton(icon: String, text: String,
                             tint: Color = .white,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 27, weight: .regular, design: .rounded))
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
    var itemId: String = ""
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
                // Feed the ported island ring / rail progress.
                DDRailProgress.shared.update(id: itemId, fraction: progress,
                                             seeking: false)
            } else {
                progress = 0
            }
        }
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspectFill

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = gravity
    }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Video grid used by author page, search results and profile lists.
/// Cell adapted from DouDuo DYGrid.cell: 3/4 cover, bottom gradient
/// with caption2 description (2 lines) over heart count.
struct VideoGridView: View {
    let items: [FeedItem]
    let onTap: (Int) -> Void

    private let columns = [GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2),
                           GridItem(.flexible(), spacing: 2)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { onTap(index) } label: { cell(item) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func cell(_ item: FeedItem) -> some View {
        Color.black.opacity(0.4)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay {
                CachedAsyncImage(url: item.coverURL, thumbnailMaxPixel: 480) { image in
                    image.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.white.opacity(0.06)
                }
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

/// Toast capsule for long diagnostic messages (short confirmations go
/// through the ported DYActionHUD instead).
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
/// Left-edge swipe (PlayerGestureView edge pan + DYEdgeBackStrip on
/// the chrome) dismisses, DouDuo style.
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
                          onEdgeBack: { dismiss() },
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
        .dyEdgeBack { dismiss() }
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
