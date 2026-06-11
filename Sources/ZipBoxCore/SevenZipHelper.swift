import Foundation

/// 7zz 外挂:处理 libarchive 做不了的加密 7z(读+写)
public enum SevenZip {

    public static var binaryPath: String? { Subprocess.findBinary(["7zz", "7z"]) }

    static func requireBinary() throws -> String {
        guard let b = binaryPath else { throw ZBError.helperMissing("7zz") }
        return b
    }

    /// 解压/列举/测试时把密码经 stdin 喂给 7zz(prompt 模式读一行),不落 argv。
    /// 不带 -p 时 7zz 遇加密档会提示并从 stdin 读取(已实测;捆绑固定版本行为已钉死)。
    private static func readStdin(_ password: String?) -> Data? {
        guard let p = password, !p.isEmpty else { return nil }
        return Data((p + "\n").utf8)
    }

    // MARK: - 列目录(-slt 结构化输出)

    public static func list(url: URL, password: String?) throws -> ZBListing {
        let bin = try requireBinary()
        // 密码经 stdin,不进 argv
        let args = ["l", "-slt", "-ba", "--", url.path]
        let r = try Subprocess.run(bin, args, stdinData: readStdin(password))
        if r.exitCode != 0 { throw classifyFailure(r, password: password) }

        var entries: [ZBEntry] = []
        var anyEnc = false
        var cur: [String: String] = [:]
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.timeZone = .current

        func flush() {
            guard let rawPath = cur["Path"], !rawPath.isEmpty else { cur = [:]; return }
            guard let path = PathSanitizer.sanitize(rawPath.replacingOccurrences(of: "\\", with: "/"))
            else { cur = [:]; return }
            let isDir = cur["Folder"] == "+" || (cur["Attributes"]?.contains("D") ?? false)
            let enc = cur["Encrypted"] == "+"
            if enc { anyEnc = true }
            let size = Int64(cur["Size"] ?? "") ?? 0
            let mtime = cur["Modified"].flatMap { df.date(from: String($0.prefix(19))) }
            entries.append(ZBEntry(path: path, isDirectory: isDir,
                                   isSymlink: cur["Attributes"]?.contains("l") ?? false,
                                   size: isDir ? 0 : size, mtime: mtime, encrypted: enc))
            cur = [:]
        }

        for line in r.stdout.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { flush(); try ZBLimits.checkEntryCount(entries.count); continue }
            if let eq = t.range(of: " = ") {
                cur[String(t[..<eq.lowerBound])] = String(t[eq.upperBound...])
            }
        }
        flush()
        try ZBLimits.checkEntryCount(entries.count)
        return ZBListing(entries: entries, engine: "7zz", hasEncryptedEntries: anyEnc)
    }

    // MARK: - 解压

    public static func extract(url: URL, password: String?, include: [String]?,
                               destination: URL, progress: ZBProgress?) throws {
        let bin = try requireBinary()
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // 密码经 stdin,不进 argv
        var args = ["x", "-o\(destination.path)", "-y", "-bsp1", "-bso0", "--", url.path]
        if let include, !include.isEmpty {
            // -- 之后按归档内路径选择;@ 开头的名字会被 7zz 当 listfile,极罕见,直接拒绝
            if include.contains(where: { $0.hasPrefix("@") }) {
                throw ZBError.unsupported("包含以 @ 开头的文件名,请解压整个归档")
            }
            args += include
        }
        let r = try Subprocess.run(bin, args, stdinData: readStdin(password),
                                   onStdoutChunk: progressParser(progress))
        if r.exitCode != 0 { throw classifyFailure(r, password: password) }
    }

    // MARK: - 创建(加密 7z 唯一路径,也可用于普通 7z)

    public static func create(at dest: URL, items: [URL], password: String?,
                              level: Int, progress: ZBProgress?) throws {
        let bin = try requireBinary()
        let parents = Set(items.map { $0.standardizedFileURL.deletingLastPathComponent().path })
        guard parents.count == 1, let parent = parents.first else {
            throw ZBError.unsupported("加密 7z 暂要求所有项目位于同一文件夹")
        }
        let names = items.map { $0.standardizedFileURL.lastPathComponent }

        let tmp = dest.deletingLastPathComponent()
            .appendingPathComponent(".zbtmp-\(UUID().uuidString).7z")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var args = ["a", tmp.path, "-t7z", "-mx\(max(0, min(9, level)))", "-y", "-bsp1", "-bso0"]
        var stdin: Data? = nil
        if let p = password, !p.isEmpty {
            // -p 不带值触发 prompt 模式:从 stdin 读"密码"+"确认密码"两行,不落 argv
            args += ["-p", "-mhe=on"]       // -mhe=on 连文件名一起加密
            stdin = Data((p + "\n" + p + "\n").utf8)
        }
        if names.contains(where: { $0.hasPrefix("@") }) {
            throw ZBError.unsupported("包含以 @ 开头的文件名,7zz 无法安全处理")
        }
        args += ["--"] + names
        let r = try Subprocess.run(bin, args, cwd: URL(fileURLWithPath: parent),
                                   stdinData: stdin, onStdoutChunk: progressParser(progress))
        if r.exitCode != 0 { throw classifyFailure(r, password: password) }

        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.moveItem(at: tmp, to: dest)
    }

    // MARK: - 测试

    public static func test(url: URL, password: String?) throws {
        let bin = try requireBinary()
        let r = try Subprocess.run(bin, ["t", "-y", "-bso0", "--", url.path],
                                   stdinData: readStdin(password))
        if r.exitCode != 0 { throw classifyFailure(r, password: password) }
    }

    // MARK: - 内部

    /// 解析 7zz -bsp1 输出里的 "NN%" 作为进度(分母用 100 归一化到字节未知模式)
    private static func progressParser(_ progress: ZBProgress?) -> ((String) -> Bool)? {
        guard let progress else { return nil }
        return { chunk in
            var pct: Int? = nil
            var digits = ""
            for ch in chunk {
                if ch.isNumber { digits.append(ch) }
                else if ch == "%", !digits.isEmpty { pct = Int(digits); digits = "" }
                else { digits = "" }
            }
            if let pct { return progress(Int64(pct), 100, "") }
            return true
        }
    }

    private static func classifyFailure(_ r: Subprocess.Result, password: String?) -> ZBError {
        let all = (r.stdout + "\n" + r.stderr).lowercased()
        let noPassword = password?.isEmpty ?? true
        // "break signaled":加密档在密码 prompt 处读到 stdin EOF(即我们没提供密码)→ 需要密码
        if noPassword && all.contains("break signaled") {
            return .passwordRequired
        }
        if all.contains("wrong password") || all.contains("cannot open encrypted")
            || all.contains("break signaled") {
            return noPassword ? .passwordRequired : .wrongPassword
        }
        let detail = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return .readError(detail.isEmpty ? "7zz 退出码 \(r.exitCode)" : detail)
    }
}
