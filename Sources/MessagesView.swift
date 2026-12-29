import SwiftUI

/// Messages tab. No reference material covers Kuaishou web IM at all
/// (no conversation/history/send endpoints), so this tries the most
/// plausible REST shapes in order and shows every result code + raw
/// head on screen — a screenshot is enough to see which, if any, the
/// server recognises. UI is complete so a working endpoint drops in.

struct Conversation: Identifiable {
    let id: String
    let name: String
    let avatarURL: URL?
    let lastText: String
    let unread: String
}

@MainActor
final class MessagesModel: ObservableObject {
    @Published var conversations: [Conversation] = []
    @Published var status = "加载会话中…"
    @Published var rawPreview = ""
    @Published var loading = false

    /// Candidate list endpoints, tried in order until one returns
    /// result=1 with a recognisable list.
    private let candidates: [(path: String, body: [String: Any])] = [
        ("/rest/v/message/conversation/list", ["pcursor": ""]),
        ("/rest/v/im/conversation/list", ["pcursor": ""]),
        ("/rest/v/message/list", ["pcursor": ""]),
    ]

    func load() async {
        if loading { return }
        loading = true
        defer { loading = false }
        var notes: [String] = []
        for candidate in candidates {
            let resp = await KSAPI.post(
                path: candidate.path, body: candidate.body,
                referer: "https://www.kuaishou.com/message")
            notes.append("\(candidate.path) → HTTP \(resp.httpStatus ?? -1)"
                         + " result=\(resp.resultCode.map(String.init) ?? "?")")
            let list = Self.findList(resp.json)
            if resp.resultCode == 1, !list.isEmpty {
                conversations = list.compactMap(Self.parse)
                status = "会话接口 \(candidate.path) result=1"
                    + " · \(conversations.count) 个会话"
                rawPreview = ""
                return
            }
            if resp.resultCode == 1 {
                status = "会话接口 \(candidate.path) result=1 但列表为空"
                rawPreview = resp.rawPreview
                conversations = []
                return
            }
        }
        conversations = []
        status = "会话接口都没通（私信接口无公开资料，逐个试的）："
            + notes.joined(separator: "；")
    }

    static func findList(_ json: [String: Any]) -> [[String: Any]] {
        for key in ["conversations", "list", "sessions", "chats", "data"] {
            if let list = json[key] as? [[String: Any]] { return list }
            if let dict = json[key] as? [String: Any] {
                let inner = findList(dict)
                if !inner.isEmpty { return inner }
            }
        }
        return []
    }

    static func parse(_ dict: [String: Any]) -> Conversation? {
        let user = (dict["user"] as? [String: Any])
            ?? (dict["targetUser"] as? [String: Any]) ?? dict
        let id = (dict["conversationId"] as? String)
            ?? (dict["id"] as? String)
            ?? (user["eid"] as? String) ?? UUID().uuidString
        let name = (user["name"] as? String)
            ?? (user["userName"] as? String) ?? "快手用户"
        let avatar = ((user["headUrl"] as? String)
            ?? (user["headerUrl"] as? String)).flatMap(URL.init(string:))
        let last = (dict["lastMessage"] as? String)
            ?? ((dict["lastMessage"] as? [String: Any])?["content"] as? String)
            ?? (dict["content"] as? String) ?? ""
        let unread = (dict["unreadCount"] as? Int).map(String.init) ?? ""
        return Conversation(id: id, name: name, avatarURL: avatar,
                            lastText: last, unread: unread)
    }
}

struct MessagesView: View {
    @StateObject private var model = MessagesModel()
    @ObservedObject private var session = Session.shared
    @State private var chat: Conversation? = nil
    let onLogin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("消息")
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
                             failed: model.conversations.isEmpty && !model.loading)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            if !session.isLoggedIn {
                HStack(spacing: 10) {
                    Text("私信需要登录")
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
                if model.conversations.isEmpty {
                    KSEmptyState(icon: "message",
                                 text: model.loading ? "加载中…"
                                     : "暂无会话，看上方接口状态")
                        .padding(.top, 80)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(model.conversations) { conv in
                            Button { chat = conv } label: { row(conv) }
                                .buttonStyle(.plain)
                            Divider().overlay(Color.white.opacity(0.08))
                                .padding(.leading, 76)
                        }
                    }
                    .padding(.bottom, 90)
                }
            }
            .refreshable { await model.load() }
        }
        .background(Color.black)
        .task { await model.load() }
        .sheet(item: $chat) { conv in
            ChatView(conversation: conv)
                .ksSheetCornerRadius()
        }
    }

    private func row(_ conv: Conversation) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: conv.avatarURL, name: conv.name,
                       size: 52, ring: false)
            VStack(alignment: .leading, spacing: 3) {
                Text(conv.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(conv.lastText.isEmpty ? " " : conv.lastText)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer()
            if !conv.unread.isEmpty, conv.unread != "0" {
                Text(conv.unread)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(KSTheme.accent, in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: - Chat page

struct ChatMessage: Identifiable {
    let id: String
    let text: String
    let mine: Bool
}

@MainActor
final class ChatModel: ObservableObject {
    @Published var messages: [ChatMessage] = []
    @Published var status = "加载聊天记录中…"
    let conversation: Conversation

    init(conversation: Conversation) { self.conversation = conversation }

    func load() async {
        let candidates: [(String, [String: Any])] = [
            ("/rest/v/message/history",
             ["conversationId": conversation.id, "pcursor": ""]),
            ("/rest/v/im/message/list",
             ["conversationId": conversation.id, "pcursor": ""]),
        ]
        var notes: [String] = []
        for (path, body) in candidates {
            let resp = await KSAPI.post(
                path: path, body: body,
                referer: "https://www.kuaishou.com/message")
            notes.append("\(path) result=\(resp.resultCode.map(String.init) ?? "?")")
            if resp.resultCode == 1 {
                let list = MessagesModel.findList(resp.json)
                messages = list.compactMap { dict in
                    let text = (dict["content"] as? String)
                        ?? (dict["text"] as? String) ?? ""
                    if text.isEmpty { return nil }
                    let mine = (dict["fromSelf"] as? Bool)
                        ?? (dict["isSelf"] as? Bool) ?? false
                    return ChatMessage(
                        id: (dict["id"] as? String) ?? UUID().uuidString,
                        text: text, mine: mine)
                }
                status = "聊天记录 \(path) result=1 · \(messages.count) 条"
                return
            }
        }
        status = "聊天记录接口没通：" + notes.joined(separator: "；")
    }

    func send(_ text: String) async {
        messages.append(ChatMessage(id: UUID().uuidString, text: text,
                                    mine: true))
        let resp = await KSAPI.post(
            path: "/rest/v/message/send",
            body: ["conversationId": conversation.id, "content": text],
            referer: "https://www.kuaishou.com/message")
        status = "发送 result=\(resp.resultCode.map(String.init) ?? "?")"
            + " \(resp.rawPreview.prefix(160))"
    }
}

struct ChatView: View {
    @StateObject private var model: ChatModel
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss

    init(conversation: Conversation) {
        _model = StateObject(wrappedValue: ChatModel(conversation: conversation))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AvatarView(url: model.conversation.avatarURL,
                           name: model.conversation.name, size: 36, ring: false)
                Text(model.conversation.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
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

            KSDiagnosticView(status: model.status, rawPreview: "",
                             failed: model.messages.isEmpty)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.messages) { msg in
                            HStack {
                                if msg.mine { Spacer(minLength: 60) }
                                Text(msg.text)
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(
                                        msg.mine ? KSTheme.accent
                                            : Color.white.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 18))
                                if !msg.mine { Spacer(minLength: 60) }
                            }
                            .id(msg.id)
                        }
                        if model.messages.isEmpty {
                            Text("暂无消息，看上方接口状态")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.5))
                                .padding(.top, 40)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .onChange(of: model.messages.count) { _ in
                    if let last = model.messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("发消息…", text: $draft)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(Color.white.opacity(0.08), in: Capsule())
                Button("发送") {
                    let text = draft.trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty {
                        draft = ""
                        Task { await model.send(text) }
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
        .task { await model.load() }
    }
}
