import SwiftUI
import UIKit
import CoreText

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        if s.count >= 8 {
            r = Double((v >> 24) & 0xFF) / 255
            g = Double((v >> 16) & 0xFF) / 255
            b = Double((v >> 8) & 0xFF) / 255
            a = Double(v & 0xFF) / 255
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
            a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

final class Theme: ObservableObject {
    private let d = UserDefaults.standard

    @Published var topBar: Color { didSet { save(topBar, "th.top") } }
    @Published var bottomBar: Color { didSet { save(bottomBar, "th.bottom") } }
    @Published var pageBg: Color { didSet { save(pageBg, "th.page") } }
    @Published var myBubble: Color { didSet { save(myBubble, "th.mine") } }
    @Published var aiBubble: Color { didSet { save(aiBubble, "th.ai") } }
    @Published var myText: Color { didSet { save(myText, "th.mineText") } }
    @Published var aiText: Color { didSet { save(aiText, "th.aiText") } }
    @Published var bgImage: UIImage? { didSet { } }
    @Published var mineBubbleImage: UIImage?
    @Published var aiBubbleImage: UIImage?
    @Published var bubbleImageTint: Double { didSet { d.set(bubbleImageTint, forKey: "th.bubbleTint") } }
    @Published var bgOpacity: Double { didSet { d.set(bgOpacity, forKey: "th.bgOpacity") } }
    @Published var fontName: String?

    init() {
        topBar = Color(hex: UserDefaults.standard.string(forKey: "th.top") ?? "#141414")
        bottomBar = Color(hex: UserDefaults.standard.string(forKey: "th.bottom") ?? "#141414")
        pageBg = Color(hex: UserDefaults.standard.string(forKey: "th.page") ?? "#111111")
        myBubble = Color(hex: UserDefaults.standard.string(forKey: "th.mine") ?? "#25C25A")
        aiBubble = Color(hex: UserDefaults.standard.string(forKey: "th.ai") ?? "#1F1F1F")
        myText = Color(hex: UserDefaults.standard.string(forKey: "th.mineText") ?? "#FFFFFF")
        aiText = Color(hex: UserDefaults.standard.string(forKey: "th.aiText") ?? "#E9E9E9")
        bgOpacity = d.object(forKey: "th.bgOpacity") as? Double ?? 0.25
        bubbleImageTint = d.object(forKey: "th.bubbleTint") as? Double ?? 0.55
        fontName = d.string(forKey: "th.font")
        if let fn = fontName { Self.registerBundledFont(named: fn) }
        if let data = try? Data(contentsOf: Self.imageURL), let img = UIImage(data: data) {
            bgImage = img
        }
        if let data = try? Data(contentsOf: Self.mineBubbleURL), let img = UIImage(data: data) {
            mineBubbleImage = img
        }
        if let data = try? Data(contentsOf: Self.aiBubbleURL), let img = UIImage(data: data) {
            aiBubbleImage = img
        }
    }

    private func save(_ c: Color, _ key: String) { d.set(c.hexString, forKey: key) }

    // MARK: - 字体
    static var fontDir: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("fonts")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func importFont(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dest = Self.fontDir.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: url, to: dest)
        let ok = Self.register(url: dest)
        guard ok else { throw NSError(domain: "font", code: 1, userInfo: [NSLocalizedDescriptionKey: "这个字体文件注册失败，换个 ttf/otf 试试"]) }
        fontName = Self.postScriptName(for: dest) ?? dest.deletingPathExtension().lastPathComponent
        d.set(fontName, forKey: "th.font")
    }

    func resetFont() {
        fontName = nil
        d.removeObject(forKey: "th.font")
    }

    @discardableResult
    static func register(url: URL) -> Bool {
        var err: Unmanaged<CFError>?
        let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err)
        return ok
    }

    static func registerBundledFont(named name: String) {
        let u = fontDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: u.path) { _ = register(url: u) }
        // 兼容只存 postscript 名的情况：全目录注册一遍
        if let files = try? FileManager.default.contentsOfDirectory(at: fontDir, includingPropertiesForKeys: nil) {
            for f in files where ["ttf", "otf", "ttc"].contains(f.pathExtension.lowercased()) { _ = register(url: f) }
        }
    }

    static func postScriptName(for url: URL) -> String? {
        guard let providers = CGDataProvider(url: url as CFURL) else { return nil }
        guard let cg = CGFont(providers) else { return nil }
        return cg.postScriptName as String?
    }

    func font(_ size: CGFloat) -> Font {
        if let n = fontName { return .custom(n, size: size) }
        return .system(size: size)
    }

    // MARK: - 背景图
    static var imageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("chatbg.jpg")
    }

    func setBackground(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: Self.imageURL)
        bgImage = image
    }

    func clearBackground() {
        try? FileManager.default.removeItem(at: Self.imageURL)
        bgImage = nil
    }

    static var mineBubbleURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("bubble_mine.jpg")
    }
    static var aiBubbleURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("bubble_ai.jpg")
    }

    func setBubbleImage(_ image: UIImage, mine: Bool) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        try? data.write(to: mine ? Self.mineBubbleURL : Self.aiBubbleURL)
        if mine { mineBubbleImage = image } else { aiBubbleImage = image }
    }

    func clearBubbleImage(mine: Bool) {
        try? FileManager.default.removeItem(at: mine ? Self.mineBubbleURL : Self.aiBubbleURL)
        if mine { mineBubbleImage = nil } else { aiBubbleImage = nil }
    }
}
