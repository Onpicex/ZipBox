import Foundation

/// unar/lsar 外挂:处理 libarchive 做不了的加密 rar(rar5 内容加密 / 文件名加密)
/// 注意:unar 密码错误时退出码仍为 0,只能解析输出文本。
public enum Rar {

    public static var unarPath: String? { Subprocess.findBinary(["unar"]) }
    public static var lsarPath: String? { Subprocess.findBinary(["lsar"]) }

    // MARK: - 列目录(lsar JSON)

    public static func list(url: URL, password: String?) throws -> ZBListing {
        guard let bin = lsarPath else { throw ZBError.helperMissing("unar") }
        var args = ["-j"]
        if let p = password, !p.isEmpty { args += ["-p", p] }
        args += ["--", url.path]   // -- 终止选项解析,防归档路径被当选项
        let r = try Subprocess.run(bin, args)
        try checkTextForPasswordError(r.stdout + r.stderr, password: password)

        guard let data = r.stdout.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = obj["lsarContents"] as? [[String: Any]] else {
            throw ZBError.readError("lsar 输出无法解析")
        }
        try ZBLimits.checkEntryCount(contents.count)

        var entries: [ZBEntry] = []
        var anyEnc = false
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"   // lsar: "2018-09-26 18:13:08 +0800" 取前 19 位
        df.timeZone = .current
        for item in contents {
            guard let rawName = item["XADFileName"] as? String,
                  let path = PathSanitizer.sanitize(rawName) else { continue }
            let isDir = (item["XADIsDirectory"] as? NSNumber)?.boolValue ?? false
            let enc = (item["XADIsEncrypted"] as? NSNumber)?.boolValue ?? false
            if enc { anyEnc = true }
            let size = (item["XADFileSize"] as? NSNumber)?.int64Value ?? 0
            var mtime: Date? = nil
            if let ds = item["XADLastModificationDate"] as? String {
                mtime = df.date(from: String(ds.prefix(19)))
            }
            entries.append(ZBEntry(path: path, isDirectory: isDir,
                                   isSymlink: false, size: isDir ? 0 : size,
                                   mtime: mtime, encrypted: enc))
        }
        return ZBListing(entries: entries, engine: "lsar",
                         hasEncryptedEntries: anyEnc || (obj["lsarEncrypted"] as? NSNumber)?.boolValue ?? false)
    }

    // MARK: - 解压

    public static func extract(url: URL, password: String?, include: [String]?,
                               destination: URL, totalEntries: Int,
                               progress: ZBProgress?) throws {
        guard let bin = unarPath else { throw ZBError.helperMissing("unar") }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        var args = ["-D", "-f", "-o", destination.path]   // -D 不建外层目录,-f 覆盖
        if let p = password, !p.isEmpty { args += ["-p", p] }
        // 安全关键:`--` 之后全部按位置参数解析。否则归档内以 - 开头的成员名
        // (随 include 透传给 unar)会被 unar 当成选项 → 参数注入(已实测可触发)。
        args += ["--", url.path]
        if let include, !include.isEmpty { args += include }

        // unar 每解一个文件输出一行,用行数估进度
        var lines = 0
        let parser: ((String) -> Bool)? = progress.map { cb in
            { chunk in
                lines += chunk.filter { $0 == "\n" }.count
                return cb(Int64(min(lines, totalEntries)), Int64(max(totalEntries, 1)), "")
            }
        }
        let r = try Subprocess.run(bin, args, onStdoutChunk: parser)
        try checkTextForPasswordError(r.stdout + r.stderr, password: password)
        if r.exitCode != 0 {
            throw ZBError.readError("unar 退出码 \(r.exitCode): \(r.stderr.prefix(200))")
        }
        // unar 把单文件失败也写进 stdout
        if r.stdout.contains("Failed!") {
            throw ZBError.readError("部分文件解压失败(归档可能损坏或密码不完全匹配)")
        }
    }

    // MARK: - 内部

    private static func checkTextForPasswordError(_ text: String, password: String?) throws {
        let lower = text.lowercased()
        if lower.contains("wrong password") || lower.contains("requires a password") {
            throw (password?.isEmpty ?? true) ? ZBError.passwordRequired : ZBError.wrongPassword
        }
    }
}
