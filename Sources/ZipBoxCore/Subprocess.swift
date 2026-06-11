import Foundation

/// 本地命令行工具的同步执行器。
/// 安全约定:只允许运行白名单内的本地归档工具,stdin 始终接 /dev/null(防交互挂起)。
enum Subprocess {
    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    /// onStdoutChunk 在读取线程被调用,用于进度解析;返回 false 终止进程(取消)
    static func run(_ binary: String, _ args: [String], cwd: URL? = nil,
                    onStdoutChunk: ((String) -> Bool)? = nil) throws -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        p.standardInput = FileHandle.nullDevice
        // 最小化环境,杜绝任何代理类变量影响(本工具全部离线)
        p.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": NSHomeDirectory()]

        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let outLock = NSLock()
        var outData = Data()
        var cancelled = false
        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let d = fh.availableData
            guard !d.isEmpty else { return }
            outLock.lock(); outData.append(d); outLock.unlock()
            if let cb = onStdoutChunk, let s = String(data: d, encoding: .utf8), !cb(s) {
                cancelled = true
                p.terminate()
            }
        }
        var errData = Data()
        errPipe.fileHandleForReading.readabilityHandler = { fh in
            let d = fh.availableData
            guard !d.isEmpty else { return }
            outLock.lock(); errData.append(d); outLock.unlock()
        }

        try p.run()
        p.waitUntilExit()
        // 收尾:读尽残余
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        if let rest = try? outPipe.fileHandleForReading.readToEnd() {
            outLock.lock(); outData.append(rest); outLock.unlock()
        }
        if let rest = try? errPipe.fileHandleForReading.readToEnd() {
            outLock.lock(); errData.append(rest); outLock.unlock()
        }

        if cancelled { throw ZBError.cancelled }
        outLock.lock()
        defer { outLock.unlock() }
        return Result(exitCode: p.terminationStatus,
                      stdout: String(data: outData, encoding: .utf8) ?? "",
                      stderr: String(data: errData, encoding: .utf8) ?? "")
    }

    static func findBinary(_ names: [String]) -> String? {
        // 优先用 app bundle 内嵌的助手(自包含分发,无需 Homebrew),
        // 其次才回退到 Homebrew 路径(开发环境)
        var dirs: [String] = []
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path
        dirs.append(helpers)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin"]
        for d in dirs {
            for n in names {
                let p = d + "/" + n
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        return nil
    }
}
