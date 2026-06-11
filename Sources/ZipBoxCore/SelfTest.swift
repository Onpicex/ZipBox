import Foundation

/// 运行时安全自检:用与外挂完全相同的生产代码路径(Subprocess.run + 禁网沙箱)
/// 真实发起一次网络连接,确认被内核拦截。让"零联网"成为可现场验证的事实,
/// 而非只靠静态符号扫描的承诺。
public enum ZBSelfTest {
    public struct NetworkResult {
        public let sandboxApplied: Bool   // denyNetwork 路径下连接被拒
        public let baselineConnected: Bool // 不禁网时能连(证明探针本身有效)
        public let detail: String
    }

    private static let probe =
        "import socket,sys\n" +
        "try:\n" +
        "    s=socket.socket(); s.settimeout(3); s.connect(('1.1.1.1',53)); print('CONNECT_OK')\n" +
        "except Exception as e:\n" +
        "    print('BLOCKED:'+type(e).__name__)\n"

    public static func networkSandbox() -> NetworkResult {
        let py = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: py) else {
            return NetworkResult(sandboxApplied: false, baselineConnected: false,
                                 detail: "无 /usr/bin/python3,跳过")
        }
        let sandboxed = (try? Subprocess.run(py, ["-c", probe], denyNetwork: true))?.stdout ?? ""
        let baseline = (try? Subprocess.run(py, ["-c", probe], denyNetwork: false))?.stdout ?? ""
        return NetworkResult(
            sandboxApplied: sandboxed.contains("BLOCKED"),
            baselineConnected: baseline.contains("CONNECT_OK"),
            detail: "sandboxed=\(sandboxed.trimmingCharacters(in: .whitespacesAndNewlines)) " +
                    "baseline=\(baseline.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
