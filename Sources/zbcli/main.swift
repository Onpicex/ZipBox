import Foundation
import ZipBoxCore

// ZipBox 引擎的命令行冒烟测试工具
// 用法:
//   zbcli list <archive> [-p pwd]
//   zbcli extract <archive> -o <dir> [-p pwd] [--only path ...]
//   zbcli create <dest> [-p pwd] [-l 0-9] [-f zip|7z|tar.gz|tar.xz|tar.zst|tar] <items...>
//   zbcli test <archive> [-p pwd]

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(("错误: " + msg + "\n").data(using: .utf8)!)
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
guard !args.isEmpty else { fail("缺少子命令") }
let cmd = args.removeFirst()

func takeOpt(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func takeAllOpt(_ name: String) -> [String] {
    var out: [String] = []
    while let v = takeOpt(name) { out.append(v) }
    return out
}

let password = takeOpt("-p")
let levelStr = takeOpt("-l")
let formatStr = takeOpt("-f")
let outDir = takeOpt("-o")
let only = takeAllOpt("--only")

let progressBar: ZBProgress = { done, total, name in
    if total > 0 {
        let pct = total > 0 ? Int(done * 100 / max(total, 1)) : 0
        FileHandle.standardError.write("\r\(pct)% \(name.prefix(50))    ".data(using: .utf8)!)
    }
    return true
}

do {
    switch cmd {
    case "list":
        guard let path = args.first else { fail("缺少归档路径") }
        let listing = try ArchiveService.list(url: URL(fileURLWithPath: path), password: password)
        print("# engine=\(listing.engine) encrypted=\(listing.hasEncryptedEntries) entries=\(listing.entries.count)")
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm"
        for e in listing.entries {
            let t = e.isDirectory ? "d" : (e.isSymlink ? "l" : "-")
            let enc = e.encrypted ? "*" : " "
            let date = e.mtime.map { df.string(from: $0) } ?? "----------------"
            print("\(t)\(enc) \(String(format: "%10d", e.size)) \(date)  \(e.path)")
        }
    case "extract":
        guard let path = args.first, let outDir else { fail("用法: extract <archive> -o <dir>") }
        try ArchiveService.extract(url: URL(fileURLWithPath: path), password: password,
                                   include: only.isEmpty ? nil : Set(only),
                                   destination: URL(fileURLWithPath: outDir),
                                   progress: progressBar)
        FileHandle.standardError.write("\n".data(using: .utf8)!)
        print("解压完成 → \(outDir)")
    case "create":
        guard args.count >= 2 else { fail("用法: create <dest> <items...>") }
        let dest = args.removeFirst()
        let format = ZBFormat(rawValue: formatStr ?? "") ?? {
            // 按目标扩展名推断
            let d = dest.lowercased()
            if d.hasSuffix(".7z") { return .sevenZ }
            if d.hasSuffix(".tar.gz") || d.hasSuffix(".tgz") { return .tarGz }
            if d.hasSuffix(".tar.xz") { return .tarXz }
            if d.hasSuffix(".tar.zst") { return .tarZstd }
            if d.hasSuffix(".tar") { return .tar }
            return .zip
        }()
        try ArchiveService.create(at: URL(fileURLWithPath: dest), format: format,
                                  items: args.map { URL(fileURLWithPath: $0) },
                                  password: password, level: Int(levelStr ?? "6") ?? 6,
                                  progress: progressBar)
        FileHandle.standardError.write("\n".data(using: .utf8)!)
        print("创建完成 → \(dest) (\(format.displayName))")
    case "test":
        guard let path = args.first else { fail("缺少归档路径") }
        let n = try ArchiveService.test(url: URL(fileURLWithPath: path), password: password)
        print("测试通过,共 \(n) 个条目")
    case "selftest-net":
        let r = ZBSelfTest.networkSandbox()
        print("禁网沙箱生效: \(r.sandboxApplied)  基线可连: \(r.baselineConnected)")
        print(r.detail)
        if !(r.sandboxApplied && r.baselineConnected) { fail("网络自检未通过") }
    default:
        fail("未知子命令 \(cmd)")
    }
} catch {
    fail((error as? ZBError)?.errorDescription ?? "\(error)")
}
