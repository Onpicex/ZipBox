import CArchive
import Foundation

/// libarchive 读取侧:列目录、解压、测试
public enum ArchiveReader {

    // MARK: - 列目录

    public static func list(url: URL, password: String?) throws -> ZBListing {
        let a = try openArchive(url: url, password: password)
        defer { archive_read_free(a) }

        var entries: [ZBEntry] = []
        var anyEncrypted = false
        var e: OpaquePointer? = nil
        while true {
            let r = archive_read_next_header(a, &e)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN { throw mapError(a, password: password, fallback: "读取归档条目失败") }
            guard let entry = makeEntry(e) else { archive_read_data_skip(a); continue }
            if entry.encrypted { anyEncrypted = true }
            entries.append(entry)
            try ZBLimits.checkEntryCount(entries.count)
            archive_read_data_skip(a)
        }
        return ZBListing(entries: entries, engine: "libarchive", hasEncryptedEntries: anyEncrypted)
    }

    // MARK: - 解压

    /// include 为 nil 表示全部解压;路径匹配含目录前缀。保留归档内完整相对路径。
    public static func extract(url: URL, password: String?, include: Set<String>?,
                               destination rawDestination: URL, totalBytes: Int64,
                               progress: ZBProgress?) throws {
        // 解析目标路径中已有的符号链接(如 /tmp → /private/tmp),
        // 否则 SECURE_SYMLINKS 会把合法目标误判为攻击路径。
        // 不能用 URL.resolvingSymlinksInPath():它会把 /private/tmp 折回 /tmp。
        try FileManager.default.createDirectory(at: rawDestination, withIntermediateDirectories: true)
        var destination = rawDestination
        if let r = realpath(rawDestination.path, nil) {
            destination = URL(fileURLWithPath: String(cString: r))
            free(r)
        }
        let a = try openArchive(url: url, password: password)
        defer { archive_read_free(a) }

        let disk = archive_write_disk_new()
        defer { archive_write_free(disk) }
        let flags = ARCHIVE_EXTRACT_TIME | ARCHIVE_EXTRACT_PERM |
                    ARCHIVE_EXTRACT_SECURE_SYMLINKS | ARCHIVE_EXTRACT_SECURE_NODOTDOT |
                    ARCHIVE_EXTRACT_UNLINK
        archive_write_disk_set_options(disk, flags)
        archive_write_disk_set_standard_lookup(disk)

        // 压缩炸弹/磁盘填满防护:不允许写入量逼近目标卷可用空间。
        // 留 512MB 余量,既挡住"几 KB 炸出几十 GB"的攻击,也避免合法大解压把盘写死。
        let freeBudget: Int64 = {
            let vals = try? destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            let avail = Int64(vals?.volumeAvailableCapacityForImportantUsage ?? 0)
            return avail > 0 ? max(0, avail - 512 * 1024 * 1024) : Int64.max
        }()

        var done: Int64 = 0
        var e: OpaquePointer? = nil
        while true {
            let r = archive_read_next_header(a, &e)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN { throw mapError(a, password: password, fallback: "读取归档条目失败") }

            let rawPath = Charset.decode(archive_entry_pathname(e))
            guard let rel = PathSanitizer.sanitize(rawPath),
                  PathSanitizer.matches(rel, include: include) else {
                archive_read_data_skip(a)
                continue
            }

            // 符号链接目标越界防护:libarchive 的 SECURE_SYMLINKS 已挡住"借符号链接写穿越",
            // 这里进一步拒绝创建指向解压目录之外(绝对路径或 .. 逃逸)的悬空符号链接,
            // 避免解压结果里埋下指向受害者敏感文件的链接。
            if (archive_entry_filetype(e) & 0o170000) == 0o120000,
               let tgt = archive_entry_symlink(e) {
                if !PathSanitizer.isSafeSymlinkTarget(Charset.decode(tgt), linkRel: rel) {
                    archive_read_data_skip(a)
                    continue
                }
            }

            let target = destination.appendingPathComponent(rel).path
            target.withCString { archive_entry_copy_pathname(e, $0) }
            // 硬链接目标也要重定位到解压目录内;目标不安全(含 .. 或绝对路径)直接跳过该条目,
            // 不能原样透传——否则可能在解压目录外建立硬链接指向受害者敏感文件。
            if let hl = archive_entry_hardlink(e) {
                guard let hlRel = PathSanitizer.sanitize(Charset.decode(hl)) else {
                    archive_read_data_skip(a)
                    continue
                }
                destination.appendingPathComponent(hlRel).path
                    .withCString { archive_entry_copy_hardlink(e, $0) }
            }

            let wr = archive_write_header(disk, e)
            if wr < ARCHIVE_WARN { throw ZBError.writeError(errString(disk, "无法创建 \(rel)")) }

            if archive_entry_size(e) > 0 {
                var buff: UnsafeRawPointer? = nil
                var size: size_t = 0
                var offset: la_int64_t = 0
                while true {
                    let dr = archive_read_data_block(a, &buff, &size, &offset)
                    if dr == ARCHIVE_EOF { break }
                    if dr < ARCHIVE_WARN { throw mapError(a, password: password, fallback: "解压 \(rel) 失败") }
                    let dw = archive_write_data_block(disk, buff, size, offset)
                    if dw < Int(ARCHIVE_WARN) { throw ZBError.writeError(errString(disk, "写出 \(rel) 失败")) }
                    done += Int64(size)
                    if done > freeBudget {
                        throw ZBError.readError("解压内容异常膨胀,已中止以保护磁盘(疑似压缩炸弹)")
                    }
                    if let progress, !progress(done, totalBytes, rel) { throw ZBError.cancelled }
                }
            }
            archive_write_finish_entry(disk)
            if let progress, !progress(done, totalBytes, rel) { throw ZBError.cancelled }
        }
    }

    // MARK: - 测试

    /// 读穿所有数据块验证完整性,返回测试的条目数
    @discardableResult
    public static func test(url: URL, password: String?) throws -> Int {
        let a = try openArchive(url: url, password: password)
        defer { archive_read_free(a) }

        var count = 0
        var e: OpaquePointer? = nil
        var buf = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let r = archive_read_next_header(a, &e)
            if r == ARCHIVE_EOF { break }
            if r < ARCHIVE_WARN { throw mapError(a, password: password, fallback: "读取归档条目失败") }
            let name = Charset.decode(archive_entry_pathname(e))
            while true {
                let n = archive_read_data(a, &buf, buf.count)
                if n == 0 { break }
                if n < 0 { throw mapError(a, password: password, fallback: "测试 \(name) 失败") }
            }
            count += 1
        }
        return count
    }

    // MARK: - 内部

    private static func openArchive(url: URL, password: String?) throws -> OpaquePointer {
        _ = Charset.ensureLocale
        guard let a = archive_read_new() else { throw ZBError.readError("archive_read_new 失败") }
        archive_read_support_filter_all(a)
        archive_read_support_format_all(a)
        if let password, !password.isEmpty { archive_read_add_passphrase(a, password) }
        guard archive_read_open_filename(a, url.path, 256 * 1024) == ARCHIVE_OK else {
            let err = mapError(a, password: password, fallback: "无法打开归档")
            archive_read_free(a)
            throw err
        }
        return a
    }

    private static func makeEntry(_ e: OpaquePointer?) -> ZBEntry? {
        let raw = Charset.decode(archive_entry_pathname(e))
        guard let path = PathSanitizer.sanitize(raw) else { return nil }
        let ft = archive_entry_filetype(e)
        let isDir = (ft & 0o170000) == 0o040000 || raw.hasSuffix("/")
        let isLink = (ft & 0o170000) == 0o120000
        let size = archive_entry_size_is_set(e) != 0 ? archive_entry_size(e) : 0
        let mtime: Date? = archive_entry_mtime_is_set(e) != 0
            ? Date(timeIntervalSince1970: TimeInterval(archive_entry_mtime(e))) : nil
        return ZBEntry(path: path, isDirectory: isDir, isSymlink: isLink,
                       size: isDir ? 0 : size, mtime: mtime,
                       encrypted: archive_entry_is_encrypted(e) != 0)
    }

    private static func errString(_ a: OpaquePointer?, _ fallback: String) -> String {
        if let c = archive_error_string(a) { return String(cString: c) }
        return fallback
    }

    /// 把 libarchive 错误归类:密码缺失/密码错误/加密不支持(由上层路由外挂)/普通读错误
    static func mapError(_ a: OpaquePointer?, password: String?, fallback: String) -> ZBError {
        let msg = errString(a, fallback)
        let lower = msg.lowercased()
        if lower.contains("passphrase is required") || lower.contains("passphrase required") {
            return .passwordRequired
        }
        if lower.contains("incorrect passphrase") || lower.contains("wrong password") {
            return .wrongPassword
        }
        if lower.contains("encrypt") && lower.contains("not") && lower.contains("supported") {
            // libarchive 不支持的加密(7z 内容加密 / rar5 加密 / 加密文件头)→ 上层转外挂
            return .unsupported("ENCRYPTED_UNSUPPORTED:" + msg)
        }
        if password != nil && (lower.contains("crc") || lower.contains("checksum")) {
            // 提供了密码但校验失败:zipcrypto 错密码的典型表现
            return .wrongPassword
        }
        return .readError(msg)
    }
}
