import SwiftUI

struct CommentItem: Identifiable {
    let id: String
    let authorId: String
    let authorName: String
    let avatarURL: URL?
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

    func post(content: String, replyTo: CommentItem? = nil) async -> Bool {
        posting = true
        defer { posting = false }
        // Endpoint path is a best guess (not in reference material);
        // result code is surfaced so a miss is diagnosable from a screenshot.
        var body: [String: Any] = ["photoId": photoId, "content": content]
        if let replyTo {
            body["replyToCommentId"] = replyTo.id
            body["rootCommentId"] = replyTo.id
            if !replyTo.authorId.isEmpty {
                body["replyToUserId"] = replyTo.authorId
            }
        }
        let resp = await KSAPI.post(path: "/rest/v/photo/comment/add",
                                    body: body)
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
        let avatar = ((author?["headUrl"] as? String)
            ?? (author?["headerUrl"] as? String)
            ?? (author?["avatar"] as? String)
            ?? (dict["headurl"] as? String)).flatMap(URL.init(string:))
        let authorId = (dict["authorId"] as? String)
            ?? (author?["eid"] as? String) ?? (author?["id"] as? String) ?? ""
        return CommentItem(id: id, authorId: authorId,
                           authorName: name, avatarURL: avatar,
                           content: content,
                           likeCount: likes, timeText: timeText)
    }
}

/// Comment drawer, DouDuo DYCommentPanel metrics: subheadline semibold
/// "N 条评论" title, plain xmark close (44 hit area), 34 avatar rows,
/// caption name/time, subheadline body, outline-heart like count,
/// capsule input with text send button. Sheet corner radius 32 is set
/// at the presentation site (KSTheme.sheetCornerRadius).
struct CommentsView: View {
    @StateObject private var model: CommentsViewModel
    @ObservedObject private var session = Session.shared
    @State private var draft = ""
    @State private var showLogin = false
    @State private var replyTo: CommentItem? = nil
    @State private var showEmoji = false
    @FocusState private var inputFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(photoId: String) {
        _model = StateObject(wrappedValue: CommentsViewModel(photoId: photoId))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(model.comments.isEmpty
                     ? "评论" : "\(model.comments.count) 条评论")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .padding(.top, 8)

            KSDiagnosticView(status: model.status,
                             rawPreview: "",
                             failed: model.comments.isEmpty
                                 && model.status.contains("result=")
                                 && !model.status.contains("result=1"))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            Divider().overlay(Color.white.opacity(0.1))

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.comments) { comment in
                        row(comment)
                    }
                    if !model.comments.isEmpty {
                        if model.loading {
                            ProgressView().tint(.white)
                                .padding(.vertical, 16)
                        } else {
                            Button("加载更多评论") {
                                Task { await model.load(reset: false) }
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.vertical, 16)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if model.comments.isEmpty && !model.loading {
                    KSEmptyState(icon: "bubble.left.and.bubble.right",
                                 text: "暂无评论或加载失败，看上方状态")
                }
            }

            Divider().overlay(Color.white.opacity(0.1))

            if let replyTo {
                HStack(spacing: 6) {
                    Text("回复 @\(replyTo.authorName)：\(replyTo.content)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                    Spacer()
                    Button { self.replyTo = nil } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            if showEmoji {
                emojiPanel
            }

            HStack(spacing: 10) {
                Button {
                    showEmoji.toggle()
                    if showEmoji { inputFocused = false }
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 36, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                AvatarView(url: session.avatarURL,
                           name: session.userName.isEmpty ? "快" : session.userName,
                           size: 32, ring: false)
                TextField(replyTo == nil
                            ? (session.isLoggedIn ? "说点什么…" : "登录后发表评论")
                            : "回复 @\(replyTo!.authorName)…",
                          text: $draft)
                    .focused($inputFocused)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Color.white.opacity(0.08), in: Capsule())
                Button {
                    if !session.isLoggedIn {
                        showLogin = true
                    } else {
                        let text = draft.trimmingCharacters(in: .whitespaces)
                        if !text.isEmpty {
                            Task {
                                if await model.post(content: text,
                                                    replyTo: replyTo) {
                                    draft = ""
                                    replyTo = nil
                                }
                            }
                        }
                    }
                } label: {
                    Text(model.posting ? "发送中" : "发送")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(draft.isEmpty && session.isLoggedIn
                                         ? .white.opacity(0.35) : KSTheme.accent)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .disabled(model.posting)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(Color(white: 0.09))
        .environment(\.colorScheme, .dark)
        .task { await model.load(reset: true) }
        .refreshable { await model.load(reset: true) }
        .sheet(isPresented: $showLogin) { LoginView() }
    }

    private func row(_ comment: CommentItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(url: comment.avatarURL, name: comment.authorName,
                       size: 34, ring: false)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(comment.authorName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                    if !comment.timeText.isEmpty {
                        Text(comment.timeText)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.35))
                    }
                }
                Text(comment.content)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.92))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if !comment.likeCount.isEmpty {
                VStack(spacing: 2) {
                    Image(systemName: "heart")
                        .font(.system(size: 15, weight: .regular,
                                      design: .rounded))
                    Text(formatCount(comment.likeCount))
                        .font(.caption2.monospacedDigit())
                }
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 40)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            replyTo = comment
            inputFocused = true
        }
    }

    private var emojiPanel: some View {
        let emojis = ["😀","😂","🤣","😍","😘","😎","🤔","😴","😭","😱",
                      "👍","👏","🙏","💪","🔥","❤️","💯","🎉","🌹","🍺",
                      "🐶","🐱","🌸","⭐","⚡","💤","🤡","👀","🫡","🥰"]
        return LazyVGrid(
            columns: Array(repeating: GridItem(.flexible()), count: 8),
            spacing: 6) {
            ForEach(emojis, id: \.self) { emoji in
                Button { draft += emoji } label: {
                    Text(emoji).font(.system(size: 24))
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
