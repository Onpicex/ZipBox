import Foundation

/// 归档内的一个条目
public struct ZBEntry: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String          // 归档内路径,已解码为 UTF-8(自动探测 GB18030)
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let mtime: Date?
    public let encrypted: Bool

    public init(path: String, isDirectory: Bool, isSymlink: Bool = false,
                size: Int64, mtime: Date?, encrypted: Bool) {
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.mtime = mtime
        self.encrypted = encrypted
    }
}

/// 一次列目录的结果
public struct ZBListing: Sendable {
    public let entries: [ZBEntry]
    public let engine: String            // "libarchive" / "7zz" / "lsar"
    public let hasEncryptedEntries: Bool

    public init(entries: [ZBEntry], engine: String, hasEncryptedEntries: Bool) {
        self.entries = entries
        self.engine = engine
        self.hasEncryptedEntries = hasEncryptedEntries
    }
}

/// 创建归档支持的格式
public enum ZBFormat: String, CaseIterable, Sendable {
    case zip
    case sevenZ = "7z"
    case tarGz = "tar.gz"
    case tarXz = "tar.xz"
    case tarZstd = "tar.zst"
    case tar

    public var fileExtension: String { rawValue }
    public var supportsEncryption: Bool { self == .zip || self == .sevenZ }
    public var displayName: String {
        switch self {
        case .zip: return "ZIP"
        case .sevenZ: return "7-Zip"
        case .tarGz: return "TAR.GZ"
        case .tarXz: return "TAR.XZ"
        case .tarZstd: return "TAR.ZST"
        case .tar: return "TAR"
        }
    }
}

public enum ZBError: Error, LocalizedError {
    case passwordRequired
    case wrongPassword
    case helperMissing(String)
    case readError(String)
    case writeError(String)
    case cancelled
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .passwordRequired: return "归档已加密,需要密码"
        case .wrongPassword: return "密码错误"
        case .helperMissing(let t): return "缺少外挂工具 \(t),请运行: brew install \(t == "7zz" ? "sevenzip" : "unar")"
        case .readError(let m): return "读取失败: \(ZBError.redact(m))"
        case .writeError(let m): return "写入失败: \(ZBError.redact(m))"
        case .cancelled: return "操作已取消"
        case .unsupported(let m): return ZBError.redact(m)
        }
    }

    /// 外挂/libarchive 的原始报错常含绝对路径。展示给用户前把用户主目录、/var/folders
    /// 临时目录等替换为占位符,避免在截图/日志里泄露本机路径结构。
    static func redact(_ s: String) -> String {
        var r = s
        let home = NSHomeDirectory()
        if !home.isEmpty { r = r.replacingOccurrences(of: home, with: "~") }
        r = r.replacingOccurrences(of: NSTemporaryDirectory(), with: "<临时目录>/")
        return r
    }
}

/// 进度回调: (已完成字节, 总字节, 当前文件名) -> 是否继续(false=取消)
/// 总字节为 0 表示进度未知(外挂引擎部分场景)
public typealias ZBProgress = (Int64, Int64, String) -> Bool

public enum ZBLimits {
    /// 列目录条目数上限,防恶意归档用海量条目耗尽内存(DoS)。
    public static let maxEntries = 5_000_000
    static func checkEntryCount(_ n: Int) throws {
        if n > maxEntries {
            throw ZBError.unsupported("归档条目数超过 \(maxEntries) 上限,已拒绝(疑似恶意构造)")
        }
    }
}

enum Charset {
    /// libarchive 的 mbs 转换依赖进程 locale;默认 "C" 会让非 ASCII 文件名转换失败
    /// (读侧 pathname 返回 NULL,写侧 pax header 直接对 NULL strlen 崩溃)。
    /// 进入任何 libarchive 调用前必须引用一次。
    static let ensureLocale: Void = {
        setlocale(LC_ALL, "en_US.UTF-8")
    }()

    static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    static let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))

    /// libarchive 返回的 C 字符串 → Swift String:UTF-8 优先,失败回退 GB18030,
    /// 再修复 CP437 假转换乱码
    static func decode(_ p: UnsafePointer<CChar>?) -> String {
        guard let p else { return "" }
        let data = Data(bytes: p, count: strlen(p))
        if let s = String(data: data, encoding: .utf8) { return repairDOSMojibake(s) }
        if let s = String(data: data, encoding: gb18030) { return s }
        return String(decoding: data, as: UTF8.self) // 有损兜底
    }

    /// libarchive 对无 UTF-8 标志的 zip 文件名按 CP437 转换,GBK 中文名会变成
    /// 箱线/希腊字符乱码(如 年度报告 → ─Ω╢╚▒¿╕µ)。CP437 是 256 字节↔字符双射,
    /// 还原原始字节后按 GB18030 重解;只在结果含 CJK 时才采用,避免误伤。
    static func repairDOSMojibake(_ s: String) -> String {
        let suspicious = s.unicodeScalars.contains {
            (0x2500...0x25FF).contains(Int($0.value)) ||   // 箱线/方块
            (0x0391...0x03C9).contains(Int($0.value)) ||   // 希腊字母
            (0x2552...0x2593).contains(Int($0.value))
        }
        guard suspicious, let bytes = s.data(using: cp437) else { return s }
        if let fixed = String(data: bytes, encoding: gb18030),
           fixed.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains(Int($0.value)) }) {
            return fixed
        }
        return s
    }
}

enum PathSanitizer {
    /// 清洗归档内路径,防 zip-slip:去掉前导 /、.、空段,出现 .. 即拒绝。
    /// 含控制字符(尤其 NUL)的整条路径直接拒绝——NUL 进 Process.arguments 会让
    /// Foundation 抛不可捕获的 NSException 直接 abort 整个 app(已实测),
    /// libarchive 侧 withCString 则会在 NUL 处静默截断造成文件名混淆。
    static func sanitize(_ raw: String) -> String? {
        if raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return nil
        }
        let comps = raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
        var out: [String] = []
        for c in comps {
            if c.isEmpty || c == "." { continue }
            if c == ".." { return nil }
            out.append(String(c))
        }
        return out.isEmpty ? nil : out.joined(separator: "/")
    }

    /// 符号链接目标是否安全:不得为绝对路径,且按相对解析后不得逃出解压根。
    /// linkRel 是该符号链接自身在归档内的相对路径(用于解析 .. 的相对深度)。
    static func isSafeSymlinkTarget(_ target: String, linkRel: String) -> Bool {
        if target.hasPrefix("/") { return false }                 // 绝对路径直接拒绝
        // 链接所在目录的深度
        var depth = linkRel.split(separator: "/").count - 1
        for comp in target.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if comp == "." || comp.isEmpty { continue }
            if comp == ".." {
                depth -= 1
                if depth < 0 { return false }                     // 逃出解压根
            } else {
                depth += 1
            }
        }
        return true
    }

    /// include 匹配:精确路径或目录前缀
    static func matches(_ path: String, include: Set<String>?) -> Bool {
        guard let include else { return true }
        if include.contains(path) { return true }
        for p in include where path.hasPrefix(p.hasSuffix("/") ? p : p + "/") { return true }
        return false
    }
}
