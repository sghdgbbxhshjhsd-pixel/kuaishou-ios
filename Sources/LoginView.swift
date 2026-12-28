import SwiftUI
import WebKit

/// Web login page (QR scan / SMS code / slider captcha all happen inside
/// the page, handled by the user). Cookies are harvested from the web
/// view's data store and persisted via Session.
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = Session.shared
    @State private var status = "在页面里完成登录（扫码或短信验证码），滑块验证手动滑。登录后点右上角「完成」。"
    @State private var checking = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Text(status)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LoginWebView()
            }
            .navigationTitle("登录快手")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(checking ? "验证中…" : "完成") {
                        Task { await finish() }
                    }
                    .disabled(checking)
                }
            }
        }
    }

    @MainActor
    private func finish() async {
        checking = true
        defer { checking = false }
        let cookies = await LoginWebView.harvestCookies()
        session.save(cookies: cookies)
        let resp = await KSAPI.refreshProfile()
        if resp.resultCode == 1 {
            status = "登录成功：\(session.userName)"
            dismiss()
        } else {
            status = "还没登录上（profile/get result=\(resp.resultCode.map(String.init) ?? "?")）。确认页面里已登录成功再点完成。响应：\(resp.rawPreview.prefix(200))"
        }
    }
}

struct LoginWebView: UIViewRepresentable {
    static let dataStore = WKWebsiteDataStore.default()

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.dataStore
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = FeedClient.userAgent
        // Passport login page: QR + SMS tabs, slider captcha when risk hits.
        if let url = URL(string: "https://passport.kuaishou.com/pc/account/login/?sid=kuaishou.server.webday7") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    /// Collect kuaishou-domain cookies from the web view store.
    static func harvestCookies() async -> [String: String] {
        await withCheckedContinuation { continuation in
            dataStore.httpCookieStore.getAllCookies { cookies in
                var dict: [String: String] = [:]
                for cookie in cookies where cookie.domain.contains("kuaishou") {
                    dict[cookie.name] = cookie.value
                }
                continuation.resume(returning: dict)
            }
        }
    }

    static func clearWebCookies() {
        dataStore.httpCookieStore.getAllCookies { cookies in
            for cookie in cookies where cookie.domain.contains("kuaishou") {
                dataStore.httpCookieStore.delete(cookie)
            }
        }
    }
}
