import SwiftUI

@MainActor
final class AuthorViewModel: ObservableObject {
    @Published var items: [FeedItem] = []
    @Published var status = "加载作品中…"
    @Published var loading = false
    @Published var following = false
    private var pcursor = ""
    private var loadedOnce = false
    let authorId: String

    init(authorId: String) { self.authorId = authorId }

    func load(reset: Bool) async {
        if loading || authorId.isEmpty { return }
        loading = true
        defer { loading = false }
        if reset { pcursor = ""; loadedOnce = false }
        let result = await FeedClient.profileFeed(
            userId: authorId, pcursor: loadedOnce ? pcursor : "")
        status = "作品接口 result=\(result.resultCode.map(String.init) ?? "?") · 本批 \(result.items.count) 条"
        if result.resultCode != 1 {
            status += "｜\(result.rawPreview.prefix(200))"
        }
        if reset { items = [] }
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
        pcursor = result.pcursor
        if result.resultCode == 1 { loadedOnce = true }
    }
}

struct AuthorView: View {
    let authorId: String
    let fallbackName: String
    let fallbackAvatar: URL?
    @StateObject private var model: AuthorViewModel
    @ObservedObject private var session = Session.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pagerIndex: Int? = nil
    @State private var toast: String? = nil
    @State private var showLogin = false

    init(authorId: String, fallbackName: String, fallbackAvatar: URL?) {
        self.authorId = authorId
        self.fallbackName = fallbackName
        self.fallbackAvatar = fallbackAvatar
        _model = StateObject(wrappedValue: AuthorViewModel(authorId: authorId))
    }

    private var stats: (fans: String, likes: String) {
        // Fan/like totals are not in the feed payload; show works count
        // and total likes of loaded works as a stand-in, labelled as such.
        let likes = model.items.compactMap { Int($0.likeCount) }.reduce(0, +)
        return ("\(model.items.count)", formatCount(String(likes)))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    Text(model.status)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    if model.items.isEmpty && !model.loading {
                        VStack(spacing: 10) {
                            Image(systemName: "film.stack")
                                .font(.system(size: 40))
                                .foregroundColor(.white.opacity(0.25))
                            Text(authorId.isEmpty ? "这条视频没有作者 ID" : "暂无作品或加载失败")
                                .foregroundColor(.white.opacity(0.6))
                            Button("重新加载") {
                                Task { await model.load(reset: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 60)
                    } else {
                        VideoGridView(items: model.items) { pagerIndex = $0 }
                        if model.loading {
                            ProgressView().tint(.white).padding(.vertical, 18)
                        } else if !model.items.isEmpty {
                            Button("加载更多") {
                                Task { await model.load(reset: false) }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.vertical, 18)
                        }
                    }
                }
            }
            if let toast {
                Text(toast)
                    .font(.system(size: 13))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Color.black.opacity(0.8))
                    .cornerRadius(10)
                    .padding(.bottom, 30)
            }
        }
        .background(Color.black)
        .task { await model.load(reset: true) }
        .fullScreenCover(item: Binding(
            get: { pagerIndex.map { PagerSelection(index: $0) } },
            set: { pagerIndex = $0?.index })) { selection in
            PagerSheetView(items: model.items, index: selection.index)
        }
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    private var header: some View {
        VStack(spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
            AvatarView(url: fallbackAvatar, name: fallbackName, size: 88)
            Text(fallbackName.isEmpty ? "快手用户" : fallbackName)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            if !authorId.isEmpty {
                Text("ID \(authorId)")
                    .font(.system(size: 12).monospaced())
                    .foregroundColor(.white.opacity(0.45))
                    .lineLimit(1)
            }
            HStack(spacing: 36) {
                statBlock(value: stats.fans, label: "已加载作品")
                statBlock(value: stats.likes.isEmpty ? "0" : stats.likes,
                          label: "作品获赞")
            }
            Button {
                Task { await toggleFollow() }
            } label: {
                Text(model.following ? "已关注" : "关注")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 168)
                    .padding(.vertical, 11)
                    .background(model.following
                                ? Color.white.opacity(0.16)
                                : Color(red: 1.0, green: 0.19, blue: 0.33))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }

    private func statBlock(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold).monospacedDigit())
                .foregroundColor(.white)
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.5))
        }
    }

    @MainActor
    private func toggleFollow() async {
        guard session.isLoggedIn else { showLogin = true; return }
        guard !authorId.isEmpty else { return }
        let resp = await KSAPI.post(
            path: "/rest/v/relation/follow",
            body: ["userId": authorId, "followType": model.following ? 0 : 1])
        if resp.resultCode == 1 {
            model.following.toggle()
            showToast(model.following ? "关注成功" : "已取消关注")
        } else {
            showToast("关注失败 result=\(resp.resultCode.map(String.init) ?? "?") \(resp.rawPreview.prefix(100))")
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

struct PagerSelection: Identifiable {
    let index: Int
    var id: Int { index }
}
