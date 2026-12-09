import SwiftUI
import WebKit

@main
struct DSApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

final class WebBox: ObservableObject {
    weak var web: WKWebView?
    @Published var error: String?
    @Published var loading = true
    private var obs: NSKeyValueObservation?

    func attach(_ wv: WKWebView) {
        web = wv
        obs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
            DispatchQueue.main.async {
                if v.estimatedProgress >= 1.0 { self?.loading = false }
            }
        }
    }

    func reload() {
        error = nil
        loading = true
        web?.reload()
    }

    func saveURL() {
        if let u = web?.url?.absoluteString, u.contains("chat.deepseek.com") {
            UserDefaults.standard.set(u, forKey: "qx.lastURL.v9")
        }
    }
}

struct RootView: View {
    @StateObject private var box = WebBox()
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            (scheme == .dark ? Color.black : Color.white).ignoresSafeArea()
            WebView(box: box).ignoresSafeArea()

            if box.loading { ProgressView() }

            if box.error != nil {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 28)).foregroundColor(.gray)
                    Text(box.error ?? "").font(.system(size: 13)).multilineTextAlignment(.center)
                    Button("重试") { box.reload() }.buttonStyle(.borderedProminent)
                }
                .padding(22)
                .background(RoundedRectangle(cornerRadius: 16).fill(scheme == .dark ? Color(white: 0.12) : .white))
                .padding(34)
            }
        }
        .onChange(of: phase) { newPhase in
            if newPhase != .active { box.saveURL() }
        }
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var box: WebBox

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static let js = #"""
    (function(){
      if (window.__qx9){ return; }
      window.__qx9 = true;

      function rect(el){ try{ return el.getBoundingClientRect(); }catch(e){ return null; } }

      var sendBtn = null;

      function isAttach(el){
        var files = document.querySelectorAll('input[type="file"]');
        for (var i = 0; i < files.length; i++){ if (el.contains && el.contains(files[i])) return true; }
        return false;
      }

      function sameRow(el, ta){
        if (!ta) return true;
        var tr = rect(ta), r = rect(el);
        if (!tr || !r) return false;
        return !(r.bottom < tr.top - 110 || r.top > tr.bottom + 95);
      }

      document.addEventListener('pointerup', function(e){
        var t = e.target, hits = 0;
        while (t && t !== document.body && hits < 5){
          var r = rect(t);
          if (r && r.width >= 18 && r.width <= 84 && r.height >= 18 && r.height <= 84){
            if (sameRow(t, document.querySelector('textarea')) && !isAttach(t)){
              if (r.left >= innerWidth * 0.5) sendBtn = t;
              break;
            }
          }
          t = t.parentElement; hits++;
        }
      }, true);

      function findSend(){
        var ta = document.querySelector('textarea');
        if (!ta) return null;
        var w = innerWidth;

        if (sendBtn && document.contains(sendBtn)){
          var sr = rect(sendBtn);
          if (sr && sr.width > 10 && sr.width < 96 && sr.height > 10 && sr.right > w * 0.6) return sendBtn;
          sendBtn = null;
        }

        var all = document.querySelectorAll('button,[role="button"]');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = rect(el);
          if (!r) continue;
          if (r.width < 12 || r.width > 96) continue;
          if (!sameRow(el, ta)) continue;
          var s = (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.getAttribute('data-testid') || '');
          if (/发送|send/i.test(s) && !isAttach(el)){ sendBtn = el; return el; }
        }

        var cands = [];
        for (var k = 0; k < all.length; k++){
          var e2 = all[k], r2 = rect(e2);
          if (!r2) continue;
          if (r2.width < 20 || r2.width > 84 || r2.height < 20 || r2.height > 84) continue;
          if (r2.left < w * 0.55) continue;
          if (!sameRow(e2, ta)) continue;
          if (isAttach(e2)) continue;
          if (!e2.querySelector('svg')) continue;
          if (e2.getAttribute('aria-disabled') === 'true') continue;
          cands.push(e2);
        }
        if (cands.length){
          cands.sort(function(a,b){ return rect(b).right - rect(a).right; });
          sendBtn = cands[0];
          return cands[0];
        }
        return null;
      }

      function press(el){
        if (!el) return;
        var r = rect(el);
        if (!r) return;
        var cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        var seq = ['pointerdown','mousedown','pointerup','mouseup','click'];
        for (var i = 0; i < seq.length; i++){
          var t = seq[i];
          try{
            var ev;
            if (t.indexOf('pointer') === 0 && typeof PointerEvent !== 'undefined'){
              ev = new PointerEvent(t, {bubbles:true, cancelable:true, composed:true, clientX:cx, clientY:cy, button:0, buttons:(t==='pointerdown'?1:0), pointerId:1, pointerType:'touch', isPrimary:true});
            } else {
              ev = new MouseEvent(t, {bubbles:true, cancelable:true, composed:true, clientX:cx, clientY:cy, button:0});
            }
            el.dispatchEvent(ev);
          }catch(e){}
        }
      }

      function isInput(t){
        if (!t) return false;
        if (t.tagName === 'TEXTAREA') return true;
        if (t.tagName === 'INPUT' && (t.type === 'text' || t.type === 'search' || !t.type)) return true;
        return false;
      }

      function onKey(e){
        if (e.isComposing || e.keyCode === 229) return;
        if (e.key !== 'Enter' && e.keyCode !== 13) return;
        var t = e.target;
        if (!isInput(t)) return;
        if (document.activeElement !== t) return;
        if (!(t.value || '').trim()) return;
        var btn = findSend();
        if (!btn) return;
        e.preventDefault();
        e.stopPropagation();
        press(btn);
        try{ window.webkit.messageHandlers.qx.postMessage('sent'); }catch(err){}
      }

      document.addEventListener('keydown', onKey, true);

      var lastHref = location.href;
      setInterval(function(){
        if (location.href !== lastHref){
          lastHref = location.href;
          try{ window.webkit.messageHandlers.qx.postMessage('url:' + location.href); }catch(e){}
        }
      }, 1500);
    })();
    """#

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()

        let cc = WKUserContentController()
        cc.add(context.coordinator, name: "qx")
        config.userContentController = cc

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = Self.ua
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.allowsBackForwardNavigationGestures = true
        wv.isOpaque = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never

        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulled), for: .valueChanged)
        wv.scrollView.refreshControl = refresh

        box.attach(wv)

        let saved = UserDefaults.standard.string(forKey: "qx.lastURL.v9")
        let url = (saved != nil && saved!.contains("chat.deepseek.com")) ? saved! : "https://chat.deepseek.com/"
        wv.load(URLRequest(url: URL(string: url)!))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(box: box) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let box: WebBox

        init(box: WebBox) { self.box = box }

        @objc func pulled(_ sender: UIRefreshControl) {
            box.web?.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { sender.endRefreshing() }
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let s = message.body as? String else { return }
            if s == "sent" {
                DispatchQueue.main.async { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            } else if s.hasPrefix("url:") {
                UserDefaults.standard.set(String(s.dropFirst(4)), forKey: "qx.lastURL.v9")
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = nil
            }
            if let u = webView.url?.absoluteString { UserDefaults.standard.set(u, forKey: "qx.lastURL.v9") }
            webView.evaluateJavaScript(WebView.js, completionHandler: nil)
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
            return nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            report(error)
        }

        private func report(_ error: Error) {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = "打不开页面：\(ns.localizedDescription)（\(ns.code)）"
            }
        }
    }
}
