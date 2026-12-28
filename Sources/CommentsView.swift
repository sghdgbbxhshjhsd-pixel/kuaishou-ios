import SwiftUI

struct CommentItem: Identifiable {
    let id: String
    let authorName: String
    let content: String
    let likeCount: String
    let timeText: String
}

@MainActor
final class CommentsViewModel: ObservableObject {
    @Published var comments: [CommentItem] = []
    @Published var status = "加载评论中…"
    @Published var loading = false
    @Published var posting = false
    private var pcursor = ""
    let photoId: String

    init(photoId: String) { self.photoId = photoId }

    func load(reset: Bool) async {
        if loading { return }
        loading = true
        defer { loading = false }
        if reset { pcursor = "" }
        let resp = await KSAPI.post(path: "/rest/v/photo/comment/list",
                                    body: ["photoId": photoId, "pcursor": pcursor])
        if let code = resp.resultCode {
            status = "评论接口 result=\(code)"
        } else {
            status = resp.errorText ?? "评论加载失败"
        }
        if resp.resultCode == 400002 {
            status = "result=400002 触发滑块验证，请先在登录页完成验证或稍后再试"
        }
        let list = (resp.json["rootCommentsV2"] as? [[String: Any]])
            ?? (resp.json["rootComments"] as? [[String: Any]]) ?? []
        let parsed = list.compactMap(Self.parse)
        if reset { comments = parsed } else {
            let existing = Set(comments.map(\.id))
            comments += parsed.filter { !existing.contains($0.id) }
        }
        pcursor = (resp.json["pcursorV2"] as? String)
            ?? (resp.json["pcursor"] as? String) ?? ""
        if comments.isEmpty, resp.resultCode != 1 {
            status += "｜响应：\(resp.rawPreview.prefix(300))"
        }
    }

    func post(content: String) async -> Bool {
        posting = true
        defer { posting = false }
        // Endpoint path is a best guess (not in reference material);
        // result code is surfaced so a miss is diagnosable from a screenshot.
        let resp = await KSAPI.post(path: "/rest/v/photo/comment/add",
                                    body: ["photoId": photoId, "content": content])
        if resp.resultCode == 1 {
            status = "评论发表成功 result=1"
            await load(reset: true)
            return true
        }
        status = "发评论失败 result=\(resp.resultCode.map(String.init) ?? "?")｜响应：\(resp.rawPreview.prefix(300))"
        return false
    }

    private static func parse(_ dict: [String: Any]) -> CommentItem? {
        let id = (dict["commentId"] as? String)
            ?? (dict["id"] as? String) ?? UUID().uuidString
        let author = dict["author"] as? [String: Any]
        let name = (author?["name"] as? String)
            ?? (dict["authorName"] as? String) ?? ""
        let content = (dict["content"] as? String) ?? ""
        if content.isEmpty { return nil }
        let likes = (dict["likeCount"] as? String)
            ?? (dict["likeCount"] as? Int).map(String.init) ?? ""
        var timeText = ""
        if let ts = dict["timestamp"] as? Int64, ts > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(ts) / 1000)
            let fmt = DateFormatter()
            fmt.dateFormat = "MM-dd HH:mm"
            timeText = fmt.string(from: date)
        }
        return CommentItem(id: id, authorName: name, content: content,
                           likeCount: likes, timeText: timeText)
    }
}

struct CommentsView: View {
    @StateObject private var model: CommentsViewModel
    @ObservedObject private var session = Session.shared
    @State private var draft = ""
    @State private var showLogin = false

    init(photoId: String) {
        _model = StateObject(wrappedValue: CommentsViewModel(photoId: photoId))
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(model.status)
                .font(.caption2)
                .foregroundColor(.secondary)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            List(model.comments) { comment in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(comment.authorName).font(.subheadline.bold())
                        Spacer()
                        Text(comment.timeText).font(.caption2).foregroundColor(.secondary)
                    }
                    Text(comment.content).font(.subheadline)
                    if !comment.likeCount.isEmpty {
                        Label(comment.likeCount, systemImage: "heart")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)
            .overlay {
                if model.comments.isEmpty && !model.loading {
                    Text("暂无评论或加载失败，看上方状态").foregroundColor(.secondary)
                }
            }
            HStack(spacing: 8) {
                TextField(session.isLoggedIn ? "说点什么…" : "登录后发表评论", text: $draft)
                    .textFieldStyle(.roundedBorder)
                Button(model.posting ? "发送中" : "发送") {
                    if !session.isLoggedIn {
                        showLogin = true
                    } else {
                        let text = draft.trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty {
                            Task {
                                if await model.post(content: text) { draft = "" }
                            }
                        }
                    }
                }
                .disabled(model.posting)
            }
            .padding(10)
        }
        .navigationTitle("评论")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(reset: true) }
        .refreshable { await model.load(reset: true) }
        .sheet(isPresented: $showLogin) { LoginView() }
    }
}
