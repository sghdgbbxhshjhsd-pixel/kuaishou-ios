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
    @Environment(\.dismiss) private var dismiss

    init(photoId: String) {
        _model = StateObject(wrappedValue: CommentsViewModel(photoId: photoId))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drawer header: title centered, close button right.
            ZStack {
                VStack(spacing: 2) {
                    Text("评论")
                        .font(.system(size: 15, weight: .bold))
                    if !model.comments.isEmpty {
                        Text("\(model.comments.count) 条")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Text(model.status)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            List(model.comments) { comment in
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        Circle().fill(Color.primary.opacity(0.08))
                        Text(String(comment.authorName.prefix(1)).isEmpty
                             ? "快" : String(comment.authorName.prefix(1)))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(comment.authorName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Text(comment.timeText)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary.opacity(0.7))
                        }
                        Text(comment.content)
                            .font(.system(size: 15))
                            .lineSpacing(2)
                    }
                    Spacer(minLength: 4)
                    if !comment.likeCount.isEmpty {
                        VStack(spacing: 2) {
                            Image(systemName: "heart")
                                .font(.system(size: 14))
                            Text(formatCount(comment.likeCount))
                                .font(.system(size: 11).monospacedDigit())
                        }
                        .foregroundColor(.secondary)
                        .frame(width: 40)
                    }
                }
                .padding(.vertical, 4)
                .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .overlay {
                if model.comments.isEmpty && !model.loading {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 36))
                            .foregroundColor(.secondary.opacity(0.5))
                        Text("暂无评论或加载失败，看上方状态")
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                TextField(session.isLoggedIn ? "说点什么…" : "登录后发表评论", text: $draft)
                    .font(.system(size: 15))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                Button {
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
                } label: {
                    Text(model.posting ? "发送中" : "发送")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color(red: 1.0, green: 0.19, blue: 0.33)
                            .opacity(model.posting ? 0.5 : 1))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.posting)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color(.systemBackground))
        .task { await model.load(reset: true) }
        .refreshable { await model.load(reset: true) }
        .sheet(isPresented: $showLogin) { LoginView() }
    }
}
