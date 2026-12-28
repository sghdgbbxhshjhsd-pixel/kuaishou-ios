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

struct ContentView: View {
    @StateObject private var model = FeedViewModel()
    @StateObject private var pool = PlayerPool()
    @State private var index = 0
    @State private var dragOffset: CGFloat = 0
    @State private var userPaused = false
    @State private var showLoginHint = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if model.items.isEmpty {
                    emptyView
                } else {
                    pager(height: geo.size.height)
                }
                VStack(spacing: 0) {
                    statusBar
                    Spacer()
                }
            }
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
        .alert("需要登录", isPresented: $showLoginHint) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("点赞、评论等互动需要登录，下一版再加。")
        }
    }

    private func syncPlayback() {
        guard model.items.indices.contains(index) else { return }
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

    // MARK: - Pager

    private func pager(height: CGFloat) -> some View {
        ZStack {
            ForEach([index - 1, index, index + 1].filter { model.items.indices.contains($0) },
                    id: \.self) { i in
                VideoPageView(item: model.items[i],
                              player: pool.player(for: model.items[i]),
                              isCurrent: i == index,
                              userPaused: userPaused,
                              onInteract: { showLoginHint = true })
                    .frame(height: height)
                    .offset(y: CGFloat(i - index) * height + dragOffset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .contentShape(Rectangle())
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

    // MARK: - Status bar / empty state

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.loading { ProgressView().scaleEffect(0.8).tint(.white) }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.statusText)
                    .font(.caption2.monospacedDigit())
                if let error = model.errorText {
                    Text(error).font(.caption2).foregroundColor(.red)
                }
            }
            Spacer()
            if !model.items.isEmpty {
                Text("\(index + 1)/\(model.items.count)")
                    .font(.caption2.monospacedDigit())
            }
            Button {
                index = 0
                Task { await model.load(reset: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(model.loading)
        }
        .foregroundColor(.white.opacity(0.85))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35))
    }

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 80)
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
        }
    }
}

// MARK: - One full-screen page

struct VideoPageView: View {
    let item: FeedItem
    let player: AVPlayer?
    let isCurrent: Bool
    let userPaused: Bool
    let onInteract: () -> Void

    var body: some View {
        ZStack {
            Color.black
            // Cover as placeholder until the first frame renders.
            AsyncImage(url: item.coverURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Color.black
            }
            .clipped()

            if let player {
                PlayerLayerView(player: player)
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
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 72))
                    .foregroundColor(.white.opacity(0.85))
                    .shadow(radius: 8)
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("@\(item.authorName)")
                            .font(.headline)
                        if !item.caption.isEmpty {
                            Text(item.caption)
                                .font(.subheadline)
                                .lineLimit(3)
                        }
                    }
                    .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                    Spacer()
                    VStack(spacing: 20) {
                        railButton(icon: "heart.fill", count: item.likeCount)
                        railButton(icon: "bubble.left.fill", count: item.commentCount)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 36)
            }
            .foregroundColor(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func railButton(icon: String, count: String) -> some View {
        Button(action: onInteract) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title2)
                    .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                if !count.isEmpty {
                    Text(count)
                        .font(.caption2.monospacedDigit())
                        .shadow(color: .black.opacity(0.6), radius: 4, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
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
