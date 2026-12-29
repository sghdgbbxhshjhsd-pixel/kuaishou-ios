import SwiftUI

@MainActor
final class ProfileListsModel: ObservableObject {
    enum ListKind: String, CaseIterable {
        case works = "作品"
        case liked = "喜欢"
        case collected = "收藏"
        case watchLater = "稍后再看"
        case history = "历史"
    }

    @Published var items: [FeedItem] = []
    @Published var status = ""
    @Published var rawPreview = ""
    @Published var failed = false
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
        rawPreview = ""
        failed = false
        if kind == .history {
            items = WatchHistory.load()
            status = "本地观看历史 \(items.count) 条"
            return
        }
        if kind == .watchLater {
            items = WatchLater.load()
            status = "稍后再看 \(items.count) 条（本地）"
            return
        }
        loading = true
        defer { loading = false }

        // 作品/收藏 need own eid; if it is still missing, fetch identity
        // first (GraphQL userInfoQuery) and only then give up with the
        // diagnostic visible instead of a silent blank page.
        if kind != .liked && Session.shared.userId.isEmpty {
            status = "还没拿到自己的 eid，正在刷新登录信息…"
            let resp = await KSAPI.refreshProfile()
            if Session.shared.userId.isEmpty {
                status = "拿不到自己的 eid，\(kind.rawValue)加载不了"
                rawPreview = resp.rawPreview
                failed = true
                return
            }
        }

        let cursor = loadedOnce ? pcursor : ""
        let result: FeedResult
        switch kind {
        case .works:
            result = await FeedClient.profileFeed(
                userId: Session.shared.userId, pcursor: cursor)
        case .liked:
            result = await FeedClient.likedFeed(pcursor: cursor,
                                                userId: Session.shared.userId)
        case .collected:
            result = await FeedClient.collectFeed(
                userId: Session.shared.userId, pcursor: cursor)
        case .history, .watchLater:
            return
        }
        status = "\(kind.rawValue)接口 result=\(result.resultCode.map(String.init) ?? "?") · 本批 \(result.items.count) 条"
        if result.resultCode != 1 {
            failed = true
            rawPreview = result.rawPreview
        }
        let existing = Set(items.map(\.id))
        items += result.items.filter { !existing.contains($0.id) }
        pcursor = result.pcursor
        if result.resultCode == 1 { loadedOnce = true }
    }
}

/// 我的 page, DouDuo DYMineScreen layout: left-aligned user header,
/// bordered action row, left-aligned segment tabs with capsule underline,
/// 3-column grid. Per-tab result code + raw response stay visible.
struct ProfileView: View {
    @ObservedObject private var session = Session.shared
    @StateObject private var model = ProfileListsModel()
    @State private var tabIndex = 0
    @State private var pagerIndex: Int? = nil
    @State private var profileStatus = ""
    @State private var profileFailed = false
    let onLogin: () -> Void

    private var kind: ProfileListsModel.ListKind {
        ProfileListsModel.ListKind.allCases[tabIndex]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, 16)
                    .padding(.top, 64)
                    .padding(.bottom, 12)

                if session.isLoggedIn {
                    actionRow
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)

                    if profileFailed {
                        KSDiagnosticView(status: "登录信息刷新失败",
                                         rawPreview: profileStatus,
                                         failed: true)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                    }

                    KSSegmentTabs(
                        titles: ProfileListsModel.ListKind.allCases.map(\.rawValue),
                        selected: $tabIndex)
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
                            text: kind == .history
                                ? "还没有观看历史，刷几条视频再来"
                                : "暂无内容或加载失败，看上方状态",
                            actionTitle: "重新加载") {
                                Task { await model.load(kind: kind, reset: true) }
                            }
                    } else {
                        VideoGridView(items: model.items) { pagerIndex = $0 }
                        if model.loading {
                            ProgressView().tint(.white).padding(.vertical, 18)
                        } else if kind != .history && !model.items.isEmpty {
                            Button("加载更多") {
                                Task { await model.load(kind: kind, reset: false) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.vertical, 18)
                        }
                    }
                } else {
                    KSEmptyState(icon: "person.crop.circle",
                                 text: "登录后可看作品、喜欢、收藏",
                                 actionTitle: "登录快手账号", action: onLogin)
                }

                settingsBlock
                    .padding(.horizontal, 16)
                    .padding(.top, 22)

                Text("快手原型 v0.8.0 · 界面一比一复刻 DouDuo (GPL-3.0)，移植清单见 README")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.3))
                    .padding(.top, 18)
                Spacer(minLength: 110)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .task {
            if session.isLoggedIn {
                await refreshAndLoad()
            }
        }
        .onChange(of: tabIndex) { _ in
            Task { await model.load(kind: kind, reset: true) }
        }
        .onChange(of: session.userId) { newId in
            // eid arrived (login / refresh): auto-load works or collect.
            if !newId.isEmpty && session.isLoggedIn && kind != .history {
                Task { await model.load(kind: kind, reset: true) }
            }
        }
        .fullScreenCover(item: Binding(
            get: { pagerIndex.map { PagerSelection(index: $0) } },
            set: { pagerIndex = $0?.index })) { selection in
            PagerSheetView(items: model.items, index: selection.index)
        }
    }

    @ObservedObject private var settings = AppSettings.shared
    @AppStorage(DDAppearance.key) private var appearance = DDAppearance.dark.rawValue
    @AppStorage(DYCameraCutout.key) private var islandRing = true
    @AppStorage(DYDanmakuStyle.fontSizeKey) private var danmakuFontSize = DYDanmakuStyle.defaultFontSize
    @AppStorage(DYDanmakuStyle.opacityKey) private var danmakuOpacity = DYDanmakuStyle.defaultOpacity

    /// Settings block in DouDuo DYSettingsScreen row style
    /// (DDSettingRow: 29pt tinted icon tile, body title, footnote
    /// subtitle, green toggles). Every row is wired; Douyin-only
    /// groups （私信续火花/电视/离线下载） are omitted, not faked.
    private var settingsBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("设置")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.bottom, 10)
            DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray,
                         title: "外观") {
                Picker("外观", selection: $appearance) {
                    ForEach(DDAppearance.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 192)
                .onChange(of: appearance) { _, raw in
                    DDAppearance.applyToWindows(raw)
                }
            }
            divider
            DDSettingRow(icon: "rectangle.3.group.fill", tint: DDSettingTint.gray,
                         title: "界面模式", subtitle: "默认 / 简洁 / 极简（沉浸）") {
                Picker("界面模式", selection: $settings.uiMode) {
                    ForEach(UIMode.allCases, id: \.rawValue) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 192)
                .labelsHidden()
            }
            divider
            DDSettingRow(icon: "text.bubble.fill", tint: DDSettingTint.orange,
                         title: "弹幕", subtitle: "评论滚动弹幕（网页端无原生弹幕接口）") {
                Toggle("", isOn: $settings.danmakuOn)
                    .labelsHidden()
                    .tint(Color(uiColor: .systemGreen))
            }
            if settings.danmakuOn {
                HStack(spacing: 12) {
                    Text("字号").font(.footnote).foregroundStyle(.white.opacity(0.7))
                    Slider(value: $danmakuFontSize, in: DYDanmakuStyle.fontSizeRange)
                        .tint(KSTheme.accent)
                    Text("\(Int(danmakuFontSize))")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 24)
                }
                .padding(.leading, 43).padding(.vertical, 4)
                HStack(spacing: 12) {
                    Text("透明").font(.footnote).foregroundStyle(.white.opacity(0.7))
                    Slider(value: $danmakuOpacity, in: DYDanmakuStyle.opacityRange)
                        .tint(KSTheme.accent)
                    Text("\(Int(danmakuOpacity * 100))%")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 36)
                }
                .padding(.leading, 43).padding(.vertical, 4)
            }
            divider
            DDSettingRow(icon: "lightbulb.fill", tint: DDSettingTint.orange,
                         title: "环境光", subtitle: "视频四周模糊封面填充") {
                Toggle("", isOn: $settings.ambientOn)
                    .labelsHidden()
                    .tint(Color(uiColor: .systemGreen))
            }
            divider
            DDSettingRow(icon: "circle.dashed", tint: DDSettingTint.blue,
                         title: "灵动岛进度圈", subtitle: "极简模式下套在灵动岛外") {
                Toggle("", isOn: $islandRing)
                    .labelsHidden()
                    .tint(Color(uiColor: .systemGreen))
            }
            divider
            Button {
                Task {
                    _ = await ImageCache.shared.clear()
                    DYActionHUD.show("图片缓存已清理", icon: "trash")
                }
            } label: {
                DDSettingRow(icon: "internaldrive.fill", tint: DDSettingTint.green,
                             title: "清理图片缓存") {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .buttonStyle(.plain)
            if !BlockedTags.all().isEmpty {
                divider
                VStack(alignment: .leading, spacing: 8) {
                    Text("已屏蔽标签")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                    ForEach(BlockedTags.all(), id: \.self) { tag in
                        HStack {
                            Text("#\(tag)")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.85))
                            Spacer()
                            Button("解除") {
                                BlockedTags.remove(tag)
                                profileStatus = "已解除屏蔽 #\(tag)"
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(KSTheme.accent)
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private var divider: some View {
        Divider().overlay(Color.white.opacity(0.08))
            .padding(.leading, 43).padding(.vertical, 6)
    }

    private func refreshAndLoad() async {
        let resp = await KSAPI.refreshProfile()
        profileFailed = session.userId.isEmpty
        profileStatus = resp.rawPreview
        await model.load(kind: kind, reset: true)
    }

    private var header: some View {
        KSUserHeader(
            name: session.isLoggedIn
                ? (session.userName.isEmpty ? "已登录" : session.userName)
                : "未登录",
            avatarURL: session.avatarURL,
            subLine: session.isLoggedIn
                ? (session.userId.isEmpty ? "eid 还没拿到，点刷新信息重试"
                   : "ID \(session.userId)")
                : "登录后可看关注流、喜欢、收藏",
            stats: session.isLoggedIn
                ? [("\(model.items.count)", kind.rawValue)]
                : [])
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                Task { await refreshAndLoad() }
            } label: {
                Label("刷新信息", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            Button(role: .destructive) {
                session.logout()
                LoginWebView.clearWebCookies()
            } label: {
                Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                    .frame(maxWidth: .infinity)
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .buttonStyle(.bordered)
        .tint(.white)
    }
}
