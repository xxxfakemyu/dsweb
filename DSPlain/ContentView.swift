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

struct Msg: Identifiable, Equatable {
    let id: String
    let role: Int   // 0 = me, 1 = ai
    let text: String
}

final class ChatStore: ObservableObject {
    weak var engine: WKWebView?

    @Published var messages: [Msg] = []
    @Published var title: String = "DeepSeek"
    @Published var rawMode = false
    @Published var loading = true
    @Published var banner: String?

    private var timer: Timer?
    private var lastSig = ""

    func start() {
        stop()
        let t = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.pull()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func pull() {
        engine?.evaluateJavaScript("(window.__Q && window.__Q.read) ? window.__Q.read() : ''") { [weak self] value, _ in
            guard let self = self else { return }
            guard let s = value as? String, !s.isEmpty, let data = s.data(using: .utf8) else { return }
            guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }

            var items: [Msg] = []
            for (i, obj) in arr.enumerated() {
                let role = (obj["role"] as? Int) ?? 1
                let text = ((obj["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                items.append(Msg(id: "\(i)-\(role)", role: role, text: text))
            }

            let sig = items.map { "\($0.role)|\($0.text.count)|\($0.text.prefix(24))" }.joined(separator: "§")
            if sig != self.lastSig {
                self.lastSig = sig
                self.messages = items
            }
        }
        engine?.evaluateJavaScript("document.title") { [weak self] v, _ in
            guard let self = self, let t = v as? String else { return }
            var n = t
            for s in [" - DeepSeek", "DeepSeek - ", " | DeepSeek"] { n = n.replacingOccurrences(of: s, with: "") }
            n = n.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty && n != self.title { self.title = n }
        }
    }

    func send(_ text: String, done: @escaping (Bool) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { done(false); return }
        let lit = (try? JSONSerialization.data(withJSONObject: trimmed, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        let code = "(window.__Q && window.__Q.send) ? window.__Q.send(\(lit)) : 'nojs'"
        engine?.evaluateJavaScript(code) { [weak self] v, _ in
            let r = (v as? String) ?? "err"
            DispatchQueue.main.async {
                if r == "ok" {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    self?.banner = nil
                    done(true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.pull() }
                } else {
                    self?.banner = "没发出去（\(r)），点右上切网页发"
                    done(false)
                }
            }
        }
    }

    func newChat() {
        engine?.evaluateJavaScript("(window.__Q && window.__Q.newchat) ? window.__Q.newchat() : location.href='https://chat.deepseek.com/'", completionHandler: nil)
    }

    func saveURL() {
        if let u = engine?.url?.absoluteString, u.contains("chat.deepseek.com") {
            UserDefaults.standard.set(u, forKey: "qx.lastURL.v10")
        }
    }
}

struct RootView: View {
    @StateObject private var store = ChatStore()
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            EngineView(store: store)
                .opacity(store.rawMode ? 1 : 0.02)
                .allowsHitTesting(store.rawMode)
                .ignoresSafeArea()

            if !store.rawMode {
                NativeChatView(store: store)
            } else {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            store.rawMode = false
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left")
                                Text("返回")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .foregroundColor(.white)
                        }
                        .padding(.trailing, 16)
                        .padding(.bottom, 26)
                    }
                }
            }
        }
        .onAppear { store.start() }
        .onDisappear { store.stop() }
        .onChange(of: phase) { newPhase in
            if newPhase == .active { store.start() } else { store.saveURL() }
        }
    }
}

/* ---------------- 原生聊天界面 ---------------- */

struct NativeChatView: View {
    @ObservedObject var store: ChatStore
    @State private var draft = ""
    @Environment(\.colorScheme) private var scheme

    private var pageBg: Color {
        scheme == .dark ? Color(red: 0.067, green: 0.067, blue: 0.067) : Color(red: 0.929, green: 0.929, blue: 0.929)
    }
    private var barBg: Color {
        scheme == .dark ? Color(red: 0.102, green: 0.102, blue: 0.102) : Color(red: 0.949, green: 0.949, blue: 0.949)
    }
    private var inputBg: Color {
        scheme == .dark ? Color(red: 0.173, green: 0.173, blue: 0.173) : .white
    }
    private var textColor: Color {
        scheme == .dark ? Color(white: 0.92) : Color(red: 0.09, green: 0.09, blue: 0.09)
    }
    private var mineBg: Color {
        scheme == .dark ? Color(red: 0.18, green: 0.49, blue: 0.33) : Color(red: 0.584, green: 0.925, blue: 0.412)
    }
    private var otherBg: Color {
        scheme == .dark ? Color(red: 0.122, green: 0.122, blue: 0.122) : .white
    }
    private var mineText: Color {
        scheme == .dark ? .white : Color(red: 0.07, green: 0.07, blue: 0.07)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            messageList
            inputBar
        }
        .background(pageBg.ignoresSafeArea())
    }

    private var header: some View {
        ZStack {
            barBg
            HStack(spacing: 0) {
                Button { store.rawMode = true } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 52, height: 44)
                }
                Spacer(minLength: 0)
                Text(store.title)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundColor(textColor)
                Spacer(minLength: 0)
                Button { store.newChat() } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 52, height: 44)
                }
            }
            .foregroundColor(textColor)
        }
        .frame(height: 44)
        .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: scheme == .dark ? 0.22 : 0.87)), alignment: .bottom)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if store.messages.isEmpty {
                        Text(store.loading ? "加载中…" : "发一条消息开始聊天")
                            .font(.system(size: 14))
                            .foregroundColor(.secondary)
                            .padding(.top, 120)
                    }
                    ForEach(store.messages) { m in
                        row(m).id(m.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .onChange(of: store.messages.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private func row(_ m: Msg) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if m.role == 0 { Spacer(minLength: 40) }
            Text(m.text)
                .font(.system(size: 15.5))
                .foregroundColor(m.role == 0 ? mineText : textColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(m.role == 0 ? mineBg : otherBg)
                )
                .frame(maxWidth: UIScreen.main.bounds.width * 0.78, alignment: m.role == 0 ? .trailing : .leading)
            if m.role == 1 { Spacer(minLength: 40) }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity))
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            if let b = store.banner {
                HStack(spacing: 8) {
                    Text(b).font(.system(size: 12)).foregroundColor(.secondary)
                    Button("切网页发") { store.rawMode = true }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(red: 0.027, green: 0.757, blue: 0.376))
                }
                .padding(.vertical, 5)
            }
            HStack(spacing: 8) {
                TextField("发消息…", text: $draft)
                    .font(.system(size: 16))
                    .foregroundColor(textColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(inputBg))
                    .submitLabel(.send)
                    .onSubmit { submit() }

                Button { submit() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color(red: 0.027, green: 0.65, blue: 0.32)))
                }
                .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 4)
        }
        .background(barBg)
        .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: scheme == .dark ? 0.22 : 0.87)), alignment: .top)
    }

    private func submit() {
        let t = draft
        draft = ""
        store.send(t) { ok in
            if !ok { draft = t }
        }
    }
}

/* ---------------- 引擎 WebView ---------------- */

struct EngineView: UIViewRepresentable {
    @ObservedObject var store: ChatStore

    private static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static let js = #"""
    (function(){
      if (window.__Q) { return; }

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

      document.addEventListener('pointerup', function(e){
        var t = e.target, n = 0;
        while (t && t !== document.body && n < 5){
          var r = rect(t);
          if (r && r.width >= 18 && r.width <= 84 && r.height >= 18 && r.height <= 84){
            if (sameRow(t, document.querySelector('textarea')) && !isAttach(t)){
              if (r.left >= innerWidth * 0.5) sendBtn = t;
              break;
            }
          }
          t = t.parentElement; n++;
        }
      }, true);

      function read(){
        var items = [];
        var w = innerWidth;
        var mds = document.querySelectorAll('.ds-markdown');
        for (var i = 0; i < mds.length; i++){
          var el = mds[i], r = rect(el);
          if (!r || r.width < 40) continue;
          var p = el.parentElement;
          if (p && p.closest && p.closest('.ds-markdown')) continue;
          var t = (el.innerText || '').trim();
          if (!t) continue;
          items.push({y: r.top + scrollY, role: 1, text: t});
        }
        var divs = document.querySelectorAll('div');
        var seen = {};
        for (var j = 0; j < divs.length; j++){
          var d = divs[j], dr = rect(d);
          if (!dr || dr.width < 30 || dr.width > w * 0.86 || dr.height < 22) continue;
          var cs = getComputedStyle(d);
          if (parseFloat(cs.borderTopLeftRadius || '0') < 6) continue;
          var bg = cs.backgroundColor;
          if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') continue;
          if (dr.left + dr.width / 2 < w * 0.5) continue;
          if (d.querySelector('.ds-markdown')) continue;
          var tx = (d.innerText || '').trim();
          if (!tx || tx.length > 4000) continue;
          if (seen[tx]) continue;
          seen[tx] = 1;
          items.push({y: dr.top + scrollY, role: 0, text: tx});
        }
        items.sort(function(a,b){ return a.y - b.y; });
        return JSON.stringify(items);
      }

      window.__Q = {
        read: read,
        send: function(t){
          var ta = document.querySelector('textarea');
          if (!ta) return 'notextarea';
          try{
            var proto = Object.getPrototypeOf(ta);
            var desc = Object.getOwnPropertyDescriptor(proto, 'value');
            if (desc && desc.set) desc.set.call(ta, t);
            else ta.value = t;
          }catch(e){ ta.value = t; }
          ta.dispatchEvent(new Event('input', {bubbles:true}));
          ta.dispatchEvent(new Event('change', {bubbles:true}));
          var btn = findSend();
          if (!btn) return 'nobtn';
          press(btn);
          return 'ok';
        },
        menu: function(){
          var w = innerWidth;
          var hdr = null;
          var all = document.querySelectorAll('div,header');
          for (var i = 0; i < all.length; i++){
            var r = rect(all[i]);
            if (!r) continue;
            if (r.width > w * 0.88 && r.top <= 4 && r.height > 34 && r.height < 120){ hdr = all[i]; break; }
          }
          if (!hdr) return 'nohdr';
          var btns = hdr.querySelectorAll('button,[role="button"],div');
          var best = null, bestLeft = 1e9;
          for (var k = 0; k < btns.length; k++){
            var br = rect(btns[k]);
            if (!br) continue;
            if (br.width < 16 || br.width > 70 || br.height < 16 || br.height > 70) continue;
            if (br.left > w * 0.22) continue;
            if (br.left < bestLeft){ bestLeft = br.left; best = btns[k]; }
          }
          if (best){ press(best); return 'ok'; }
          return 'nobtn';
        },
        newchat: function(){ location.href = 'https://chat.deepseek.com/'; }
      };
    })();
    """#

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.websiteDataStore = .default()

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.customUserAgent = Self.ua
        wv.navigationDelegate = context.coordinator
        wv.uiDelegate = context.coordinator
        wv.isOpaque = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never

        store.engine = wv

        let saved = UserDefaults.standard.string(forKey: "qx.lastURL.v10")
        let url = (saved != nil && saved!.contains("chat.deepseek.com")) ? saved! : "https://chat.deepseek.com/"
        wv.load(URLRequest(url: URL(string: url)!))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(store: store) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let store: ChatStore

        init(store: ChatStore) { self.store = store }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.store.loading = false }
            if let u = webView.url?.absoluteString { UserDefaults.standard.set(u, forKey: "qx.lastURL.v10") }
            webView.evaluateJavaScript(EngineView.js, completionHandler: nil)
        }

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
            return nil
        }
    }
}
