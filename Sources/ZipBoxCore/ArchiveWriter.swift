import CArchive
import Foundation

/// libarchive 写入侧:创建 zip / 7z(无密码)/ tar 系列
/// 加密 7z 由 ArchiveService 路由到 SevenZip 外挂,不会进到这里。
public enum ArchiveWriter {

    public static func create(at dest: URL, format: ZBFormat, items: [URL],
                              password: String?, level: Int,
                              progress: ZBProgress?) throws {
        if format == .sevenZ, let p = password, !p.isEmpty {
            throw ZBError.unsupported("加密 7z 应由 7zz 外挂处理")
        }
        if let p = password, !p.isEmpty, !format.supportsEncryption {
            throw ZBError.unsupported("\(format.displayName) 不支持加密")
        }

        _ = Charset.ensureLocale
        let fm = FileManager.default
        // 先收集文件清单和总字节数(进度分母)
        let plan = try collectPlan(items: items)

        // 写临时文件,成功后原子替换
        let tmp = dest.deletingLastPathComponent()
            .appendingPathComponent(".zbtmp-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? fm.removeItem(at: tmp) }

        guard let a = archive_write_new() else { throw ZBError.writeError("archive_write_new 失败") }
        defer { archive_write_free(a) }

        try configure(a, format: format, password: password, level: level)
        guard archive_write_open_filename(a, tmp.path) == ARCHIVE_OK else {
            throw ZBError.writeError(errString(a, "无法创建文件 \(tmp.lastPathComponent)"))
        }

        var done: Int64 = 0
        let buf = [UInt8](repeating: 0, count: 512 * 1024)
        for item in plan.files {
            let attrs = try fm.attributesOfItem(atPath: item.fsURL.path)
            let type = attrs[.type] as? FileAttributeType
            let perm = (attrs[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
            let mdate = attrs[.modificationDate] as? Date

            guard let e = archive_entry_new() else { throw ZBError.writeError("archive_entry_new 失败") }
            defer { archive_entry_free(e) }

            archive_entry_set_pathname_utf8(e, item.relPath)
            if let mdate { archive_entry_set_mtime(e, time_t(mdate.timeIntervalSince1970), 0) }
            archive_entry_set_perm(e, mode_t(perm))

            switch type {
            case .typeDirectory:
                archive_entry_set_filetype(e, UInt32(0o040000))
                archive_entry_set_size(e, 0)
                try writeHeader(a, e, item.relPath)
            case .typeSymbolicLink:
                archive_entry_set_filetype(e, UInt32(0o120000))
                let target = try fm.destinationOfSymbolicLink(atPath: item.fsURL.path)
                archive_entry_set_symlink_utf8(e, target)
                try writeHeader(a, e, item.relPath)
            default:
                let fsize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                archive_entry_set_filetype(e, UInt32(0o100000))
                archive_entry_set_size(e, fsize)
                try writeHeader(a, e, item.relPath)
                if fsize > 0 {
                    guard let fh = FileHandle(forReadingAtPath: item.fsURL.path) else {
                        throw ZBError.writeError("无法读取 \(item.relPath)")
                    }
                    defer { try? fh.close() }
                    while true {
                        let data = fh.readData(ofLength: buf.count)
                        if data.isEmpty { break }
                        let n = data.withUnsafeBytes { archive_write_data(a, $0.baseAddress, $0.count) }
                        if n < 0 { throw ZBError.writeError(errString(a, "写入 \(item.relPath) 失败")) }
                        done += Int64(data.count)
                        if let progress, !progress(done, plan.totalBytes, item.relPath) {
                            throw ZBError.cancelled
                        }
                    }
                }
            }
            if let progress, !progress(done, plan.totalBytes, item.relPath) { throw ZBError.cancelled }
        }

        guard archive_write_close(a) == ARCHIVE_OK else {
            throw ZBError.writeError(errString(a, "关闭归档失败"))
        }
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: tmp, to: dest)
    }

    // MARK: - 内部

    struct PlanItem { let fsURL: URL; let relPath: String }
    struct Plan { let files: [PlanItem]; let totalBytes: Int64 }

    /// 展开 items(文件或目录)为完整文件清单,relPath 以各 item 的名字为根
    static func collectPlan(items: [URL]) throws -> Plan {
        let fm = FileManager.default
        var files: [PlanItem] = []
        var total: Int64 = 0
        var seen = Set<String>()

        for item in items {
            let std = item.standardizedFileURL
            let name = std.lastPathComponent
            guard !name.isEmpty, !seen.contains(name) else {
                throw ZBError.unsupported("顶层名字重复: \(name)")
            }
            seen.insert(name)

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: std.path, isDirectory: &isDir) else {
                throw ZBError.readError("文件不存在: \(std.path)")
            }
            let attrs = try fm.attributesOfItem(atPath: std.path)
            files.append(PlanItem(fsURL: std, relPath: name))
            if (attrs[.type] as? FileAttributeType) == .typeRegular {
                total += (attrs[.size] as? NSNumber)?.int64Value ?? 0
            }

            if isDir.boolValue && (attrs[.type] as? FileAttributeType) != .typeSymbolicLink {
                if let en = fm.enumerator(at: std, includingPropertiesForKeys:
                        [.fileSizeKey, .isRegularFileKey], options: []) {
                    for case let sub as URL in en {
                        let subStd = sub.standardizedFileURL
                        guard subStd.path.hasPrefix(std.path + "/") else { continue }
                        let rel = name + "/" + subStd.path.dropFirst(std.path.count + 1)
                        files.append(PlanItem(fsURL: subStd, relPath: rel))
                        let v = try? subStd.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                        if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
                    }
                }
            }
        }
        return Plan(files: files, totalBytes: total)
    }

    private static func configure(_ a: OpaquePointer, format: ZBFormat,
                                  password: String?, level: Int) throws {
        let lv = max(0, min(9, level))
        switch format {
        case .zip:
            archive_write_set_format_zip(a)
            try setOpt(a, "zip:compression-level=\(lv)")
            if let p = password, !p.isEmpty {
                try setOpt(a, "zip:encryption=aes256")
                guard archive_write_set_passphrase(a, p) == ARCHIVE_OK else {
                    throw ZBError.writeError("设置密码失败")
                }
            }
        case .sevenZ:
            archive_write_set_format_7zip(a)
            try setOpt(a, "7zip:compression=lzma2")
            try setOpt(a, "7zip:compression-level=\(lv)")
        case .tarGz:
            archive_write_set_format_pax_restricted(a)
            archive_write_add_filter_gzip(a)
            try setOpt(a, "gzip:compression-level=\(lv)")
        case .tarXz:
            archive_write_set_format_pax_restricted(a)
            archive_write_add_filter_xz(a)
            try setOpt(a, "xz:compression-level=\(lv)")
        case .tarZstd:
            archive_write_set_format_pax_restricted(a)
            archive_write_add_filter_zstd(a)
            try setOpt(a, "zstd:compression-level=\(max(1, lv * 2))")
        case .tar:
            archive_write_set_format_pax_restricted(a)
        }
    }

    private static func setOpt(_ a: OpaquePointer, _ opt: String) throws {
        guard archive_write_set_options(a, opt) == ARCHIVE_OK else {
            throw ZBError.writeError("选项不被支持: \(opt) (\(errString(a, "")))")
        }
    }

    private static func writeHeader(_ a: OpaquePointer, _ e: OpaquePointer, _ name: String) throws {
        guard archive_write_header(a, e) >= ARCHIVE_WARN else {
            throw ZBError.writeError(errString(a, "写入条目头失败: \(name)"))
        }
    }

    private static func errString(_ a: OpaquePointer?, _ fallback: String) -> String {
        if let c = archive_error_string(a) { return String(cString: c) }
        return fallback
    }
}
