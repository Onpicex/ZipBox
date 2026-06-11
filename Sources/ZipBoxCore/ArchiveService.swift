import Foundation

/// 统一入口:负责 libarchive ↔ 外挂(7zz/unar)之间的自动路由
public enum ArchiveService {

    // MARK: - 列目录

    public static func list(url: URL, password: String? = nil) throws -> ZBListing {
        do {
            return try ArchiveReader.list(url: url, password: password)
        } catch let err as ZBError {
            if shouldFallback(err) {
                switch ext(url) {
                case "7z": return try SevenZip.list(url: url, password: password)
                case "rar": return try Rar.list(url: url, password: password)
                default: throw err
                }
            }
            throw err
        }
    }

    // MARK: - 解压

    public static func extract(url: URL, password: String? = nil,
                               include: Set<String>? = nil,
                               destination: URL,
                               progress: ZBProgress? = nil) throws {
        // 先列目录:拿到总字节数 + 加密状态,决定路由
        let listing = try list(url: url, password: password)
        let selected = listing.entries.filter { PathSanitizer.matches($0.path, include: include) }
        let totalBytes = selected.reduce(Int64(0)) { $0 + $1.size }
        let needsHelper = selected.contains { $0.encrypted } || listing.engine != "libarchive"

        if needsHelper {
            switch ext(url) {
            case "7z":
                try SevenZip.extract(url: url, password: password,
                                     include: include.map(Array.init),
                                     destination: destination, progress: progress)
                return
            case "rar":
                // unar 不会展开目录参数,把选中目录摊平成具体文件路径
                let files = include == nil ? nil
                    : selected.filter { !$0.isDirectory }.map(\.path)
                try Rar.extract(url: url, password: password, include: files,
                                destination: destination,
                                totalEntries: selected.count, progress: progress)
                return
            default:
                break // zip 等格式 libarchive 自己能解密
            }
        }

        do {
            try ArchiveReader.extract(url: url, password: password, include: include,
                                      destination: destination, totalBytes: totalBytes,
                                      progress: progress)
        } catch let err as ZBError {
            // 兜底:libarchive 中途报加密不支持(列目录阶段探测不到的场景)
            if shouldFallback(err) {
                switch ext(url) {
                case "7z":
                    try SevenZip.extract(url: url, password: password,
                                         include: include.map(Array.init),
                                         destination: destination, progress: progress)
                case "rar":
                    let files = include == nil ? nil
                        : selected.filter { !$0.isDirectory }.map(\.path)
                    try Rar.extract(url: url, password: password, include: files,
                                    destination: destination,
                                    totalEntries: selected.count, progress: progress)
                default: throw err
                }
                return
            }
            throw err
        }
    }

    // MARK: - 创建

    public static func create(at dest: URL, format: ZBFormat, items: [URL],
                              password: String? = nil, level: Int = 6,
                              progress: ZBProgress? = nil) throws {
        guard !items.isEmpty else { throw ZBError.unsupported("没有要压缩的文件") }
        if format == .sevenZ, let p = password, !p.isEmpty {
            try SevenZip.create(at: dest, items: items, password: p,
                                level: level, progress: progress)
            return
        }
        try ArchiveWriter.create(at: dest, format: format, items: items,
                                 password: password, level: level, progress: progress)
    }

    // MARK: - 测试

    @discardableResult
    public static func test(url: URL, password: String? = nil) throws -> Int {
        do {
            return try ArchiveReader.test(url: url, password: password)
        } catch let err as ZBError {
            if shouldFallback(err) {
                switch ext(url) {
                case "7z":
                    try SevenZip.test(url: url, password: password)
                    return (try? SevenZip.list(url: url, password: password).entries.count) ?? 0
                case "rar":
                    // unar 没有独立 test,用解压到临时目录代替
                    let tmp = FileManager.default.temporaryDirectory
                        .appendingPathComponent("zb-test-\(UUID().uuidString)")
                    defer { try? FileManager.default.removeItem(at: tmp) }
                    let listing = try Rar.list(url: url, password: password)
                    try Rar.extract(url: url, password: password, include: nil,
                                    destination: tmp, totalEntries: listing.entries.count,
                                    progress: nil)
                    return listing.entries.count
                default: throw err
                }
            }
            throw err
        }
    }

    // MARK: - 内部

    private static func ext(_ url: URL) -> String { url.pathExtension.lowercased() }

    private static func shouldFallback(_ err: ZBError) -> Bool {
        switch err {
        case .passwordRequired, .wrongPassword:
            // 文件头加密的 7z/rar:libarchive 直接开不了,转外挂试
            return true
        case .unsupported(let m):
            return m.hasPrefix("ENCRYPTED_UNSUPPORTED:")
        default:
            return false
        }
    }
}
