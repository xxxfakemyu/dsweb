import SwiftUI
import WebKit

@main
struct GPTWebApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

final class WebBox: ObservableObject {
    weak var web: WKWebView?
    @Published var error: String?
    @Published var progress: Double = 0
    @Published var loading = true

    private var obs: NSKeyValueObservation?

    func attach(_ wv: WKWebView) {
        web = wv
        obs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
            DispatchQueue.main.async {
                self?.progress = view.estimatedProgress
                if view.estimatedProgress >= 1.0 {
                    self?.loading = false
                }
            }
        }
    }

    func reload() {
        error = nil
        loading = true
        web?.reload()
    }
}

struct ContentView: View {
    @StateObject private var box = WebBox()

    var body: some View {
        ZStack {
            Color(red: 0.93, green: 0.94, blue: 0.95).ignoresSafeArea()

            WebView(box: box)
                .ignoresSafeArea(edges: [.bottom, .horizontal])

            if box.loading {
                ProgressView()
            }

            if let error = box.error {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary)
                    Text(error)
                        .font(.system(size: 13))
                        .multilineTextAlignment(.center)
                        .foregroundColor(.primary)
                    Button("重试") { box.reload() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(22)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                .padding(34)
            }
        }
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var box: WebBox

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = Self.ua
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.allowsBackForwardNavigationGestures = true
        wv.scrollView.contentInsetAdjustmentBehavior = .automatic

        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulled), for: .valueChanged)
        wv.scrollView.refreshControl = refresh

        wv.load(URLRequest(url: URL(string: "https://chat.deepseek.com/")!))
        box.attach(wv)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(box: box) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let box: WebBox

        init(box: WebBox) { self.box = box }

        @objc func pulled(_ sender: UIRefreshControl) {
            box.web?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { sender.endRefreshing() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = nil
            }
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url {
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = "打不开页面：\(ns.localizedDescription)（\(ns.code)）\n如果手机没开代理，先开代理再点重试。"
            }
        }
    }
}
