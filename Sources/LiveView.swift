import SwiftUI
import AVKit

/// Live tab. List endpoint /live_api/home/list is captured-contract
/// backed; the play URL is not in any reference material, so the room
/// page HTML (__INITIAL_STATE__) is scanned for an m3u8/flv URL and the
/// result (or its absence) is shown on screen. Chat uses the historical
/// /live_api/comment/list polling route; every failure surfaces its
/// result code and raw response head.

struct LiveRoom: Identifiable {
    let id: String          // liveStreamId
    let caption: String
    let authorName: String
    let authorId: String
    let coverURL: URL?
    let watching: String
}

@MainActor
final class LiveListModel: ObservableObject {
    @Published var rooms: [LiveRoom] = []
    @Published var status = "加载直播列表中…"
    @Published var rawPreview = ""
    @Published var loading = false

    func load() async {
        if loading { return }
        loading = true
        defer { loading = false }
        let resp = await KSAPI.request(
            host: "live.kuaishou.com", path: "/live_api/home/list",
            referer: "https://live.kuaishou.com/")
        rooms = Self.parseRooms(resp.json)
        status = "直播列表 HTTP \(resp.httpStatus ?? -1)"
            + " · result=\(resp.resultCode.map(String.init) ?? "?")"
            + " · \(rooms.count) 个直播间"
        rawPreview = rooms.isEmpty ? resp.rawPreview : ""
        if let error = resp.errorText, rooms.isEmpty {
            status += "｜\(error)"
        }
    }

    /// Recursive walk: the captured shape is
    /// data.list[].gameLiveInfo[].liveInfo[], but cover/watching fields
    /// were never recorded, so any dict that looks like a liveInfo
    /// (id + caption/author) is collected with best-effort fields.
    static func parseRooms(_ json: [String: Any]) -> [LiveRoom] {
        var found: [LiveRoom] = []
        var seen = Set<String>()
        func walk(_ value: Any) {
            if let dict = value as? [String: Any] {
                if let id = (dict["id"] as? String)
                    ?? (dict["liveStreamId"] as? String),
                   let author = dict["author"] as? [String: Any],
                   (dict["caption"] != nil || dict["living"] != nil),
                   !seen.contains(id) {
                    seen.insert(id)
                    let cover = ((dict["coverUrl"] as? String)
                        ?? (dict["poster"] as? String)
                        ?? (dict["cover"] as? String)
                        ?? (author["headUrl"] as? String)
                        ?? (author["headerUrl"] as? String))
                        .flatMap(URL.init(string:))
                    found.append(LiveRoom(
                        id: id,
                        caption: (dict["caption"] as? String) ?? "",
                        authorName: (author["name"] as? String) ?? "",
                        authorId: (author["id"] as? String)
                            ?? (author["eid"] as? String) ?? "",
                        coverURL: cover,
                        watching: (dict["watchingCount"] as? String)
                            ?? (dict["watchingCount"] as? Int).map(String.init)
                            ?? (dict["viewCount"] as? String) ?? ""))
                }
                for child in dict.values { walk(child) }
            } else if let array = value as? [Any] {
                for child in array { walk(child) }
            }
        }
        walk(json)
        return found
    }
}

struct LiveView: View {
    @StateObject private var model = LiveListModel()
    @ObservedObject private var session = Session.shared
    @State private var room: LiveRoom? = nil
    let onLogin: () -> Void

    private let columns = [GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("直播")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    Task { await model.load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.loading)
            }
            .padding(.horizontal, 16)
            .padding(.top, 58)

            KSDiagnosticView(status: model.status,
                             rawPreview: model.rawPreview,
                             failed: model.rooms.isEmpty && !model.loading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            if !session.isLoggedIn {
                HStack(spacing: 10) {
                    Text("直播列表需要登录态")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                    Button("去登录", action: onLogin)
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(KSTheme.accent)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            ScrollView {
                if model.rooms.isEmpty {
                    KSEmptyState(
                        icon: "dot.radiowaves.left.and.right",
                        text: model.loading ? "加载中…"
                            : "暂无直播间，看上方状态码")
                        .padding(.top, 80)
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.rooms) { item in
                            Button { room = item } label: { card(item) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 90)
                }
            }
            .refreshable { await model.load() }
        }
        .background(Color.black)
        .task { await model.load() }
        .sheet(item: $room) { item in
            LiveRoomView(room: item)
                .ksSheetCornerRadius()
        }
    }

    private func card(_ item: LiveRoom) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color.white.opacity(0.08)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay { CachedImage(url: item.coverURL) }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("直播中")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(KSTheme.accent, in: Capsule())
                    .padding(8)
                if !item.watching.isEmpty {
                    VStack {
                        Spacer()
                        HStack {
                            Label(formatCount(item.watching),
                                  systemImage: "eye")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.8), radius: 2)
                            Spacer()
                        }
                        .padding(8)
                    }
                }
            }
            Text(item.caption.isEmpty ? "直播间" : item.caption)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("@\(item.authorName)")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Room

@MainActor
final class LiveRoomModel: ObservableObject {
    @Published var status = "正在找播放地址…"
    @Published var rawPreview = ""
    @Published var playURL: URL? = nil
    @Published var chatLines: [String] = []
    @Published var chatStatus = ""
    let room: LiveRoom
    private var chatTask: Task<Void, Never>? = nil

    init(room: LiveRoom) { self.room = room }

    func start() async {
        await findPlayURL()
        startChatPolling()
    }

    func stop() {
        chatTask?.cancel()
        chatTask = nil
    }

    /// No reference material records the play URL; scan the room page
    /// SSR state for m3u8/flv URLs.
    private func findPlayURL() async {
        let page = room.authorId.isEmpty
            ? "https://live.kuaishou.com/"
            : "https://live.kuaishou.com/u/\(room.authorId)"
        let (html, http) = await SessionTextFetch.fetch(
            urlString: page, referer: "https://live.kuaishou.com/")
        let unescaped = html
            .replacingOccurrences(of: "\\u002F", with: "/")
            .replacingOccurrences(of: "\\/", with: "/")
        if let url = Self.extractPlayURL(from: unescaped) {
            playURL = url
            status = "播放地址已找到（房间页 HTTP \(http ?? -1)）"
        } else {
            status = "房间页没找到 m3u8/flv 播放地址（HTTP \(http ?? -1)，"
                + "页面 \(html.count) 字）"
            rawPreview = String(unescaped.prefix(600))
        }
    }

    static func extractPlayURL(from text: String) -> URL? {
        for ext in [".m3u8", ".flv"] {
            var search = text.startIndex
            while let range = text.range(of: ext, range: search..<text.endIndex) {
                var start = range.lowerBound
                while start > text.startIndex {
                    let prev = text.index(before: start)
                    let ch = text[prev]
                    if ch == "\"" || ch == "'" || ch == " " || ch == "<" {
                        break
                    }
                    start = prev
                }
                var end = range.upperBound
                while end < text.endIndex {
                    let ch = text[end]
                    if ch == "\"" || ch == "'" || ch == " " || ch == "<"
                        || ch == "\\" {
                        break
                    }
                    end = text.index(after: end)
                }
                let candidate = String(text[start..<end])
                if candidate.hasPrefix("http"),
                   let url = URL(string: candidate) {
                    return url
                }
                search = range.upperBound
            }
        }
        return nil
    }

    /// Chat: historical REST comment/list polling (the realtime route
    /// is WebSocket+protobuf; sending has no known endpoint).
    private func startChatPolling() {
        chatTask?.cancel()
        chatTask = Task {
            while !Task.isCancelled {
                let resp = await KSAPI.request(
                    host: "live.kuaishou.com",
                    path: "/live_api/comment/list?liveStreamId=\(room.id)",
                    referer: "https://live.kuaishou.com/u/\(room.authorId)",
                    signed: true)
                if Task.isCancelled { return }
                let data = resp.json["data"] as? [String: Any]
                let list = (data?["commentList"] as? [[String: Any]])
                    ?? (resp.json["commentList"] as? [[String: Any]]) ?? []
                let lines = list.compactMap { dict -> String? in
                    let content = (dict["content"] as? String) ?? ""
                    if content.isEmpty { return nil }
                    let name = (dict["authorName"] as? String)
                        ?? ((dict["author"] as? [String: Any])?["name"]
                            as? String) ?? ""
                    return name.isEmpty ? content : "\(name)：\(content)"
                }
                if !lines.isEmpty { chatLines = lines }
                chatStatus = "聊天接口 HTTP \(resp.httpStatus ?? -1)"
                    + " · result=\(resp.resultCode.map(String.init) ?? "?")"
                    + " · \(lines.count) 条"
                if lines.isEmpty {
                    chatStatus += "｜\(resp.rawPreview.prefix(200))"
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func sendChat(_ text: String) async -> String {
        // No captured endpoint for sending live danmaku; try the
        // historical comment/add shape and surface the code.
        let resp = await KSAPI.request(
            host: "live.kuaishou.com", path: "/live_api/comment/add",
            method: "POST",
            body: ["liveStreamId": room.id, "content": text],
            referer: "https://live.kuaishou.com/u/\(room.authorId)")
        return "发送 result=\(resp.resultCode.map(String.init) ?? "?")"
            + " \(resp.rawPreview.prefix(120))"
    }
}

/// Thin wrapper so LiveView does not reach into KSAPI internals.
enum SessionTextFetch {
    static func fetch(urlString: String, referer: String) async
        -> (text: String, status: Int?) {
        await KSAPI.fetchText(urlString: urlString, referer: referer)
    }
}

struct LiveRoomView: View {
    @StateObject private var model: LiveRoomModel
    @State private var player: AVPlayer? = nil
    @State private var draft = ""
    @State private var sendStatus = ""
    @Environment(\.dismiss) private var dismiss

    init(room: LiveRoom) {
        _model = StateObject(wrappedValue: LiveRoomModel(room: room))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.room.authorName.isEmpty
                         ? "直播间" : "@\(model.room.authorName)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(model.room.caption)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            ZStack {
                Color.black
                CachedImage(url: model.room.coverURL)
                if let player {
                    PlayerLayerView(player: player)
                } else {
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text(model.status)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.85))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                }
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .frame(maxHeight: 520)
            .clipped()

            KSDiagnosticView(status: model.chatStatus.isEmpty
                                 ? model.status : model.chatStatus,
                             rawPreview: model.rawPreview,
                             failed: model.playURL == nil)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(model.chatLines.enumerated()),
                                id: \.offset) { i, line in
                            Text(line)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.9))
                                .id(i)
                        }
                        if model.chatLines.isEmpty {
                            Text("暂无聊天消息（接口状态见上方）")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.chatLines.count) { count in
                    if count > 0 {
                        withAnimation { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }

            if !sendStatus.isEmpty {
                Text(sendStatus)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
                    .padding(.horizontal, 16)
            }

            HStack(spacing: 10) {
                TextField("说点什么…", text: $draft)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Color.white.opacity(0.08), in: Capsule())
                Button("发送") {
                    let text = draft.trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty {
                        draft = ""
                        Task { sendStatus = await model.sendChat(text) }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(KSTheme.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(white: 0.07))
        .environment(\.colorScheme, .dark)
        .dyEdgeBack { dismiss() }
        .task { await model.start() }
        .onDisappear {
            model.stop()
            player?.pause()
        }
        .onChange(of: model.playURL) { url in
            if let url {
                let p = AVPlayer(url: url)
                player = p
                p.play()
            }
        }
    }
}
