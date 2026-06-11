import Foundation

/// 本地命令行工具的同步执行器。
/// 安全约定:
///  - 只运行固定绝对路径的本地归档工具(7zz/unar/lsar)
///  - 默认用 sandbox-exec 套一层"禁止一切网络"沙箱(运行时硬保证零联网,
///    弥补静态符号门禁抓不到 dlopen 的盲区)
///  - 密码优先经 stdin 传入,不落 argv(见 SevenZipHelper)
enum Subprocess {
    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    /// 禁止外挂进程发起任何网络访问;其余权限不动,保证文件读写正常。
    static let networkDenyProfile = "(version 1)(allow default)(deny network*)"
    static let sandboxExec = "/usr/bin/sandbox-exec"

    /// 向已关闭的管道写入会触发 SIGPIPE(默认动作=终止进程)。全局忽略一次,
    /// 让写失败以错误形式返回而非杀死整个 app。
    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    /// - stdinData: 若非空,写入子进程 stdin 后立即关闭(用于无 argv 传密码);否则接 /dev/null
    /// - denyNetwork: 是否用禁网沙箱包裹(默认 true)
    /// - onStdoutChunk: 读取线程回调,返回 false 终止进程(取消)
    static func run(_ binary: String, _ args: [String], cwd: URL? = nil,
                    stdinData: Data? = nil, denyNetwork: Bool = true,
                    onStdoutChunk: ((String) -> Bool)? = nil) throws -> Result {
        _ = ignoreSIGPIPE
        let p = Process()
        // 禁网沙箱包裹:executable 换成 sandbox-exec,真实命令降为参数
        if denyNetwork, FileManager.default.isExecutableFile(atPath: sandboxExec) {
            p.executableURL = URL(fileURLWithPath: sandboxExec)
            p.arguments = ["-p", networkDenyProfile, binary] + args
        } else {
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = args
        }
        if let cwd { p.currentDirectoryURL = cwd }
        // 最小化环境,杜绝任何代理类变量影响(本工具全部离线)
        p.environment = ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "HOME": NSHomeDirectory()]

        let inPipe: Pipe? = stdinData != nil ? Pipe() : nil
        p.standardInput = inPipe ?? (FileHandle.nullDevice as Any)

        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        let outLock = NSLock()
        var outData = Data()
        var cancelled = false   // 仅在 outLock 内读写,避免跨线程数据竞争
        outPipe.fileHandleForReading.readabilityHandler = { fh in
            let d = fh.availableData
            guard !d.isEmpty else { return }
            outLock.lock(); outData.append(d); outLock.unlock()
            if let cb = onStdoutChunk, let s = String(data: d, encoding: .utf8), !cb(s) {
                outLock.lock(); cancelled = true; outLock.unlock()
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

        // 喂 stdin(密码等)后立刻关闭,避免子进程等待更多输入而挂起。
        // 用 throwing 变体 + try?:子进程若在读 stdin 前已退出,写入触发 EPIPE,
        // 这里安静吞掉而非崩溃。
        if let inPipe, let stdinData {
            try? inPipe.fileHandleForWriting.write(contentsOf: stdinData)
            try? inPipe.fileHandleForWriting.close()
        }

        p.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        if let rest = try? outPipe.fileHandleForReading.readToEnd() {
            outLock.lock(); outData.append(rest); outLock.unlock()
        }
        if let rest = try? errPipe.fileHandleForReading.readToEnd() {
            outLock.lock(); errData.append(rest); outLock.unlock()
        }

        outLock.lock()
        defer { outLock.unlock() }
        if cancelled { throw ZBError.cancelled }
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
