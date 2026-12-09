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
    @Published var title: String = "DeepSeek"
    private var obs: NSKeyValueObservation?
    private var titleObs: NSKeyValueObservation?

    func attach(_ wv: WKWebView) {
        web = wv
        obs = wv.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in
            DispatchQueue.main.async {
                if v.estimatedProgress >= 1.0 { self?.loading = false }
            }
        }
        titleObs = wv.observe(\.title, options: [.new]) { [weak self] v, _ in
            DispatchQueue.main.async {
                var t = v.title ?? ""
                for s in [" - DeepSeek", "DeepSeek - ", " | DeepSeek"] { t = t.replacingOccurrences(of: s, with: "") }
                t = t.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.title = t.isEmpty ? "DeepSeek" : t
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
            UserDefaults.standard.set(u, forKey: "qx.lastURL.v6")
        }
    }

    func openHistory() {
        web?.evaluateJavaScript("window.__qx5menu && window.__qx5menu();", completionHandler: nil)
    }

    func newChat() {
        web?.evaluateJavaScript("window.__qx5new && window.__qx5new();", completionHandler: nil)
    }
}

struct RootView: View {
    @StateObject private var box = WebBox()
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    private var barColor: Color {
        scheme == .dark ? Color(red: 0.102, green: 0.102, blue: 0.102) : Color(red: 0.929, green: 0.929, blue: 0.929)
    }
    private var textColor: Color {
        scheme == .dark ? .white : Color(red: 0.07, green: 0.07, blue: 0.07)
    }
    private var pageColor: Color {
        scheme == .dark ? Color(red: 0.067, green: 0.067, blue: 0.067) : Color(red: 0.929, green: 0.929, blue: 0.929)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                barColor
                HStack(spacing: 0) {
                    Button { box.openHistory() } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 52, height: 44)
                    }
                    Spacer(minLength: 0)
                    Text(box.title)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 4)
                    Spacer(minLength: 0)
                    Button { box.newChat() } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 52, height: 44)
                    }
                }
                .foregroundColor(textColor)
            }
            .frame(height: 44)
            .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: scheme == .dark ? 0.25 : 0.82)), alignment: .bottom)

            ZStack {
                pageColor
                WebView(box: box)
                if box.loading { ProgressView().tint(scheme == .dark ? .white : .gray) }
                if box.error != nil {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 28)).foregroundColor(.gray)
                        Text(box.error ?? "").font(.system(size: 13)).multilineTextAlignment(.center).foregroundColor(textColor)
                        Button("重试") { box.reload() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(red: 0.027, green: 0.757, blue: 0.376))
                    }
                    .padding(22)
                    .background(RoundedRectangle(cornerRadius: 16).fill(scheme == .dark ? Color(white: 0.12) : .white))
                    .padding(34)
                }
            }
        }
        .background(barColor.ignoresSafeArea(edges: .top))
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
      if (window.__qx5){ window.__qx5ref && window.__qx5ref(); return; }
      window.__qx5 = true;

      var DARK = !!(window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches);
      var P = DARK ? {
        page: '#111111', bar: '#1A1A1A', mine: '#2E7D54', other: '#1F1F1F',
        input: '#2C2C2C', bar2: '#141414', text: '#E8E8E8', hairline: '#2A2A2A',
        hint: '#8A8A8A', code: '#242424', mineText: '#FFFFFF'
      } : {
        page: '#EDEDED', bar: '#EDEDED', mine: '#95EC69', other: '#FFFFFF',
        input: '#FFFFFF', bar2: '#F7F7F7', text: '#111111', hairline: '#E2E2E2',
        hint: '#B2B2B2', code: '#F0F0F0', mineText: '#111111'
      };

      function set(el, k, v){
        if(!el) return;
        try{ if (el.style.getPropertyValue(k) !== v) el.style.setProperty(k, v, 'important'); }catch(e){}
      }
      function setMany(el, obj){ if(!el) return; for (var k in obj) set(el, k, obj[k]); }
      function rect(el){ try{ return el.getBoundingClientRect(); }catch(e){ return null; } }

      /* ---------- 全局样式 ---------- */
      try{
        var st = document.createElement('style');
        st.id = 'qx5-css';
        st.textContent = [
          'html,body{background:' + P.page + ' !important;}',
          'body{-webkit-text-size-adjust:100%;-webkit-font-smoothing:antialiased;}',
          '*,*::before,*::after{transition:background-color .18s ease,color .18s ease,border-radius .18s ease,box-shadow .18s ease;}',
          'textarea{background:' + P.input + ' !important;color:' + P.text + ' !important;'
            + 'border-radius:8px !important;padding:11px 14px !important;border:none !important;'
            + 'font-size:16px !important;line-height:1.45 !important;min-height:44px !important;'
            + 'box-shadow:none !important;outline:none !important;}',
          'textarea::placeholder{color:' + P.hint + ' !important;}',
          '.ds-markdown{background:' + P.other + ' !important;color:' + P.text + ' !important;'
            + 'border-radius:10px !important;padding:11px 13px !important;margin:7px 0 !important;'
            + 'max-width:78% !important;font-size:15.5px !important;line-height:1.62 !important;'
            + 'box-shadow:0 0.5px 0 ' + P.hairline + ' !important;'
            + 'animation:qxIn .24s cubic-bezier(.22,.9,.32,1) both;}',
          '.ds-markdown *{color:' + P.text + ' !important;}',
          '.ds-markdown code{background:' + P.code + ' !important;border-radius:4px !important;padding:1px 4px !important;}',
          '@keyframes qxIn{from{opacity:0;transform:translateY(8px) scale(.985);}to{opacity:1;transform:none;}}',
          '::-webkit-scrollbar{display:none;}'
        ].join('\n');
        document.head.appendChild(st);
      }catch(e){}

      /* ---------- 找顶部原网页 header 并隐藏 ---------- */
      function findHeader(){
        var w = innerWidth, best = null, bestH = 0;
        var all = document.querySelectorAll('div,header');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = rect(el);
          if (!r) continue;
          if (r.width < w * 0.88 || r.top > 4) continue;
          if (r.height < 34 || r.height > 120) continue;
          if (r.height > bestH){ bestH = r.height; best = el; }
        }
        return best;
      }

      var headerEl = null, headerLocked = false, menuBtn = null;

      function findMenu(header){
        if (!header) return null;
        var w = innerWidth;
        var all = header.querySelectorAll('button,[role="button"],div');
        var best = null, bestLeft = 1e9;
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = rect(el);
          if (!r) continue;
          if (r.width < 16 || r.width > 70 || r.height < 16 || r.height > 70) continue;
          if (r.left > w * 0.22) continue;
          if (r.left < bestLeft){ bestLeft = r.left; best = el; }
        }
        return best;
      }

      function hideHeader(){
        if (!headerLocked){ headerEl = findHeader(); }
        if (!headerEl) return;
        headerLocked = true;
        menuBtn = menuBtn || findMenu(headerEl);
        set(headerEl, 'display', 'none');
      }

      window.__qx5menu = function(){
        var b = menuBtn || findMenu(headerEl || findHeader());
        if (b) press(b);
      };
      window.__qx5new = function(){ location.href = 'https://chat.deepseek.com/'; };

      /* ---------- 输入区 ---------- */
      function findComposer(){
        var ta = document.querySelector('textarea');
        if (!ta) return null;
        var best = ta.parentElement, p = ta;
        for (var i = 0; i < 6 && p; i++){
          p = p.parentElement;
          if (!p) break;
          var r = rect(p);
          if (!r) continue;
          if (r.width >= innerWidth * 0.85 && r.height >= 56 && r.height <= 360 && r.top > innerHeight * 0.35) best = p;
        }
        return best;
      }
      var composerEl = null;

      function paintComposer(){
        composerEl = findComposer();
        if (!composerEl) return;
        setMany(composerEl, {
          'background-color': P.bar2,
          'background-image': 'none',
          '-webkit-backdrop-filter': 'none',
          'backdrop-filter': 'none',
          'border-radius': '0px',
          'box-shadow': 'none',
          'border': 'none',
          'border-top': '0.5px solid ' + P.hairline,
          'padding': '6px 10px 4px'
        });
      }

      /* ---------- 页面底色 ---------- */
      function paintPage(){
        try{
          var md = document.querySelector('.ds-markdown');
          var node = md;
          for (var i = 0; i < 8 && node; i++){
            node = node.parentElement;
            if (!node || node === document.body) break;
            var r = rect(node);
            if (!r) continue;
            if (r.width >= innerWidth * 0.94 && r.height >= innerHeight * 0.5){
              set(node, 'background-color', P.page);
              set(node, 'background-image', 'none');
            }
          }
        }catch(e){}
      }

      /* ---------- 气泡 ---------- */
      function paintOwnBubbles(){
        var w = innerWidth;
        var all = document.querySelectorAll('div');
        for (var i = 0; i < all.length; i++){
          var el = all[i], r = rect(el);
          if (!r) continue;
          if (r.width < 24 || r.width > w * 0.84) continue;
          if (r.height < 18) continue;
          if (composerEl && composerEl.contains(el)) continue;
          if (el.className && String(el.className).indexOf('ds-markdown') >= 0) continue;
          var cs = getComputedStyle(el);
          if (cs.borderTopLeftRadius === '0px') continue;
          var bg = cs.backgroundColor;
          if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') continue;
          if (r.left + r.width / 2 < w * 0.5) continue;
          set(el, 'background-color', P.mine);
          set(el, 'color', P.mineText);
          set(el, 'border-radius', '10px');
        }
      }

      /* ---------- 发送按钮 ---------- */
      function overlaps(a, b){
        if (!a || !b) return false;
        return !(a.right < b.left - 4 || a.left > b.right + 4 || a.bottom < b.top - 4 || a.top > b.bottom + 4);
      }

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

      function remember(el){
        var r = rect(el);
        if (!r) return;
        if (r.width < 18 || r.width > 84 || r.height < 18 || r.height > 84) return;
        if (r.left < innerWidth * 0.5) return;
        if (isAttach(el)) return;
        sendBtn = el;
      }

      document.addEventListener('pointerup', function(e){
        var t = e.target;
        var hits = 0;
        while (t && t !== document.body && hits < 5){
          var r = rect(t);
          if (r && r.width >= 18 && r.width <= 84 && r.height >= 18 && r.height <= 84){
            if (sameRow(t, document.querySelector('textarea')) && !isAttach(t)) { remember(t); break; }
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

      var toastEl = null;
      function toast(msg){
        if (toastEl) toastEl.remove();
        toastEl = document.createElement('div');
        toastEl.textContent = msg;
        toastEl.style.cssText = 'position:fixed;left:50%;bottom:140px;transform:translateX(-50%);max-width:78vw;text-align:center;background:rgba(0,0,0,.85);color:#fff;font:13px -apple-system;padding:9px 16px;border-radius:18px;z-index:99999;pointer-events:none';
        document.body.appendChild(toastEl);
        setTimeout(function(){ if (toastEl){ toastEl.remove(); toastEl = null; } }, 2000);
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
        var v = (t.value || '').trim();
        if (!v) return;
        var btn = findSend();
        if (!btn) return;
        e.preventDefault();
        e.stopPropagation();
        press(btn);
        try{ window.webkit.messageHandlers.qx.postMessage('sent'); }catch(err){}
        setTimeout(function(){
          if ((t.value || '').trim() === v) toast('回车没发出去，请点右下角箭头');
        }, 700);
      }

      document.addEventListener('keydown', onKey, true);

      window.__qx5ref = function(){ hideHeader(); paintPage(); paintComposer(); paintOwnBubbles(); };

      var tries = 0;
      (function tick(){
        tries++;
        hideHeader();
        paintPage();
        paintComposer();
        paintOwnBubbles();
        if (tries < 40) setTimeout(tick, 600);
      })();

      var pending = null;
      try{
        var mo = new MutationObserver(function(){
          clearTimeout(pending);
          pending = setTimeout(function(){ hideHeader(); paintPage(); paintComposer(); paintOwnBubbles(); }, 350);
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
        wv.scrollView.contentInsetAdjustmentBehavior = .never

        let refresh = UIRefreshControl()
        refresh.tintColor = .gray
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.pulled), for: .valueChanged)
        wv.scrollView.refreshControl = refresh

        box.attach(wv)

        let saved = UserDefaults.standard.string(forKey: "qx.lastURL.v6")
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
                UserDefaults.standard.set(u, forKey: "qx.lastURL.v6")
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.box.loading = false
                self.box.error = nil
            }
            if let u = webView.url?.absoluteString { UserDefaults.standard.set(u, forKey: "qx.lastURL.v6") }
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
