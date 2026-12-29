import SwiftUI

@MainActor
final class AuthorViewModel: ObservableObject {
    @Published var items: [FeedItem] = []
    @Published var status = "加载作品中…"
    @Published var rawPreview = ""
    @Published var failed = false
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
        failed = result.resultCode != 1
        rawPreview = failed ? result.rawPreview : ""
        if reset { items = [] }
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
        pcursor = result.pcursor
        if result.resultCode == 1 { loadedOnce = true }
    }
}

/// Author page, DouDuo DYAuthorScreen layout: glass back button,
/// left-aligned DYUserHeader, full-width follow button, segment tab,
/// works grid.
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
    @State private var tabIndex = 0

    init(authorId: String, fallbackName: String, fallbackAvatar: URL?) {
        self.authorId = authorId
        self.fallbackName = fallbackName
        self.fallbackAvatar = fallbackAvatar
        _model = StateObject(wrappedValue: AuthorViewModel(authorId: authorId))
    }

    private var stats: [(value: String, label: String)] {
        // Fan/like totals are not in the feed payload; show loaded works
        // count and their total likes, labelled as such.
        let likes = model.items.compactMap { Int($0.likeCount) }.reduce(0, +)
        return [("\(model.items.count)", "已加载作品"),
                (formatCount(String(likes)).isEmpty
                 ? "0" : formatCount(String(likes)), "作品获赞")]
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.backward")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                                .ksGlassCircle()
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 14)

                    KSUserHeader(
                        name: fallbackName.isEmpty ? "快手用户" : fallbackName,
                        avatarURL: fallbackAvatar,
                        subLine: authorId.isEmpty ? "" : "ID \(authorId)",
                        stats: stats)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 12)

                    Button {
                        Task { await toggleFollow() }
                    } label: {
                        Text(model.following ? "已关注" : "关注")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(model.following ? Color.white.opacity(0.16)
                          : KSTheme.accent)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)

                    KSSegmentTabs(titles: ["作品"], selected: $tabIndex)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)

                    KSDiagnosticView(status: model.status,
                                     rawPreview: model.rawPreview,
                                     failed: model.failed)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)

                    if model.items.isEmpty && !model.loading {
                        KSEmptyState(
                            icon: "film.stack",
                            text: authorId.isEmpty
                                ? "这条视频没有作者 ID" : "暂无作品或加载失败",
                            actionTitle: authorId.isEmpty ? nil : "重新加载") {
                                Task { await model.load(reset: true) }
                            }
                    } else {
                        VideoGridView(items: model.items) { pagerIndex = $0 }
                        if model.loading {
                            ProgressView().tint(.white).padding(.vertical, 18)
                        } else if !model.items.isEmpty {
                            Button("加载更多") {
                                Task { await model.load(reset: false) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.vertical, 18)
                        }
                    }
                    Spacer(minLength: 40)
                }
            }
            if let toast {
                KSToastView(text: toast)
                    .padding(.bottom, 30)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Color.black)
        .dyEdgeBack { dismiss() }
        .animation(.snappy(duration: 0.25), value: toast)
        .task { await model.load(reset: true) }
        .fullScreenCover(item: Binding(
            get: { pagerIndex.map { PagerSelection(index: $0) } },
            set: { pagerIndex = $0?.index })) { selection in
            PagerSheetView(items: model.items, index: selection.index)
        }
        .sheet(isPresented: $showLogin) { LoginView() }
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
