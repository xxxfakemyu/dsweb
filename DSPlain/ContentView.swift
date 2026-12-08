import SwiftUI
import WebKit

@main
struct DSApp: App {
    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.dark)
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
        obs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
            DispatchQueue.main.async {
                self?.progress = v.estimatedProgress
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
            UserDefaults.standard.set(u, forKey: "qx.lastURL.v5")
        }
    }
}

struct RootView: View {
    @StateObject private var box = WebBox()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Color(red: 0.067, green: 0.067, blue: 0.067).ignoresSafeArea()

            WebView(box: box).ignoresSafeArea()

            if box.loading { ProgressView().tint(.white) }

            if box.error != nil {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 28)).foregroundColor(.gray)
                    Text(box.error ?? "").font(.system(size: 13)).multilineTextAlignment(.center).foregroundColor(.white)
                    Button("重试") { box.reload() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.027, green: 0.757, blue: 0.376))
                }
                .padding(22)
                .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.12)))
                .padding(34)
            }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { box.saveURL() }
        }
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var box: WebBox

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static let js = #"""
    (function(){
      if (window.__qx5) { window.__qx5ref && window.__qx5ref(); return; }
      window.__qx5 = true;

      var TOP = window.__QX_TOP || 0;
      var BOT = window.__QX_BOT || 0;
      var GREEN = '#07C160';
      var MYBUBBLE = '#2E7D54';
      var BAR = '#1A1A1A';
      var LINE = '#2A2A2A';

      function set(el, k, v){
        if(!el) return;
        try{ if (el.style.getPropertyValue(k) !== v) el.style.setProperty(k, v, 'important'); }catch(e){}
      }
      function setMany(el, obj){ if(!el) return; for (var k in obj) set(el, k, obj[k]); }

      var headerEl = null, headerLocked = false;

      function findHeader(){
        var w = innerWidth, best = null, bestH = 0;
        var all = document.querySelectorAll('div,header');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = el.getBoundingClientRect();
          if (r.width < w * 0.85 || r.top > 3) continue;
          if (r.height < 34 || r.height > 130) continue;
          if (r.height > bestH){ bestH = r.height; best = el; }
        }
        return best;
      }

      function findComposer(){
        var w = innerWidth, h = innerHeight, best = null, bestTop = 1e9;
        var all = document.querySelectorAll('div,form');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = el.getBoundingClientRect();
          if (r.width < w * 0.8) continue;
          if (r.bottom < h - 280) continue;
          if (r.height < 70 || r.height > 320) continue;
          if (!el.querySelector('textarea')) continue;
          if (r.top < bestTop){ bestTop = r.top; best = el; }
        }
        return best;
      }
      var composerEl = null;

      function paintHeader(){
        if (!headerLocked){ headerEl = findHeader(); }
        if (!headerEl) return;
        headerLocked = true;
        setMany(headerEl, {
          'background-color': GREEN,
          'background-image': 'none',
          'padding-top': (TOP + 2) + 'px',
          'height': (TOP + 52) + 'px',
          'box-shadow': 'none',
          'backdrop-filter': 'none',
          '-webkit-backdrop-filter': 'none',
          'border-bottom': 'none'
        });
      }

      function paintComposer(){
        if (!composerEl) composerEl = findComposer();
        if (!composerEl) return;
        setMany(composerEl, {
          'background-color': BAR,
          'background-image': 'none',
          'padding-bottom': BOT + 'px',
          'border-top': '0.5px solid ' + LINE
        });
      }

      function paintBubbles(){
        var w = innerWidth;
        var all = document.querySelectorAll('div');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = el.getBoundingClientRect();
          if (r.width < 24 || r.width > w * 0.82) continue;
          if (r.height < 20) continue;
          if (composerEl && composerEl.contains(el)) continue;
          var cs = getComputedStyle(el);
          if (cs.borderTopLeftRadius === '0px') continue;
          var bg = cs.backgroundColor;
          if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') continue;
          if (r.left + r.width / 2 < w * 0.5) continue;
          set(el, 'background-color', MYBUBBLE);
        }
      }

      function press(el){
        if (!el) return;
        var r = el.getBoundingClientRect();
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

      function findSend(){
        var comp = composerEl || findComposer() || document.body;
        var w = innerWidth;

        var byLabel = comp.querySelectorAll('button,[role="button"]');
        for (var i = 0; i < byLabel.length; i++){
          var el = byLabel[i];
          var s = (el.getAttribute('aria-label') || '') + ' ' + (el.getAttribute('title') || '') + ' ' + (el.getAttribute('data-testid') || '');
          var r = el.getBoundingClientRect();
          if (r.width < 12 || r.width > 90) continue;
          if (/发送|send/i.test(s)) return el;
        }

        var files = comp.querySelectorAll('input[type="file"]');
        if (files.length){
          var f = files[0], attach = null, p = f;
          while (p && p !== comp.parentElement){
            if (p.getAttribute && (p.tagName === 'BUTTON' || p.getAttribute('role') === 'button')){ attach = p; break; }
            p = p.parentElement;
          }
          if (!attach) attach = f.parentElement;
          var row = attach.parentElement;
          if (row){
            var ar = attach.getBoundingClientRect();
            var best = null, bestRight = 0;
            for (var k = 0; k < row.children.length; k++){
              var ch = row.children[k];
              if (ch === attach) continue;
              var cr = ch.getBoundingClientRect();
              if (cr.width < 16 || cr.width > 90 || cr.height < 16 || cr.height > 90) continue;
              if (cr.left < ar.right - 8) continue;
              if (cr.right > bestRight){ bestRight = cr.right; best = ch; }
            }
            if (best && bestRight > w * 0.5) return best;
          }
        }

        var cands = [], all = comp.querySelectorAll('button,[role="button"]');
        for (var j = 0; j < all.length; j++){
          var e2 = all[j], rr = e2.getBoundingClientRect();
          if (rr.width < 14 || rr.width > 80 || rr.height < 14 || rr.height > 80) continue;
          if (rr.left < w * 0.55) continue;
          if (e2.querySelector('input[type="file"]')) continue;
          cands.push(e2);
        }
        if (cands.length){
          cands.sort(function(a,b){ return b.getBoundingClientRect().right - a.getBoundingClientRect().right; });
          return cands[0];
        }
        return null;
      }

      var toastEl = null;
      function toast(msg){
        if (toastEl) toastEl.remove();
        toastEl = document.createElement('div');
        toastEl.textContent = msg;
        toastEl.style.cssText = 'position:fixed;left:50%;bottom:130px;transform:translateX(-50%);background:rgba(0,0,0,.85);color:#fff;font:14px -apple-system;padding:9px 16px;border-radius:18px;z-index:99999;pointer-events:none';
        document.body.appendChild(toastEl);
        setTimeout(function(){ if (toastEl){ toastEl.style.opacity = '0'; } }, 1400);
        setTimeout(function(){ if (toastEl){ toastEl.remove(); toastEl = null; } }, 1800);
      }

      function isComposerInput(t){
        if (!t) return false;
        if (t.tagName === 'TEXTAREA') return true;
        if (t.tagName === 'INPUT' && (t.type === 'text' || t.type === 'search' || !t.type)) return true;
        return false;
      }

      function onKey(e){
        if (e.isComposing || e.keyCode === 229) return;
        if (e.key !== 'Enter' && e.keyCode !== 13) return;
        if (!isComposerInput(e.target)) return;
        var v = e.target.value || '';
        if (!v.trim()) return;
        var btn = findSend();
        if (!btn){ toast('没找到发送按钮，请点右下角箭头'); return; }
        e.preventDefault();
        e.stopPropagation();
        press(btn);
        try{ window.webkit.messageHandlers.qx.postMessage('sent'); }catch(err){}
      }

      window.__qx5ref = function(){ paintHeader(); paintComposer(); paintBubbles(); };
      document.addEventListener('keydown', onKey, true);

      var tries = 0;
      (function tick(){
        tries++;
        paintHeader();
        paintComposer();
        paintBubbles();
        if (tries < 40) setTimeout(tick, 600);
      })();

      var pending = null;
      try{
        var mo = new MutationObserver(function(){
          clearTimeout(pending);
          pending = setTimeout(function(){ paintHeader(); paintComposer(); paintBubbles(); }, 400);
        });
        mo.observe(document.body, {childList:true, subtree:true});
      }catch(e){}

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
        wv.backgroundColor = UIColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1)
        wv.scrollView.backgroundColor = UIColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1)
        wv.scrollView.contentInsetAdjustmentBehavior = .never

        let refresh = UIRefreshControl()
        refresh.tintColor = .gray
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulled), for: .valueChanged)
        wv.scrollView.refreshControl = refresh

        box.attach(wv)

        let saved = UserDefaults.standard.string(forKey: "qx.lastURL.v5")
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
                DispatchQueue.main.async {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            } else if s.hasPrefix("url:") {
                let u = String(s.dropFirst(4))
                UserDefaults.standard.set(u, forKey: "qx.lastURL.v5")
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = nil
            }
            if let u = webView.url?.absoluteString { UserDefaults.standard.set(u, forKey: "qx.lastURL.v5") }

            let win = webView.window
            let top = Double(win?.safeAreaInsets.top ?? 47)
            let bot = Double(win?.safeAreaInsets.bottom ?? 34)
            let pre = "window.__QX_TOP=\(top);window.__QX_BOT=\(bot);"
            webView.evaluateJavaScript(pre + WebView.js, completionHandler: nil)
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
