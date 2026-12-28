import SwiftUI
import WebKit

/// Web login page (QR scan / SMS code / slider captcha all happen inside
/// the page, handled by the user). Cookies are harvested from the web
/// view's data store and persisted via Session.
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = Session.shared
    @State private var status = "正在打开快手首页并唤起登录弹窗，稍等几秒。在弹窗里扫码或短信登录，滑块手动滑，登录后点右上角「完成」。若没弹窗，点页面左上角的「立即登录」。"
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
        // Open the official homepage and let the page itself build the
        // passport login URL (valid callback). Hand-building a passport
        // URL gets blocked with 跳转地址不合法. The script polls for the
        // 立即登录 button and clicks it to open the official login dialog.
        let script = WKUserScript(source: Self.autoClickLoginJS,
                                  injectionTime: .atDocumentEnd,
                                  forMainFrameOnly: true)
        config.userContentController.addUserScript(script)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = FeedClient.userAgent
        if let url = URL(string: "https://www.kuaishou.com/new-reco") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    private static let autoClickLoginJS = """
    (function() {
      if (window.__ksAutoLogin) return;
      window.__ksAutoLogin = true;
      var tries = 0;
      var timer = setInterval(function() {
        tries++;
        if (tries > 40) { clearInterval(timer); return; }
        var els = document.querySelectorAll('button, a, div, span');
        for (var i = 0; i < els.length; i++) {
          var t = (els[i].innerText || '').trim();
          if (t === '立即登录' || t === '登录') {
            els[i].click();
            clearInterval(timer);
            return;
          }
        }
      }, 500);
    })();
    """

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
