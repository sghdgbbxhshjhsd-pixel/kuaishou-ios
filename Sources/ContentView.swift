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

struct ContentView: View {
    @StateObject private var model = FeedViewModel()
    @State private var playing: FeedItem? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                if model.items.isEmpty {
                    emptyView
                } else {
                    feedList
                }
            }
            .navigationTitle("快手原型")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await model.load(reset: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(model.loading)
                }
            }
            .task { await model.load(reset: true) }
            .sheet(item: $playing) { item in
                PlayerView(item: item)
            }
        }
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if model.loading { ProgressView().scaleEffect(0.8) }
                Text(model.statusText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                Spacer()
                Text("共 \(model.items.count) 条")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if let error = model.errorText {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08))
    }

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Spacer(minLength: 60)
                Image(systemName: "play.rectangle.on.rectangle")
                    .font(.system(size: 48))
                    .foregroundColor(.secondary)
                Text(model.loading ? "加载中…" : "暂无视频")
                    .foregroundColor(.secondary)
                if !model.rawPreview.isEmpty {
                    Text("响应原文（前 600 字）：")
                        .font(.caption.bold())
                    Text(model.rawPreview)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .padding(8)
                        .background(Color.secondary.opacity(0.08))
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

    private var feedList: some View {
        List {
            ForEach(model.items) { item in
                Button {
                    playing = item
                } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: item.coverURL) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Color.secondary.opacity(0.2)
                        }
                        .frame(width: 72, height: 96)
                        .cornerRadius(8)
                        .clipped()

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.caption.isEmpty ? "（无标题）" : item.caption)
                                .font(.subheadline)
                                .foregroundColor(.primary)
                                .lineLimit(3)
                            Text(item.authorName)
                                .font(.caption)
                                .foregroundColor(.secondary)
                            if !item.likeCount.isEmpty {
                                Label(item.likeCount, systemImage: "heart")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundColor(.orange)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button {
                Task { await model.load(reset: false) }
            } label: {
                HStack {
                    Spacer()
                    if model.loading { ProgressView() }
                    Text(model.loading ? "加载中…" : "加载更多")
                    Spacer()
                }
            }
            .disabled(model.loading)
        }
        .listStyle(.plain)
        .refreshable { await model.load(reset: true) }
    }
}

struct PlayerView: View {
    let item: FeedItem
    @State private var player: AVPlayer? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("关闭") { dismiss() }
                Spacer()
                Text(item.authorName)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            .padding()
            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundColor(.orange)
                    Text("这条没有可播放的视频地址")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(item.caption)
                .font(.subheadline)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            if let url = item.videoURL {
                let p = AVPlayer(url: url)
                player = p
                p.play()
            }
        }
        .onDisappear { player?.pause() }
    }
}
