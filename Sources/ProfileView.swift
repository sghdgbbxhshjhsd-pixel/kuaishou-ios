import SwiftUI

@MainActor
final class ProfileListsModel: ObservableObject {
    enum ListKind: String, CaseIterable {
        case works = "作品"
        case liked = "喜欢"
        case collected = "收藏"
        case history = "历史"
    }

    @Published var items: [FeedItem] = []
    @Published var status = ""
    @Published var loading = false
    private var pcursor = ""
    private var loadedOnce = false
    private(set) var kind: ListKind = .works

    func load(kind: ListKind, reset: Bool) async {
        if loading { return }
        if kind != self.kind || reset {
            pcursor = ""
            loadedOnce = false
            items = []
        }
        self.kind = kind
        if kind == .history {
            items = WatchHistory.load()
            status = "本地观看历史 \(items.count) 条"
            return
        }
        loading = true
        defer { loading = false }
        let cursor = loadedOnce ? pcursor : ""
        let result: FeedResult
        switch kind {
        case .works:
            let uid = Session.shared.userId
            if uid.isEmpty {
                status = "还没拿到自己的 userId，先刷新登录信息"
                return
            }
            result = await FeedClient.profileFeed(userId: uid, pcursor: cursor)
        case .liked:
            result = await FeedClient.likedFeed(pcursor: cursor)
        case .collected:
            result = await FeedClient.collectFeed(
                userId: Session.shared.userId, pcursor: cursor)
        case .history:
            return
        }
        status = "\(kind.rawValue)接口 result=\(result.resultCode.map(String.init) ?? "?") · 本批 \(result.items.count) 条"
        if result.resultCode != 1 {
            status += "｜\(result.rawPreview.prefix(160))"
        }
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
        pcursor = result.pcursor
        if result.resultCode == 1 { loadedOnce = true }
    }
}

struct ProfileView: View {
    @ObservedObject private var session = Session.shared
    @StateObject private var model = ProfileListsModel()
    @State private var kind: ProfileListsModel.ListKind = .works
    @State private var pagerIndex: Int? = nil
    let onLogin: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                if session.isLoggedIn {
                    kindTabs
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
                            Text("暂无内容或加载失败，看上方状态")
                                .foregroundColor(.white.opacity(0.6))
                            Button("重新加载") {
                                Task { await model.load(kind: kind, reset: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 50)
                    } else {
                        VideoGridView(items: model.items) { pagerIndex = $0 }
                        if model.loading {
                            ProgressView().tint(.white).padding(.vertical, 18)
                        } else if kind != .history {
                            Button("加载更多") {
                                Task { await model.load(kind: kind, reset: false) }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.8))
                            .padding(.vertical, 18)
                        }
                    }
                }
                Spacer(minLength: 110)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .task {
            if session.isLoggedIn {
                _ = await KSAPI.refreshProfile()
                await model.load(kind: kind, reset: true)
            }
        }
        .onChange(of: kind) { newKind in
            Task { await model.load(kind: newKind, reset: true) }
        }
        .fullScreenCover(item: Binding(
            get: { pagerIndex.map { PagerSelection(index: $0) } },
            set: { pagerIndex = $0?.index })) { selection in
            PagerSheetView(items: model.items, index: selection.index)
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            AvatarView(url: session.avatarURL,
                       name: session.isLoggedIn ? session.userName : "快",
                       size: 88)
            Text(session.isLoggedIn
                 ? (session.userName.isEmpty ? "已登录" : session.userName)
                 : "未登录")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            Text(session.isLoggedIn
                 ? (session.userId.isEmpty ? "网页登录状态已保存"
                    : "ID \(session.userId)")
                 : "登录后可看关注流、喜欢、收藏")
                .font(.system(size: 12).monospaced())
                .foregroundColor(.white.opacity(0.5))
                .lineLimit(1)
                .padding(.horizontal, 24)

            if session.isLoggedIn {
                HStack(spacing: 12) {
                    Button {
                        Task {
                            _ = await KSAPI.refreshProfile()
                            await model.load(kind: kind, reset: true)
                        }
                    } label: {
                        Text("刷新信息")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 22).padding(.vertical, 10)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) {
                        session.logout()
                        LoginWebView.clearWebCookies()
                    } label: {
                        Text("退出登录")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color(red: 1.0, green: 0.4, blue: 0.4))
                            .padding(.horizontal, 22).padding(.vertical, 10)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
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
                .buttonStyle(.plain)
            }
            Text("快手原型 v0.5.0 · 基于 DouDuo (GPL-3.0) 修改")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.3))
                .padding(.top, 2)
        }
        .padding(.top, 72)
        .padding(.bottom, 10)
    }

    private var kindTabs: some View {
        HStack(spacing: 0) {
            ForEach(ProfileListsModel.ListKind.allCases, id: \.rawValue) { item in
                Button { kind = item } label: {
                    VStack(spacing: 6) {
                        Text(item.rawValue)
                            .font(.system(size: 16,
                                          weight: kind == item ? .bold : .regular))
                            .foregroundColor(kind == item
                                             ? .white : .white.opacity(0.5))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(kind == item
                                  ? Color(red: 1.0, green: 0.19, blue: 0.33)
                                  : Color.clear)
                            .frame(width: 26, height: 3)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 14)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5)
        }
    }
}
