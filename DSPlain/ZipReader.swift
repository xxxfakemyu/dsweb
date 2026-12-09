import Foundation
import PDFKit
import Compression

struct ZipEntry {
    let name: String
    let data: Data
}

enum ZipError: Error {
    case badArchive
    case inflateFailed(String)
}

enum ZipReader {

    static func unzip(_ data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        guard bytes.count > 22 else { throw ZipError.badArchive }

        // 找中央目录结尾记录 EOCD (0x06054b50)
        var eocd = -1
        let minPos = max(0, bytes.count - 65557)
        var i = bytes.count - 22
        while i >= minPos {
            if u32(bytes, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.badArchive }

        let count = Int(u16(bytes, eocd + 10))
        let cdOffset = Int(u32(bytes, eocd + 16))
        guard cdOffset > 0, cdOffset < bytes.count else { throw ZipError.badArchive }

        var entries: [ZipEntry] = []
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 < bytes.count, u32(bytes, p) == 0x02014b50 else { break }
            let method = Int(u16(bytes, p + 10))
            let compSize = Int(u32(bytes, p + 20))
            let uncompSize = Int(u32(bytes, p + 24))
            let nameLen = Int(u16(bytes, p + 28))
            let extraLen = Int(u16(bytes, p + 30))
            let commentLen = Int(u16(bytes, p + 32))
            let localOffset = Int(u32(bytes, p + 42))

            let nameStart = p + 46
            guard nameStart + nameLen <= bytes.count else { break }
            let name = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8) ?? "file"

            if localOffset + 30 <= bytes.count, u32(bytes, localOffset) == 0x04034b50 {
                let lNameLen = Int(u16(bytes, localOffset + 26))
                let lExtraLen = Int(u16(bytes, localOffset + 28))
                let dataStart = localOffset + 30 + lNameLen + lExtraLen
                if dataStart + compSize <= bytes.count {
                    let raw = Data(bytes[dataStart..<(dataStart + compSize)])
                    if let out = decode(raw, method: method, expected: uncompSize) {
                        if !name.hasSuffix("/") {
                            entries.append(ZipEntry(name: name, data: out))
                        }
                    }
                }
            }

            p = nameStart + nameLen + extraLen + commentLen
        }

        if entries.isEmpty { throw ZipError.badArchive }
        return entries
    }

    private static func decode(_ raw: Data, method: Int, expected: Int) -> Data? {
        if method == 0 { return raw }
        if method != 8 { return nil }
        let size = max(expected, raw.count * 4, 64 * 1024)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { dst.deallocate() }
        let written = raw.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let base = src.baseAddress else { return 0 }
            return compression_decode_buffer(dst, size, base.assumingMemoryBound(to: UInt8.self), raw.count, nil, COMPRESSION_ZLIB)
        }
        if written == 0 { return nil }
        return Data(bytes: dst, count: written)
    }

    private static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        guard o + 1 < b.count else { return 0 }
        return UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 3 < b.count else { return 0 }
        return UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

enum AttachmentLoader {

    static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "log", "csv", "tsv", "json", "xml", "yaml", "yml", "ini", "conf",
        "html", "htm", "css", "js", "ts", "jsx", "tsx", "py", "swift", "java", "kt", "c", "h", "cpp",
        "hpp", "cs", "go", "rs", "rb", "php", "lua", "sh", "bat", "sql", "plist", "gradle", "toml"
    ]

    enum LoadError: Error, LocalizedError {
        case unsupported
        case empty
        var errorDescription: String? {
            switch self {
            case .unsupported: return "这个文件里没有能读出的文字内容"
            case .empty: return "文件内容为空"
            }
        }
    }

    struct Result {
        let text: String?
        let label: String
        let detail: String
        let raw: Data?
        let fileName: String
        let mime: String
    }

    static let officeExtensions: Set<String> = ["docx", "xlsx", "pptx", "pdf"]

    static func officeText(_ data: Data, ext: String) -> String {
        if ext == "pdf" {
            guard let doc = PDFDocument(data: data) else { return "" }
            var out = ""
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i), let t = page.string { out += t + "\n" }
                if out.count > 40_000 { break }
            }
            return out
        }
        guard let entries = try? ZipReader.unzip(data) else { return "" }
        var names: [String] = []
        switch ext {
        case "docx": names = ["word/document.xml"]
        case "xlsx": names = ["xl/sharedStrings.xml"]
        case "pptx": names = entries.map { $0.name }.filter { $0.hasPrefix("ppt/slides/slide") }.sorted()
        default: names = []
        }
        var parts: [String] = []
        for e in entries where names.contains(e.name) || (ext == "pptx" && names.contains(e.name)) {
            parts.append(stripXML(String(data: e.data, encoding: .utf8) ?? ""))
        }
        return parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripXML(_ xml: String) -> String {
        var s = xml
        s = s.replacingOccurrences(of: "<w:p", with: "\n<w:p")
        s = s.replacingOccurrences(of: "<a:p", with: "\n<a:p")
        s = s.replacingOccurrences(of: "<si>", with: "\n")
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        out = out.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    static func load(url: URL) throws -> Result {
        guard url.startAccessingSecurityScopedResource() else { throw LoadError.unsupported }
        defer { url.stopAccessingSecurityScopedResource() }

        let data = try Data(contentsOf: url)
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext == "zip" {
            let entries = try ZipReader.unzip(data)
            var parts: [String] = []
            var used = 0
            var files = 0
            let limit = 60_000

            for e in entries {
                let innerExt = (e.name as NSString).pathExtension.lowercased()
                guard textExtensions.contains(innerExt) || officeExtensions.contains(innerExt) else { continue }
                guard e.data.count < 3_000_000 else { continue }
                let txt = officeExtensions.contains(innerExt) ? officeText(e.data, ext: innerExt) : decodeText(e.data)
                let trimmed = txt.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                let piece = "\n===== \(e.name) =====\n" + String(trimmed.prefix(20_000))
                if used + piece.count > limit { break }
                used += piece.count
                files += 1
                parts.append(piece)
            }

            guard !parts.isEmpty else { throw LoadError.unsupported }
            let body = parts.joined(separator: "\n")
            return Result(text: "这是压缩包 \(name) 里的文本内容：\n" + body,
                          label: name,
                          detail: "\(files) 个文本文件 · 约 \(max(1, used / 500)) 字",
                          raw: nil, fileName: name, mime: "application/zip")
        }

        if officeExtensions.contains(ext) {
            let txt = officeText(data, ext: ext)
            let trimmed = txt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw LoadError.empty }
            let body = String(trimmed.prefix(40_000))
            return Result(text: "这是文件 \(name) 的文字内容：\n" + body,
                          label: name,
                          detail: "约 \(max(1, body.count / 500)) 字",
                          raw: nil, fileName: name, mime: mimeType(for: ext))
        }

        if textExtensions.contains(ext) {
            let txt = decodeText(data)
            let trimmed = txt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw LoadError.empty }
            let body = String(trimmed.prefix(40_000))
            return Result(text: "这是文件 \(name) 的内容：\n" + body,
                          label: name,
                          detail: "约 \(max(1, body.count / 500)) 字",
                          raw: nil, fileName: name, mime: "text/plain")
        }

        // 其他类型：不打字，直接原样上传给网页
        return Result(text: nil, label: name, detail: prettySize(data.count),
                      raw: data, fileName: name, mime: mimeType(for: ext))
    }

    private static func prettySize(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1024 * 1024 { return String(format: "%.0f KB", Double(n) / 1024) }
        return String(format: "%.1f MB", Double(n) / 1024 / 1024)
    }

    static func mimeType(for ext: String) -> String {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "pdf": return "application/pdf"
        case "zip": return "application/zip"
        case "doc": return "application/msword"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xls": return "application/vnd.ms-excel"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "ppt": return "application/vnd.ms-powerpoint"
        case "pptx": return "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case "mp3": return "audio/mpeg"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "json": return "application/json"
        case "txt", "md", "csv": return "text/plain"
        default: return "application/octet-stream"
        }
    }

    private static func decodeText(_ data: Data) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let s = String(data: data, encoding: gb) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        return ""
    }
}
