import SwiftUI

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var videos: [FeedItem] = []
    @Published var users: [AuthorInfo] = []
    @Published var hotWords: [String] = []
    @Published var status = ""
    @Published var rawPreview = ""
    @Published var failed = false
    @Published var loading = false
    private var videoCursor = ""
    private var userCursor = ""
    private var searchSessionId = ""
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
        searchSessionId = videos.searchSessionId
        self.users = users.users
        userCursor = users.pcursor
        status = "视频 result=\(videos.resultCode.map(String.init) ?? "?") \(videos.items.count) 条"
            + " · 用户 result=\(users.resultCode.map(String.init) ?? "?") \(users.users.count) 个"
        failed = videos.resultCode != 1
        rawPreview = failed ? videos.rawPreview : ""
    }

    func loadMoreVideos() async {
        guard !loading, !keyword.isEmpty else { return }
        loading = true
        defer { loading = false }
        let result = await FeedClient.searchFeed(
            keyword: keyword, pcursor: videoCursor.isEmpty ? "1" : videoCursor,
            searchSessionId: searchSessionId)
        if !result.searchSessionId.isEmpty {
            searchSessionId = result.searchSessionId
        }
        let existing = Set(videos.map(\.id))
        videos += result.items.filter { !existing.contains($0.id) }
        videoCursor = result.pcursor
        status = "视频 result=\(result.resultCode.map(String.init) ?? "?") · 共 \(videos.count) 条"
    }
}

/// Search page, DouDuo DYSearchScreen metrics: 38-high capsule field
/// (white 0.12), subheadline semibold 搜索 button, history chips,
/// DYSearchTabBar result tabs, DYSearchUserRow user rows.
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
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.6))
                        .fixedSize()
                    TextField("", text: $text,
                              prompt: Text("搜索视频、用户")
                                  .foregroundColor(.white.opacity(0.45)))
                        .font(.body)
                        .foregroundStyle(.white)
                        .submitLabel(.search)
                        .focused($focused)
                        .onSubmit { submit(text) }
                    if !text.isEmpty {
                        Button { text = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                Button("搜索") { submit(text) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 20)
            .padding(.top, 60)
            .padding(.bottom, 12)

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
                .ksSheetCornerRadius()
        }
    }

    private var idleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !history.isEmpty {
                    HStack {
                        Text("搜索历史")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("清空") {
                            UserDefaults.standard.removeObject(
                                forKey: "ks_search_history")
                            text = text  // force refresh of history list
                        }
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    FlowChips(words: history) { submit($0) }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }
                Text("热搜")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.top, 24)
                    .padding(.bottom, 6)
                if model.hotWords.isEmpty {
                    Text("热搜接口没返回（result 码在搜索后状态里看），直接输关键词搜")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.horizontal, 20)
                } else {
                    ForEach(Array(model.hotWords.enumerated()),
                            id: \.offset) { i, word in
                        Button { submit(word) } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)")
                                    .font(.subheadline.weight(.bold)
                                        .monospacedDigit())
                                    .foregroundStyle(i < 3
                                        ? KSTheme.accent
                                        : .white.opacity(0.5))
                                    .frame(width: 24)
                                Text(word)
                                    .font(.body)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 110)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var resultContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 26) {
                segmentButton("视频", tag: 0)
                segmentButton("用户", tag: 1)
                Spacer()
                if model.loading {
                    ProgressView().tint(.white).scaleEffect(0.8)
                }
            }
            .padding(.horizontal, 20)

            KSDiagnosticView(status: model.status,
                             rawPreview: model.rawPreview,
                             failed: model.failed)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

            ScrollView {
                if segment == 0 {
                    if model.videos.isEmpty && !model.loading {
                        KSEmptyState(icon: "magnifyingglass",
                                     text: "没搜到视频，看上方 result 码")
                    } else {
                        VideoGridView(items: model.videos) { pagerIndex = $0 }
                        if !model.videos.isEmpty {
                            Button("加载更多") {
                                Task { await model.loadMoreVideos() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.vertical, 18)
                        }
                    }
                } else {
                    if model.users.isEmpty && !model.loading {
                        KSEmptyState(icon: "person.2",
                                     text: "没搜到用户，看上方 result 码")
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(model.users) { user in
                                Button { author = user } label: {
                                    userRow(user)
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

    /// DouDuo DYSearchUserRow: 56 avatar, body semibold name, caption lines.
    private func userRow(_ user: AuthorInfo) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: user.avatarURL, name: user.name,
                       size: 56, ring: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(user.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !user.fanCount.isEmpty {
                    Text("粉丝 \(formatCount(user.fanCount))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                if !user.description.isEmpty {
                    Text(user.description)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// DouDuo DYSearchTabBar: body semibold/regular, 14x3 capsule underline.
    private func segmentButton(_ title: String, tag: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { segment = tag }
        } label: {
            VStack(spacing: 5) {
                Text(title)
                    .font(.body.weight(segment == tag ? .semibold : .regular))
                    .foregroundStyle(.white.opacity(segment == tag ? 1 : 0.55))
                Capsule()
                    .fill(segment == tag ? Color.white : Color.clear)
                    .frame(width: 14, height: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

/// History chips, DouDuo search-history tag flow.
struct FlowChips: View {
    let words: [String]
    let onTap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 10)],
                  alignment: .leading, spacing: 10) {
            ForEach(words, id: \.self) { word in
                Button { onTap(word) } label: {
                    Text(word)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
