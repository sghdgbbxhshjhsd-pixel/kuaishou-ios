import SwiftUI

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var videos: [FeedItem] = []
    @Published var users: [AuthorInfo] = []
    @Published var hotWords: [String] = []
    @Published var status = ""
    @Published var loading = false
    private var videoCursor = ""
    private var userCursor = ""
    private(set) var keyword = ""

    func loadHot() async {
        if hotWords.isEmpty {
            hotWords = await FeedClient.hotSearchWords()
        }
    }

    func search(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !loading else { return }
        keyword = trimmed
        loading = true
        defer { loading = false }
        videoCursor = ""
        userCursor = ""
        status = "搜索中…"
        async let videoResult = FeedClient.searchFeed(keyword: trimmed, pcursor: "")
        async let userResult = FeedClient.searchUsers(keyword: trimmed, pcursor: "")
        let videos = await videoResult
        let users = await userResult
        self.videos = videos.items
        videoCursor = videos.pcursor
        self.users = users.users
        userCursor = users.pcursor
        status = "视频 result=\(videos.resultCode.map(String.init) ?? "?") \(videos.items.count) 条"
            + " · 用户 result=\(users.resultCode.map(String.init) ?? "?") \(users.users.count) 个"
        if videos.resultCode != 1 {
            status += "｜\(videos.rawPreview.prefix(160))"
        }
    }

    func loadMoreVideos() async {
        guard !loading, !keyword.isEmpty else { return }
        loading = true
        defer { loading = false }
        let result = await FeedClient.searchFeed(
            keyword: keyword, pcursor: videoCursor.isEmpty ? "1" : videoCursor)
        let existing = Set(videos.map(\.id))
        videos += result.items.filter { !existing.contains($0.id) }
        videoCursor = result.pcursor
        status = "视频 result=\(result.resultCode.map(String.init) ?? "?") · 共 \(videos.count) 条"
    }
}

struct SearchView: View {
    @StateObject private var model = SearchViewModel()
    @State private var text = ""
    @State private var segment = 0  // 0 视频 1 用户
    @State private var pagerIndex: Int? = nil
    @State private var author: AuthorInfo? = nil
    @FocusState private var focused: Bool
    private var history: [String] {
        UserDefaults.standard.stringArray(forKey: "ks_search_history") ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.white.opacity(0.5))
                    TextField("搜索视频、用户", text: $text)
                        .foregroundColor(.white)
                        .submitLabel(.search)
                        .focused($focused)
                        .onSubmit { submit(text) }
                    if !text.isEmpty {
                        Button { text = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.white.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .font(.system(size: 15))
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(Color.white.opacity(0.1))
                .clipShape(Capsule())
                Button("搜索") { submit(text) }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(red: 1.0, green: 0.35, blue: 0.45))
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 60)

            if model.keyword.isEmpty {
                idleContent
            } else {
                resultContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .task { await model.loadHot() }
        .fullScreenCover(item: Binding(
            get: { pagerIndex.map { PagerSelection(index: $0) } },
            set: { pagerIndex = $0?.index })) { selection in
            PagerSheetView(items: model.videos, index: selection.index)
        }
        .sheet(item: $author) { user in
            AuthorView(authorId: user.id, fallbackName: user.name,
                       fallbackAvatar: user.avatarURL)
        }
    }

    private var idleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !history.isEmpty {
                    sectionTitle("搜索历史")
                    FlowChips(words: history) { submit($0) }
                }
                sectionTitle("热搜")
                if model.hotWords.isEmpty {
                    Text("热搜接口没返回（result 码在搜索后状态里看），直接输关键词搜")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.45))
                } else {
                    ForEach(Array(model.hotWords.enumerated()), id: \.offset) { i, word in
                        Button { submit(word) } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)")
                                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                                    .foregroundColor(i < 3
                                        ? Color(red: 1.0, green: 0.35, blue: 0.45)
                                        : .white.opacity(0.5))
                                    .frame(width: 24)
                                Text(word)
                                    .font(.system(size: 15))
                                    .foregroundColor(.white)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 110)
        }
    }

    private var resultContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 28) {
                segmentButton("视频", tag: 0)
                segmentButton("用户", tag: 1)
                Spacer()
                if model.loading { ProgressView().tint(.white).scaleEffect(0.8) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            Text(model.status)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

            ScrollView {
                if segment == 0 {
                    if model.videos.isEmpty && !model.loading {
                        emptyHint("没搜到视频，看上方 result 码")
                    } else {
                        VideoGridView(items: model.videos) { pagerIndex = $0 }
                        Button("加载更多") {
                            Task { await model.loadMoreVideos() }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.8))
                        .padding(.vertical, 18)
                    }
                } else {
                    if model.users.isEmpty && !model.loading {
                        emptyHint("没搜到用户，看上方 result 码")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(model.users) { user in
                                Button { author = user } label: {
                                    HStack(spacing: 12) {
                                        AvatarView(url: user.avatarURL,
                                                   name: user.name, size: 48)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(user.name)
                                                .font(.system(size: 16, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)
                                            Text(userLine(user))
                                                .font(.system(size: 12))
                                                .foregroundColor(.white.opacity(0.5))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(.white.opacity(0.35))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Spacer(minLength: 110)
            }
        }
    }

    private func userLine(_ user: AuthorInfo) -> String {
        var parts: [String] = []
        if !user.fanCount.isEmpty { parts.append("粉丝 \(formatCount(user.fanCount))") }
        if !user.description.isEmpty { parts.append(user.description) }
        return parts.joined(separator: " · ")
    }

    private func segmentButton(_ title: String, tag: Int) -> some View {
        Button { segment = tag } label: {
            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 16,
                                  weight: segment == tag ? .bold : .regular))
                    .foregroundColor(segment == tag ? .white : .white.opacity(0.5))
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(segment == tag
                          ? Color(red: 1.0, green: 0.19, blue: 0.33)
                          : Color.clear)
                    .frame(width: 24, height: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(.white)
    }

    private func emptyHint(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 38))
                .foregroundColor(.white.opacity(0.25))
            Text(text)
                .foregroundColor(.white.opacity(0.6))
        }
        .padding(.vertical, 70)
    }

    private func submit(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        text = trimmed
        focused = false
        var saved = history.filter { $0 != trimmed }
        saved.insert(trimmed, at: 0)
        UserDefaults.standard.set(Array(saved.prefix(12)),
                                  forKey: "ks_search_history")
        Task { await model.search(trimmed) }
    }
}

struct FlowChips: View {
    let words: [String]
    let onTap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)],
                  alignment: .leading, spacing: 10) {
            ForEach(words, id: \.self) { word in
                Button { onTap(word) } label: {
                    Text(word)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(1)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
