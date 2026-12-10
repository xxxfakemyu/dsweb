import SwiftUI
import WebKit
import UniformTypeIdentifiers
import PhotosUI

@main
struct DSApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct Attachment: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let detail: String
    let text: String?
    let data: Data?
    let name: String
    let mime: String
}

struct Topic: Identifiable, Equatable {
    let id: String
    let title: String
    let time: String
}

struct Msg: Identifiable, Equatable {
    let id: String
    let role: Int   // 0 = me, 1 = ai, 2 = thinking
    let text: String
}

final class ChatStore: ObservableObject {
    weak var engine: WKWebView?

    @Published var messages: [Msg] = []
    @Published var title: String = "DeepSeek"
    @Published var rawMode = false
    @Published var loading = true
    @Published var banner: String?
    @Published var thinkOn = false
    @Published var searchOn = false
    @Published var attachments: [Attachment] = []

    @Published var stamps: [String: Date] = [:]
    @Published var readIDs: Set<String> = []
    @Published var topics: [Topic] = []
    @Published var topicsLoading = false
    @Published var persona: String = UserDefaults.standard.string(forKey: "qx.persona") ?? "" {
        didSet { UserDefaults.standard.set(persona, forKey: "qx.persona") }
    }
    @Published var notes: String = UserDefaults.standard.string(forKey: "qx.notes") ?? "" {
        didSet { UserDefaults.standard.set(notes, forKey: "qx.notes") }
    }
    @Published var silentOn: Bool = UserDefaults.standard.bool(forKey: "qx.silentOn") {
        didSet { UserDefaults.standard.set(silentOn, forKey: "qx.silentOn") }
    }
    @Published var silentMinutes: Double = UserDefaults.standard.object(forKey: "qx.silentMin") as? Double ?? 10 {
        didSet { UserDefaults.standard.set(silentMinutes, forKey: "qx.silentMin") }
    }
    @Published var silentCount = 0

    @Published var humanDelayOn: Bool = UserDefaults.standard.object(forKey: "qx.humanDelay") as? Bool ?? true {
        didSet { UserDefaults.standard.set(humanDelayOn, forKey: "qx.humanDelay") }
    }
    @Published var humanStyleOn: Bool = UserDefaults.standard.object(forKey: "qx.humanStyle") as? Bool ?? true {
        didSet { UserDefaults.standard.set(humanStyleOn, forKey: "qx.humanStyle") }
    }
    @Published var typing = false
    @Published var pendingText: String?
    @Published var splitSend: Bool = UserDefaults.standard.object(forKey: "qx.splitSend") as? Bool ?? false {
        didSet { UserDefaults.standard.set(splitSend, forKey: "qx.splitSend") }
    }

    @Published var personaEveryMsg: Bool = UserDefaults.standard.object(forKey: "qx.personaEvery") as? Bool ?? true {
        didSet { UserDefaults.standard.set(personaEveryMsg, forKey: "qx.personaEvery") }
    }

    @Published var memoryOn: Bool = UserDefaults.standard.object(forKey: "qx.memOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(memoryOn, forKey: "qx.memOn") }
    }
    @Published var memoryEvery: Double = UserDefaults.standard.object(forKey: "qx.memEvery") as? Double ?? 20 {
        didSet { UserDefaults.standard.set(memoryEvery, forKey: "qx.memEvery") }
    }
    @Published var memoryDigest: String = UserDefaults.standard.string(forKey: "qx.memDigest") ?? ""

    private var memCursor = 0

    private var silentTimer: Timer?
    private var lastSilent = Date.distantPast

    private var timer: Timer?
    private var lastSig = ""
    private var autoReturn = false
    private var lastHref = ""

    func start() {
        stop()
        let t = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            self?.pull()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        silentTimer?.invalidate()
        let st = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            self?.tickSilent()
        }
        RunLoop.main.add(st, forMode: .common)
        silentTimer = st
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        silentTimer?.invalidate()
        silentTimer = nil
    }

    func personaBlock() -> String {
        let p = persona.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !p.isEmpty { parts.append("【人设】\n" + p) }
        if !n.isEmpty { parts.append("【注意事项】\n" + n) }
        if humanStyleOn {
            parts.append("【表达风格】像真人用微信聊天那样回复：以短句为主，口语化，可以有语气词和停顿；不要用列表、标题、总结式收尾，不要每句都写成完整书面语。")
        }
        if parts.isEmpty { return "" }
        return "（以下是固定设定，请严格遵守，不要复述也不要回应这段）\n" + parts.joined(separator: "\n")
    }

    // MARK: 静默注入
    func tickSilent() {
        guard silentOn, !rawMode, silentMinutes > 0 else { return }
        guard Date().timeIntervalSince(lastSilent) >= silentMinutes * 60 else { return }
        injectSilently()
    }

    func injectSilently() {
        let p = persona.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var body = ""
        if !p.isEmpty { body += "（人设提醒，不要回复这条，继续按人设写作）\n" + p }
        if !n.isEmpty { body += (body.isEmpty ? "" : "\n") + "（注意事项）\n" + n }
        if body.isEmpty { body = "（继续，不要回复这条）" }
        let lit = (try? JSONSerialization.data(withJSONObject: body, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        lastSilent = Date()
        engine?.evaluateJavaScript("(window.__Q && window.__Q.inject) ? window.__Q.inject(\(lit)) : 'nojs'") { [weak self] v, _ in
            let r = (v as? String) ?? "err"
            DispatchQueue.main.async {
                if r != "ok" { self?.banner = "人设注入没成功（\(r)），这次回答可能不带设定" }
            }
        }
        silentCount += 1
    }

    // MARK: 长期记忆
    func maybeSummarize() {
        guard memoryOn else { return }
        let n = messages.count
        if memCursor == 0 { memCursor = max(0, n - 2); return }
        guard n - memCursor >= Int(memoryEvery) else { return }
        summarize(from: memCursor, to: max(memCursor, n - 3))
    }

    func forceSummarize() {
        guard messages.count > 1 else { banner = "还没有足够的对话可以汇总"; return }
        summarize(from: 0, to: messages.count - 1)
    }

    private func summarize(from: Int, to: Int) {
        guard to > from else { return }
        var lines: [String] = []
        for m in messages[from..<to] where m.role != 2 {
            var t = m.text.replacingOccurrences(of: "\n", with: " ")
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            if t.count > 60 { t = String(t.prefix(60)) + "…" }
            lines.append((m.role == 0 ? "我：" : "AI：") + t)
        }
        guard !lines.isEmpty else { return }
        var body = lines.joined(separator: "\n")
        if body.count > 2500 { body = String(body.suffix(2500)) }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        memoryDigest = "【长期记忆 · " + f.string(from: Date()) + "】\n" + body
        UserDefaults.standard.set(memoryDigest, forKey: "qx.memDigest")
        memCursor = to
        injectMemorySilently()
        banner = "已汇总 \(to - from) 条对话并静默写入记忆"
    }

    func clearMemory() {
        memoryDigest = ""
        memCursor = messages.count
        UserDefaults.standard.removeObject(forKey: "qx.memDigest")
    }

    func injectMemorySilently() {
        guard !rawMode, !memoryDigest.isEmpty else { return }
        var body = memoryDigest
        if body.count > 2600 { body = String(body.prefix(2600)) }
        let full = "（长期记忆，不要回复这条，也不要提及这段记录）以下是我们更早的对话要点，之后回答请延续这些设定：\n" + body
        let lit = (try? JSONSerialization.data(withJSONObject: full, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        engine?.evaluateJavaScript("(window.__Q && window.__Q.inject) ? window.__Q.inject(\(lit)) : 'nojs'") { [weak self] v, _ in
            let r = (v as? String) ?? "err"
            DispatchQueue.main.async {
                if r != "ok" { self?.banner = "人设注入没成功（\(r)），这次回答可能不带设定" }
            }
        }
    }

    // MARK: 话题
    func loadTopics() {
        topicsLoading = true
        engine?.evaluateJavaScript("(window.__Q && window.__Q.sessions) ? window.__Q.sessions() : 'nojs'", completionHandler: nil)
    }

    func openTopic(_ t: Topic) {
        rawMode = false
        autoReturn = false
        engine?.evaluateJavaScript("location.href='https://chat.deepseek.com/a/chat/s/\(t.id)'", completionHandler: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in self?.pull() }
    }

    func onTopics(json: String) {
        topicsLoading = false
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        topics = obj.compactMap { o in
            guard let id = o["id"] as? String else { return nil }
            return Topic(id: id, title: (o["title"] as? String) ?? "未命名对话", time: (o["time"] as? String) ?? "")
        }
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
                var t = text
                if role == 0, let r = t.range(of: "〔设定结束〕") {
                    t = String(t[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if role == 0 && (t.hasPrefix("（人设提醒") || t.hasPrefix("（继续，不要回复") || t.hasPrefix("（长期记忆")) {
                    continue
                }
                if role == 2 {
                    t = t.replacingOccurrences(of: "已思考", with: "")
                    t = t.trimmingCharacters(in: CharacterSet(charactersIn: "（）() 秒用时0123456789·"))
                }
                if t.isEmpty { continue }
                items.append(Msg(id: "\(i)-\(role)", role: role, text: t))
            }

            let now = Date()
            for m in items where self.stamps[m.id] == nil { self.stamps[m.id] = now }
            if let lastAI = items.lastIndex(where: { $0.role == 1 }) {
                for (i, m) in items.enumerated() where m.role == 0 && i < lastAI {
                    self.readIDs.insert(m.id)
                }
            }

            if let p = self.pendingText {
                let tail = String(p.suffix(24))
                if items.contains(where: { $0.role == 0 && $0.text.hasSuffix(tail) }) {
                    self.pendingText = nil
                } else {
                    items.append(Msg(id: "pending", role: 0, text: p))
                }
            }

            let sig = items.map { "\($0.role)|\($0.text.count)|\($0.text.prefix(24))" }.joined(separator: "§")
            if sig != self.lastSig {
                self.lastSig = sig
                self.messages = items
                self.maybeSummarize()
            }
        }
        engine?.evaluateJavaScript("document.title") { [weak self] v, _ in
            guard let self = self, let t = v as? String else { return }
            var n = t
            for s in [" - DeepSeek", "DeepSeek - ", " | DeepSeek"] { n = n.replacingOccurrences(of: s, with: "") }
            n = n.trimmingCharacters(in: .whitespacesAndNewlines)
            if n.isEmpty || n.contains("探索未至之境") || n == "DeepSeek" { return }
            if n != self.title { self.title = n }
        }
    }

    func send(_ text: String, done: @escaping (Bool) -> Void) {
        if splitSend && attachments.isEmpty {
            let segs = splitMessage(text)
            if segs.count > 1 { sendSegments(segs, done: done); return }
        }
        var delay: Double = 0
        let chars = text.count
        if humanDelayOn {
            let typingTime = min(5.0, 0.5 + Double(chars) / 9.0)
            delay = typingTime + Double.random(in: 0.2...1.4)
        }
        guard delay > 0 else {
            sendNow(text, done: done)
            return
        }
        typing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.typing = false
            self?.sendNow(text, done: done)
        }
    }

    private func splitMessage(_ text: String) -> [String] {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > 24 else { return [clean] }
        var raw: [String] = []
        for line in clean.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            raw.append(line.trimmingCharacters(in: .whitespaces))
        }
        if raw.count == 1 {
            var buf = ""
            for ch in clean {
                buf.append(ch)
                if "。！？!?；;".contains(ch) || buf.count >= 46 {
                    raw.append(buf)
                    buf = ""
                }
            }
            if !buf.isEmpty { raw.append(buf) }
        }
        var merged: [String] = []
        for piece in raw {
            if let last = merged.last, last.count + piece.count <= 70 {
                merged[merged.count - 1] = last + "\n" + piece
            } else {
                merged.append(piece)
            }
        }
        if merged.count > 4 {
            let head = merged.prefix(3).joined(separator: "\n")
            let tail = merged.dropFirst(3).joined(separator: "\n")
            return [head, tail]
        }
        return merged
    }

    private func sendSegments(_ segs: [String], done: @escaping (Bool) -> Void) {
        typing = true
        var idx = 0
        func step() {
            if idx >= segs.count - 1 {
                typing = false
                sendNow(segs[idx], done: done)
                return
            }
            let seg = segs[idx]
            idx += 1
            let lit = (try? JSONSerialization.data(withJSONObject: seg, options: .fragmentsAllowed))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
            engine?.evaluateJavaScript("(window.__Q && window.__Q.inject) ? window.__Q.inject(\(lit)) : 'nojs'", completionHandler: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { step() }
        }
        step()
    }

    private func sendNow(_ text: String, done: @escaping (Bool) -> Void) {
        let binaries = attachments.filter { $0.data != nil }
        let textAtts = attachments.compactMap { $0.text }
        var msgText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !textAtts.isEmpty {
            msgText = msgText.isEmpty ? textAtts.joined(separator: "\n\n") : textAtts.joined(separator: "\n\n") + "\n\n" + msgText
        }
        if !binaries.isEmpty {
            let files = binaries.map { ["name": $0.name, "mime": $0.mime, "b64": ($0.data ?? Data()).base64EncodedString()] as [String: String] }
            var payload = msgText
            if personaEveryMsg {
                let pb = personaBlock()
                if !pb.isEmpty { payload = payload.isEmpty ? pb : pb + "\n〔设定结束〕\n" + payload }
            }
            let json = (try? JSONSerialization.data(withJSONObject: [files, payload], options: .fragmentsAllowed))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[[],\"\"]"
            let code = "(window.__Q && window.__Q.upload) ? window.__Q.upload(\(json)) : 'nojs'"
            engine?.evaluateJavaScript(code) { [weak self] v, _ in
                let r = (v as? String) ?? "err"
                DispatchQueue.main.async {
                    if r == "ok" {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        self?.clearAttachment()
                        self?.banner = nil
                        done(true)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.pull() }
                    } else {
                        self?.banner = "上传没成功（\(r)），点左上切网页发"
                        done(false)
                    }
                }
            }
            return
        }
        var body = msgText
        if personaEveryMsg {
            let pb = personaBlock()
            if !pb.isEmpty {
                body = body.isEmpty ? pb : pb + "\n〔设定结束〕\n" + body
            }
        }
        let trimmed = body
        if trimmed.isEmpty { done(false); return }
        pendingText = msgText
        let lit = (try? JSONSerialization.data(withJSONObject: trimmed, options: .fragmentsAllowed))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        let code = "(window.__Q && window.__Q.send) ? window.__Q.send(\(lit)) : 'nojs'"
        engine?.evaluateJavaScript(code) { [weak self] v, _ in
            let r = (v as? String) ?? "err"
            DispatchQueue.main.async {
                if r == "ok" {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    self?.clearAttachment()
                    self?.banner = nil
                    done(true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.pull() }
                } else {
                    self?.banner = "没发出去（\(r)），点左上切网页发"
                    done(false)
                }
            }
        }
    }

    func toggle(_ kind: String) {
        if kind == "think" { thinkOn.toggle() } else { searchOn.toggle() }
        let on = (kind == "think") ? thinkOn : searchOn
        let name = (kind == "think") ? "深度思考" : "联网搜索"
        banner = "已\(on ? "开启" : "关闭")\(name)"
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        let code = "(window.__Q && window.__Q.toggle) ? window.__Q.toggle('\(kind)') : 'nojs'"
        engine?.evaluateJavaScript(code) { [weak self] v, _ in
            let r = (v as? String) ?? "err"
            guard r != "ok" else { return }
            DispatchQueue.main.async {
                self?.banner = "已\(on ? "开启" : "关闭")\(name)（网页里没找到开关，可能需手动切换）"
            }
        }
    }

    func attach(url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let r = try AttachmentLoader.load(url: url)
                DispatchQueue.main.async {
                    self.attachments.append(Attachment(label: r.label, detail: r.detail, text: r.text,
                                                       data: r.raw, name: r.fileName, mime: r.mime))
                    self.banner = r.raw == nil ? "已读取 \(r.label)" : "已添加 \(r.label)，发送时原样上传"
                }
            } catch {
                DispatchQueue.main.async { self.banner = error.localizedDescription }
            }
        }
    }

    func attachImages(_ images: [UIImage]) {
        for (i, img) in images.enumerated() {
            guard let data = img.jpegData(compressionQuality: 0.8) else { continue }
            let name = "图片\(i + 1).jpg"
            attachments.append(Attachment(label: name, detail: "\(data.count / 1024) KB", text: nil,
                                          data: data, name: name, mime: "image/jpeg"))
        }
        if !images.isEmpty { banner = "已添加 \(images.count) 张图片，发送时原样上传" }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    func clearAttachment() {
        attachments.removeAll()
    }

    func showHistory() {
        rawMode = true
        autoReturn = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.engine?.evaluateJavaScript("(window.__Q && window.__Q.menu) ? window.__Q.menu() : 'nojs'", completionHandler: nil)
        }
    }

    func newChat() {
        engine?.evaluateJavaScript("(window.__Q && window.__Q.newchat) ? window.__Q.newchat() : location.href='https://chat.deepseek.com/'", completionHandler: nil)
    }

    func onNav(_ href: String) {
        if href == lastHref { return }
        let first = lastHref.isEmpty
        lastHref = href
        if first { return }
        UserDefaults.standard.set(href, forKey: "qx.lastURL.v11")
        if autoReturn {
            autoReturn = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.rawMode = false
                self?.pull()
            }
        }
    }

    func saveURL() {
        if let u = engine?.url?.absoluteString, u.contains("chat.deepseek.com") {
            UserDefaults.standard.set(u, forKey: "qx.lastURL.v11")
        }
    }
}

struct RootView: View {
    @StateObject private var store = ChatStore()
    @StateObject private var theme = Theme()
    @StateObject private var plugins = PluginStore()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack(alignment: .topLeading) {
            ThemeBackground(theme: theme)
            EngineView(store: store, plugins: plugins)
                .opacity(store.rawMode ? 1 : 0.02)
                .allowsHitTesting(store.rawMode)
                .ignoresSafeArea()

            if !store.rawMode {
                NativeChatView(store: store, theme: theme, plugins: plugins)
            } else {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button { store.rawMode = false } label: {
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

struct BubbleShape: Shape {
    var mine: Bool
    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 12
        let tail: CGFloat = 6
        var p = Path()
        let body = CGRect(x: mine ? 0 : tail, y: 0,
                          width: max(0, rect.width - tail), height: rect.height)
        p.addRoundedRect(in: body, cornerSize: CGSize(width: r, height: r))
        let bottom = rect.height
        if mine {
            p.move(to: CGPoint(x: body.maxX - 16, y: bottom - 3))
            p.addLine(to: CGPoint(x: rect.maxX, y: bottom))
            p.addLine(to: CGPoint(x: body.maxX - 3, y: bottom - 17))
            p.addLine(to: CGPoint(x: body.maxX - 16, y: bottom - 3))
        } else {
            p.move(to: CGPoint(x: body.minX + 16, y: bottom - 3))
            p.addLine(to: CGPoint(x: 0, y: bottom))
            p.addLine(to: CGPoint(x: body.minX + 3, y: bottom - 17))
            p.addLine(to: CGPoint(x: body.minX + 16, y: bottom - 3))
        }
        p.closeSubpath()
        return p
    }
}

struct ThemeBackground: View {
    @ObservedObject var theme: Theme

    var body: some View {
        GeometryReader { geo in
            ZStack {
                theme.pageBg
                if let img = theme.bgImage {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(theme.bgOpacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .allowsHitTesting(false)
    }
}

/* ---------------- 原生聊天界面 ---------------- */

struct NativeChatView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var theme: Theme
    @ObservedObject var plugins: PluginStore
    @FocusState private var inputFocused: Bool
    @State private var draft = ""
    @State private var showAttachMenu = false
    @State private var showAttachPhoto = false
    @State private var showPicker = false
    @State private var showFontPicker = false
    @State private var showTopics = false
    @State private var showSettings = false
    @State private var showPhoto = false
    @State private var showMineBubblePhoto = false
    @State private var showAIBubblePhoto = false
    @State private var expanded = Set<String>()
    @Environment(\.colorScheme) private var scheme

    private let green = Color(red: 0.027, green: 0.65, blue: 0.32)

    private var textColor: Color { theme.aiText }

    var body: some View {
        VStack(spacing: 0) {
            header
            messageList
            inputBar
        }
        .sheet(isPresented: $showPicker) {
            FilePicker(types: [.item], allowsMultiple: true,
                       onPick: { url in store.attach(url: url) },
                       onPickMany: { urls in urls.forEach { store.attach(url: $0) } })
        }
        .sheet(isPresented: $showAttachPhoto) {
            MultiPhotoPicker { imgs in store.attachImages(imgs) }
        }
        .sheet(isPresented: $showFontPicker) {
            FilePicker(types: [.font, UTType(filenameExtension: "ttf") ?? .data,
                               UTType(filenameExtension: "otf") ?? .data],
                       onPick: { url in
                do { try theme.importFont(from: url); store.banner = "字体已导入：\(theme.fontName ?? "")" }
                catch { store.banner = error.localizedDescription }
            })
        }
        .sheet(isPresented: $showTopics) {
            TopicSheet(store: store)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(store: store, theme: theme, plugins: plugins,
                         pickFont: { showFontPicker = true },
                         pickPhoto: { showPhoto = true },
                         pickMineBubble: { showMineBubblePhoto = true },
                         pickAIBubble: { showAIBubblePhoto = true })
        }
        .sheet(isPresented: $showPhoto) {
            PhotoPicker { img in theme.setBackground(img) }
        }
        .sheet(isPresented: $showMineBubblePhoto) {
            PhotoPicker { img in theme.setBubbleImage(img, mine: true) }
        }
        .sheet(isPresented: $showAIBubblePhoto) {
            PhotoPicker { img in theme.setBubbleImage(img, mine: false) }
        }
    }

    private var header: some View {
        ZStack {
            theme.topBar
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    Button { showTopics = true; store.loadTopics() } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 40, height: 44)
                    }
                    Button { store.newChat() } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 40, height: 44)
                    }
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 40, height: 44)
                    }
                }
                Spacer(minLength: 0)
                Text(store.title)
                    .font(theme.font(16).weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundColor(theme.aiText)
                    .padding(.horizontal, 4)
                Spacer(minLength: 0)
                Color.clear.frame(width: 122, height: 44)
            }
            .foregroundColor(theme.aiText)
        }
        .frame(height: 44)
        .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: 0.5).opacity(0.25)), alignment: .bottom)
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if store.messages.isEmpty {
                        Text(store.loading ? "加载中…" : "发一条消息开始聊天")
                            .font(theme.font(14))
                            .foregroundColor(.secondary)
                            .padding(.top, 120)
                    }
                    ForEach(store.messages) { m in
                        row(m).id(m.id)
                    }
                    if store.typing {
                        HStack {
                            Spacer(minLength: 40)
                            Text("正在输入…")
                                .font(theme.font(12))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(theme.aiBubble.opacity(0.5)))
                        }
                        .id("typing")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .animation(.easeOut(duration: 0.22), value: store.messages)
            }
            .simultaneousGesture(TapGesture().onEnded { inputFocused = false })
            .simultaneousGesture(DragGesture().onChanged { _ in inputFocused = false })
            .onTapGesture { inputFocused = false }
            .onChange(of: store.typing) { t in
                if t { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                } }
            }
            .onChange(of: store.messages.count) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
        }
    }

    @ViewBuilder
    private func thinkRow(_ m: Msg) -> some View {
        // 输出思考时全展开；答案开始输出后自动收成浅灰两行
        let live = store.messages.last?.id == m.id
        let open = live || expanded.contains(m.id)
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(live ? "思考中…" : "思考过程")
                        .font(theme.font(11.5).weight(.medium))
                        .foregroundColor(Color(white: 0.5))
                    if !live {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if expanded.contains(m.id) { expanded.remove(m.id) } else { expanded.insert(m.id) }
                            }
                        } label: {
                            Image(systemName: expanded.contains(m.id) ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9))
                                .foregroundColor(Color(white: 0.5))
                        }
                    }
                }
                Text(m.text)
                    .font(theme.font(12.5))
                    .foregroundColor(Color(white: 0.52))
                    .lineSpacing(2)
                    .lineLimit(open ? nil : 2)
            }
            .padding(.leading, 4)
            .frame(maxWidth: UIScreen.main.bounds.width * 0.84, alignment: .leading)
            Spacer(minLength: 20)
        }
    }

    @ViewBuilder
    private func row(_ m: Msg) -> some View {
        if m.role == 0 {
            HStack {
                Spacer(minLength: 40)
                HStack(alignment: .bottom, spacing: 5) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(timeText(for: m)).font(theme.font(10.5)).foregroundColor(Color(white: 0.55))
                        Text(store.readIDs.contains(m.id) ? "✓✓" : "✓")
                            .font(.system(size: 11, weight: .semibold))
                            .kerning(-1.6)
                            .foregroundColor(store.readIDs.contains(m.id) ? Color(hex: "#53BDEB") : Color(white: 0.55))
                    }
                    .padding(.bottom, 3)
                    .fixedSize()

                    Text(m.text)
                        .font(theme.font(15.5))
                        .foregroundColor(theme.myText)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 9)
                        .padding(.trailing, 4)
                        .background(bubbleBackground(mine: true))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .frame(maxWidth: UIScreen.main.bounds.width * 0.8, alignment: .trailing)
            }
        } else if m.role == 2 {
            thinkRow(m)
        } else {
            HStack {
                Text(m.text)
                    .font(theme.font(15.5))
                    .foregroundColor(theme.aiText)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .padding(.leading, 4)
                    .background(bubbleBackground(mine: false))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer(minLength: 40)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var inputBar: some View {
        VStack(spacing: 0) {
            if let b = store.banner {
                HStack(spacing: 8) {
                    Text(b).font(theme.font(12)).foregroundColor(.secondary).lineLimit(1)
                    Button("切网页") { store.rawMode = true }
                        .font(theme.font(12).weight(.semibold))
                        .foregroundColor(green)
                    Button { store.banner = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10)).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 4)
            }

            if !store.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.attachments) { att in
                            HStack(spacing: 5) {
                                Image(systemName: att.data == nil ? "doc.zipper" : "doc.fill")
                                    .font(.system(size: 12))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(att.label).font(theme.font(12)).lineLimit(1)
                                    Text(att.detail).font(theme.font(10)).foregroundColor(.secondary).lineLimit(1)
                                }
                                Button { store.removeAttachment(att.id) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundColor(.secondary)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(white: scheme == .dark ? 0.18 : 0.92)))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }
            HStack(spacing: 14) {
                pill("深度思考", icon: "brain", on: store.thinkOn) { store.toggle("think") }
                pill("联网搜索", icon: "globe", on: store.searchOn) { store.toggle("search") }
                Button { showAttachMenu = true } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(store.attachments.isEmpty ? .secondary : green)
                }
                .confirmationDialog("添加附件", isPresented: $showAttachMenu, titleVisibility: .visible) {
                    Button("从相册选图（可多选）") { showAttachPhoto = true }
                    Button("从文件选（可多选）") { showPicker = true }
                    Button("取消", role: .cancel) {}
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            HStack(spacing: 8) {
                TextField("发消息…", text: $draft)
                    .focused($inputFocused)
                    .font(theme.font(16))
                    .foregroundColor(theme.aiText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .fill(theme.aiBubble.opacity(0.9)))
                    .submitLabel(.send)
                    .onSubmit { submit() }

                Button { submit() } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(green))
                }
                .opacity(canSend ? 1 : 0.45)
                .disabled(!canSend)
            }
            .padding(.horizontal, 10)
            .padding(.top, 5)
            .padding(.bottom, 6)
        }
        .background(theme.bottomBar)
        .overlay(Rectangle().frame(height: 0.5).foregroundColor(Color(white: 0.5).opacity(0.25)), alignment: .top)
    }

    private func pill(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium))
                Text(title).font(theme.font(12).weight(on ? .semibold : .regular))
            }
            .foregroundColor(on ? green : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(on ? green.opacity(0.16) : Color.clear))
            .overlay(Capsule().strokeBorder(on ? green.opacity(0.55) : Color(white: 0.5).opacity(0.35), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func bubbleBackground(mine: Bool) -> some View {
        let img = mine ? theme.mineBubbleImage : theme.aiBubbleImage
        let base = mine ? theme.myBubble : theme.aiBubble
        ZStack {
            if let img = img {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(1)
                base.opacity(theme.bubbleImageTint)
            } else {
                base
            }
        }
    }

    private func timeText(for m: Msg) -> String {
        let d = store.stamps[m.id] ?? Date()
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.attachments.isEmpty
    }

    private func submit() {
        let t = draft
        draft = ""
        store.send(t) { ok in
            if !ok { draft = t }
            DispatchQueue.main.async { inputFocused = true }
        }
    }
}

// MARK: - 话题列表（自己的 UI，不跳网页）
struct TopicSheet: View {
    @ObservedObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button {
                        store.newChat()
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus.circle.fill").foregroundColor(.green)
                            Text("开启新对话")
                        }
                    }
                }
                Section {
                    if store.topicsLoading && store.topics.isEmpty {
                        HStack { ProgressView(); Text("正在读取话题…").foregroundColor(.secondary) }
                    }
                    ForEach(store.topics) { t in
                        Button {
                            store.openTopic(t)
                            dismiss()
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(t.title).foregroundColor(.primary).lineLimit(2)
                                    if !t.time.isEmpty {
                                        Text(t.time).font(.system(size: 11)).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("历史话题")
                        Spacer()
                        Button { store.loadTopics() } label: {
                            Image(systemName: "arrow.clockwise").font(.system(size: 12))
                        }
                    }
                }
            }
            .navigationTitle("话题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) { Button("关闭") { dismiss() } }
            }
        }
    }
}

// MARK: - 设置
struct SettingsView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var theme: Theme
    @ObservedObject var plugins: PluginStore
    @Environment(\.dismiss) private var dismiss
    var pickFont: () -> Void
    var pickPhoto: () -> Void
    var pickMineBubble: () -> Void
    var pickAIBubble: () -> Void

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("界面颜色")) {
                    ColorPicker("顶栏颜色", selection: $theme.topBar, supportsOpacity: false)
                    ColorPicker("底部条颜色", selection: $theme.bottomBar, supportsOpacity: false)
                    ColorPicker("对话区底色", selection: $theme.pageBg, supportsOpacity: false)
                }

                Section(header: Text("气泡")) {
                    ColorPicker("我的气泡", selection: $theme.myBubble, supportsOpacity: false)
                    ColorPicker("我的文字", selection: $theme.myText, supportsOpacity: false)
                    ColorPicker("AI 气泡", selection: $theme.aiBubble, supportsOpacity: false)
                    ColorPicker("AI 文字", selection: $theme.aiText, supportsOpacity: false)
                }

                Section(header: Text("字体与背景")) {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickFont() }
                    } label: {
                        HStack {
                            Text("导入字体")
                            Spacer()
                            Text(theme.fontName == nil ? "系统默认" : "已自定义").foregroundColor(.secondary)
                        }
                    }
                    if theme.fontName != nil {
                        Button("恢复系统字体") { theme.resetFont() }.foregroundColor(.red)
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickPhoto() }
                    } label: {
                        HStack {
                            Text("从相册选背景图")
                            Spacer()
                            Text(theme.bgImage == nil ? "无" : "已设置").foregroundColor(.secondary)
                        }
                    }
                    if theme.bgImage != nil {
                        HStack {
                            Text("背景不透明度")
                            Slider(value: $theme.bgOpacity, in: 0.05...1)
                        }
                        Button("清除背景图") { theme.clearBackground() }.foregroundColor(.red)
                    }
                }

                Section(header: Text("气泡图片")) {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickMineBubble() }
                    } label: {
                        HStack {
                            Text("我的气泡图片")
                            Spacer()
                            Text(theme.mineBubbleImage == nil ? "纯色" : "已设置").foregroundColor(.secondary)
                        }
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { pickAIBubble() }
                    } label: {
                        HStack {
                            Text("AI 气泡图片")
                            Spacer()
                            Text(theme.aiBubbleImage == nil ? "纯色" : "已设置").foregroundColor(.secondary)
                        }
                    }
                    if theme.mineBubbleImage != nil || theme.aiBubbleImage != nil {
                        HStack {
                            Text("底色蒙版")
                            Slider(value: $theme.bubbleImageTint, in: 0.15...1)
                        }
                        Button("清除气泡图片") {
                            theme.clearBubbleImage(mine: true)
                            theme.clearBubbleImage(mine: false)
                        }.foregroundColor(.red)
                    }
                    if theme.mineBubbleImage == nil && theme.aiBubbleImage == nil {
                        Text("从相册选图，会按气泡形状裁切铺底").font(.system(size: 11)).foregroundColor(.secondary)
                    }
                }

                Section(header: Text("插件")) {
                    NavigationLink("插件管理") {
                        PluginListView(plugins: plugins)
                    }
                    Text("开关机自动注入到网页，改版可能导致部分插件失效")
                        .font(.system(size: 11)).foregroundColor(.secondary)
                }

                Section(header: Text("活人感"), footer: Text("发送前先停顿一会儿并显示「正在输入」，越长的消息等得越久；同时让回复更口语、更像微信聊天。")) {
                    Toggle("随机延迟发送", isOn: $store.humanDelayOn)
                    Toggle("真人语气", isOn: $store.humanStyleOn)
                    Toggle("长消息分段发送", isOn: $store.splitSend)
                }

                Section(header: Text("AI 人设"), footer: Text("开启「每条消息都附带」后，每次发送都会把人设和注意事项一起带上，最稳；关掉则只按静默注入的间隔补一次。")) {
                    Toggle("每条消息都附带人设", isOn: $store.personaEveryMsg)
                    TextEditor(text: $store.persona)
                        .frame(minHeight: 90)
                        .font(.system(size: 14))
                }

                Section(header: Text("注意事项")) {
                    TextEditor(text: $store.notes)
                        .frame(minHeight: 90)
                        .font(.system(size: 14))
                }

                Section(header: Text("长期记忆（自动汇总）"), footer: Text("每攒够设定轮数，就把较早的对话压成要点，静默发进上下文并立刻停止生成。界面上看不到这条，AI 也不会回复，但后面聊天会记得。")) {
                    Toggle("自动汇总", isOn: $store.memoryOn)
                    HStack {
                        Text("每多少条消息")
                        Spacer()
                        Text("\(Int(store.memoryEvery)) 条").foregroundColor(.secondary)
                    }
                    Slider(value: $store.memoryEvery, in: 8...60, step: 1)
                    if !store.memoryDigest.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("当前记忆").font(.system(size: 12)).foregroundColor(.secondary)
                            Text(store.memoryDigest)
                                .font(.system(size: 11))
                                .lineLimit(6)
                        }
                    }
                    Button("立即汇总并写入") { store.forceSummarize() }
                    if !store.memoryDigest.isEmpty {
                        Button("清空记忆") { store.clearMemory() }.foregroundColor(.red)
                    }
                }

                Section(header: Text("静默注入（让 AI 不回）"), footer: Text("每隔一段时间把人设和注意事项作为一条消息发进去，发完立刻停止生成，AI 不会回复，只用来维持设定。")) {
                    Toggle("开启静默注入", isOn: $store.silentOn)
                    HStack {
                        Text("间隔")
                        Spacer()
                        Text("\(Int(store.silentMinutes)) 分钟").foregroundColor(.secondary)
                    }
                    Slider(value: $store.silentMinutes, in: 1...60, step: 1)
                    Button("现在注入一次") { store.injectSilently() }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("完成") { dismiss() } } }
        }
    }
}

/* ---------------- 引擎 WebView ---------------- */

struct EngineView: UIViewRepresentable {
    @ObservedObject var store: ChatStore
    @ObservedObject var plugins: PluginStore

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

      function isThinkingNode(el){
        var my = (el.innerText || '').trim();
        if (!my) return false;
        var p = el, i = 0;
        while (p && i < 3){
          p = p.parentElement; i++;
          if (!p) break;
          var txt = (p.innerText || '').trim();
          if ((txt.indexOf('已思考') === 0 || txt.indexOf('正在思考') === 0 || txt.indexOf('思考中') === 0) && txt.length < my.length + 90) return true;
          if (txt.indexOf('深度思考') === 0 && txt.length < my.length + 90 && /(秒|思考)/.test(txt)) return true;
        }
        return false;
      }

      var UI_LABELS = {'深度思考':1,'智能搜索':1,'联网搜索':1,'深度思考（R1）':1,'开启新对话':1,'新对话':1,'上传文件':1,'发送':1,'停止生成':1,'探索未至之境':1,'明天去云南旅游':1,'帮我写一份简历':1};

      function isUiChip(tx){
        if (!tx || tx.length > 40) return false;
        var lines = tx.split('\n');
        if (lines.length > 3) return false;
        for (var i = 0; i < lines.length; i++){
          var l = lines[i].trim();
          if (!l) continue;
          if (!UI_LABELS[l]) return false;
        }
        return true;
      }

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
          items.push({y: r.top + scrollY, role: isThinkingNode(el) ? 2 : 1, text: t});
        }
        var divs = document.querySelectorAll('div');
        var seen = {};
        for (var j = 0; j < divs.length; j++){
          var d = divs[j], dr = rect(d);
          if (!dr || dr.width < 30 || dr.width > w * 0.96 || dr.height < 18) continue;
          var cs = getComputedStyle(d);
          if (parseFloat(cs.borderTopLeftRadius || '0') < 6) continue;
          var bg = cs.backgroundColor;
          if (!bg || bg === 'rgba(0, 0, 0, 0)' || bg === 'transparent') continue;
          if (dr.left + dr.width / 2 < w * 0.5) continue;
          if (d.querySelector('.ds-markdown')) continue;
          var tx = (d.innerText || '').trim();
          if (!tx || tx.length > 4000) continue;
          if (seen[tx]) continue;
          if (isUiChip(tx)) continue;
          seen[tx] = 1;
          items.push({y: dr.top + scrollY, role: 0, text: tx});
        }
        items.sort(function(a,b){ return a.y - b.y; });
        return JSON.stringify(items);
      }

      function hitText(kw){
        var nodes = document.querySelectorAll('div,span,button,[role="button"]');
        for (var i = 0; i < nodes.length; i++){
          var el = nodes[i];
          var t = (el.innerText || '').trim();
          if (!t || t.length > 12) continue;
          if (t.indexOf(kw) < 0) continue;
          if (el.children.length > 2) continue;
          var r = rect(el);
          if (!r || r.width < 20 || r.height < 12) continue;
          if (r.bottom < innerHeight * 0.25) continue;
          return el;
        }
        return null;
      }

      function pressByText(kw){
        var el = hitText(kw);
        if (!el) return 'nobtn';
        var target = el;
        for (var up = 0; up < 3; up++){
          var r = rect(target);
          if (r && r.width >= 30 && r.width <= 240 && r.height >= 20 && r.height <= 70) break;
          if (!target.parentElement) break;
          target = target.parentElement;
        }
        press(target);
        try{ target.click(); }catch(e){}
        return 'ok';
      }

      function findAttach(){
        var files = document.querySelectorAll('input[type="file"]');
        if (!files.length) return null;
        var f = files[0], p = f.parentElement, n = 0;
        while (p && n < 4){
          var r = rect(p);
          if (r && r.width > 16 && r.width < 90) return p;
          p = p.parentElement; n++;
        }
        return f;
      }

      function setText(ta, t){
        try{
          var proto = Object.getPrototypeOf(ta);
          var desc = Object.getOwnPropertyDescriptor(proto, 'value');
          if (desc && desc.set) desc.set.call(ta, t);
          else ta.value = t;
        }catch(e){ ta.value = t; }
        ta.dispatchEvent(new Event('input', {bubbles:true}));
        ta.dispatchEvent(new Event('change', {bubbles:true}));
      }

      function stopGen(){
        var nodes = document.querySelectorAll('button,[role="button"],div');
        for (var i = 0; i < nodes.length; i++){
          var el = nodes[i];
          var lab = (el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || '';
          var t = (el.innerText || '').trim();
          if (t.length > 6) continue;
          if (/停止|stop/i.test(lab + ' ' + t)){ press(el); return true; }
        }
        // 兜底：发送键位置上出现方块图标的「停止」
        var b = findSend();
        if (b && b.querySelector('svg')){ press(b); return true; }
        return false;
      }

      function fmtDate(v){
        if (!v) return '';
        var n = Number(v);
        if (!isNaN(n) && v !== ''){ if (String(v).length <= 10) n = n * 1000; }
        var d = new Date(isNaN(n) || v === '' ? v : n);
        if (isNaN(d.getTime())) return '';
        return (d.getMonth() + 1) + '月' + d.getDate() + '日';
      }

      async function sessions(){
        try{
          var tok = localStorage.getItem('userToken') || '';
          var hdrs = {'Content-Type':'application/json'};
          if (tok) hdrs['Authorization'] = 'Bearer ' + tok.replace(/^Bearer\s+/,'');
          var r = await fetch('/api/v0/chat_session/fetch_page', {
            method:'POST', credentials:'include', headers: hdrs,
            body: JSON.stringify({count: 40})
          });
          var j = await r.json();
          var arr = [];
          try{ arr = j.data.biz_data.chat_sessions || j.data.chat_sessions || j.chat_sessions || []; }catch(e){ arr = []; }
          if (!arr.length && j.data && j.data.biz_data && j.data.biz_data.sessions) arr = j.data.biz_data.sessions;
          var out = [];
          for (var i = 0; i < arr.length; i++){
            var it = arr[i] || {};
            var id = it.id || it.session_id || it.chat_session_id || '';
            if (!id) continue;
            out.push({id: String(id), title: it.title || it.name || '未命名对话',
                      time: fmtDate(it.updated_at || it.update_time || it.created_at)});
          }
          window.webkit.messageHandlers.qx.postMessage('topics:' + JSON.stringify(out));
          return 'ok';
        }catch(e){
          try{ window.webkit.messageHandlers.qx.postMessage('topics:[]'); }catch(e2){}
          return 'err';
        }
      }

      window.__Q = {
        read: read,
        send: function(t){
          var ta = document.querySelector('textarea');
          if (!ta) return 'notextarea';
          setText(ta, t);
          var btn = findSend();
          if (!btn) return 'nobtn';
          press(btn);
          return 'ok';
        },
        inject: function(t){
          var ta = document.querySelector('textarea');
          if (!ta) return 'notextarea';
          setText(ta, t);
          var btn = findSend();
          if (!btn) return 'nobtn';
          press(btn);
          setTimeout(function(){
            var ta = document.querySelector('textarea');
            if (ta && ta.value && ta.value.length > 0) { var b2 = findSend(); if (b2) press(b2); }
          }, 700);
          setTimeout(function(){ stopGen(); }, 1200);
          return 'ok';
        },
        stop: function(){ return stopGen() ? 'ok' : 'nobtn'; },
        upload: function(files, text){
          function attachBtn(){
            var nodes = document.querySelectorAll('button,[role="button"],div,span');
            for (var i = 0; i < nodes.length; i++){
              var el = nodes[i];
              var lab = (el.getAttribute && (el.getAttribute('aria-label') || el.getAttribute('title'))) || '';
              var t = (el.innerText || '').trim();
              if (t.length > 8) continue;
              if (/上传|附件|文件|attach|upload/i.test(lab + ' ' + t)) return el;
            }
            return null;
          }
          function fileInputs(){
            return Array.prototype.slice.call(document.querySelectorAll('input[type="file"]'));
          }
          function buildDT(){
            var dt = new DataTransfer();
            for (var k = 0; k < files.length; k++){
              var f = files[k];
              var bin = atob(f.b64);
              var u8 = new Uint8Array(bin.length);
              for (var i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
              dt.items.add(new File([u8], f.name, {type: f.mime || 'application/octet-stream'}));
            }
            return dt;
          }
          function push(){
            var inputs = fileInputs();
            if (!inputs.length) return 'noinput';
            var dt = buildDT();
            var ok = false;
            for (var k = 0; k < inputs.length; k++){
              var inp = inputs[k];
              try { inp.removeAttribute('accept'); inp.setAttribute('multiple','multiple'); } catch(e){}
              try { inp.files = dt.files; ok = true; }
              catch(e){
                try { Object.defineProperty(inp, 'files', {value: dt.files, configurable: true}); ok = true; } catch(e2){}
              }
              try{
                inp.dispatchEvent(new Event('input', {bubbles:true}));
                inp.dispatchEvent(new Event('change', {bubbles:true}));
              }catch(e){}
              if (ok) break;
            }
            if (!ok) return 'nofiles';
            setTimeout(function(){
              if (text) { var ta = document.querySelector('textarea'); if (ta) setText(ta, text); }
              setTimeout(function(){ var b = findSend(); if (b) press(b); }, 1500);
            }, 800);
            return 'ok';
          }
          try{
            var btn = attachBtn();
            if (btn) { press(btn); setTimeout(push, 500); return 'ok'; }
            return push();
          }catch(e){ return 'uerr'; }
        },
        toggle: function(kind){
          if (kind === 'think') return pressByText('深度思考');
          if (kind === 'search'){
            if (pressByText('智能搜索') === 'ok') return 'ok';
            return pressByText('联网搜索');
          }
          return 'nobtn';
        },
        attach: function(){
          var el = findAttach();
          if (!el) return 'nobtn';
          press(el);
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
        newchat: function(){ location.href = 'https://chat.deepseek.com/'; },
        sessions: sessions
      };

      var lastHref = location.href;
      setInterval(function(){
        if (location.href !== lastHref){
          lastHref = location.href;
          try{ window.webkit.messageHandlers.qx.postMessage('nav:' + location.href); }catch(e){}
        }
      }, 900);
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
        wv.isOpaque = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never

        store.engine = wv

        let saved = UserDefaults.standard.string(forKey: "qx.lastURL.v11")
        let url = (saved != nil && saved!.contains("chat.deepseek.com")) ? saved! : "https://chat.deepseek.com/"
        wv.load(URLRequest(url: URL(string: url)!))
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.syncPlugins(uiView)
    }

    func makeCoordinator() -> Coordinator { Coordinator(store: store, plugins: plugins) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let store: ChatStore
        let plugins: PluginStore
        private var pluginSig = ""

        init(store: ChatStore, plugins: PluginStore) {
            self.store = store
            self.plugins = plugins
        }

        func syncPlugins(_ wv: WKWebView) {
            let codes = plugins.enabledCode
            let sig = codes.map { "\($0.count)-\($0.prefix(8))" }.joined(separator: "|")
            guard sig != pluginSig else { return }
            pluginSig = sig
            for c in codes {
                wv.evaluateJavaScript(c, completionHandler: nil)
            }
        }

        func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let s = message.body as? String else { return }
            if s.hasPrefix("nav:") {
                let href = String(s.dropFirst(4))
                DispatchQueue.main.async { self.store.onNav(href) }
            } else if s.hasPrefix("topics:") {
                let json = String(s.dropFirst(7))
                DispatchQueue.main.async { self.store.onTopics(json: json) }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.store.loading = false }
            if let u = webView.url?.absoluteString { UserDefaults.standard.set(u, forKey: "qx.lastURL.v11") }
            webView.evaluateJavaScript(EngineView.js, completionHandler: nil)
            self.pluginSig = ""
            self.syncPlugins(webView)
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


struct FilePicker: UIViewControllerRepresentable {
    var types: [UTType] = [.item]
    var allowsMultiple: Bool = false
    var onPick: (URL) -> Void
    var onPickMany: (([URL]) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.allowsMultipleSelection = allowsMultiple
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onPickMany: onPickMany) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        let onPickMany: (([URL]) -> Void)?
        init(onPick: @escaping (URL) -> Void, onPickMany: (([URL]) -> Void)?) {
            self.onPick = onPick
            self.onPickMany = onPickMany
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let many = onPickMany { many(urls) }
            else if let u = urls.first { onPick(u) }
        }
    }
}


struct PhotoPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.presentationMode) private var presentation

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (UIImage) -> Void
        init(onPick: @escaping (UIImage) -> Void) { self.onPick = onPick }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { onPick(img) }
            picker.dismiss(animated: true)
        }
    }
}


struct MultiPhotoPicker: UIViewControllerRepresentable {
    var onPick: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 9
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([UIImage]) -> Void
        init(onPick: @escaping ([UIImage]) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            var imgs: [UIImage] = []
            let group = DispatchGroup()
            for r in results {
                guard r.itemProvider.canLoadObject(ofClass: UIImage.self) else { continue }
                group.enter()
                r.itemProvider.loadObject(ofClass: UIImage.self) { obj, _ in
                    if let img = obj as? UIImage { imgs.append(img) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                self.onPick(imgs)
                picker.dismiss(animated: true)
            }
        }
    }
}
