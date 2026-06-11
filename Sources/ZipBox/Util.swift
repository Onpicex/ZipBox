import AppKit
import CoreServices
import SwiftUI
import UniformTypeIdentifiers

enum Fmt {
    static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func size(_ n: Int64) -> String { n == 0 ? "—" : bytes.string(fromByteCount: n) }
    static func mtime(_ d: Date?) -> String { d.map { date.string(from: $0) } ?? "—" }
}

enum FileIcon {
    static func icon(name: String, isDir: Bool) -> NSImage {
        if isDir { return NSWorkspace.shared.icon(for: .folder) }
        let ext = (name as NSString).pathExtension
        let ut = UTType(filenameExtension: ext) ?? .data
        return NSWorkspace.shared.icon(for: ut)
    }
}

/// 常见归档扩展名(用于把"拖入的是归档"和"拖入的是待压缩文件"区分开)
let archiveExtensions: Set<String> = [
    "zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz",
    "zst", "tzst", "lz4", "br", "cab", "iso", "cpio", "cpgz", "deb", "rpm",
    "lzh", "lha", "jar", "war", "ear", "epub", "cbz", "cbr", "xar", "a", "ar",
]

func isArchiveFile(_ url: URL) -> Bool {
    archiveExtensions.contains(url.pathExtension.lowercased())
}

/// 从拖放 provider 中提取文件 URL
func loadFileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
    let group = DispatchGroup()
    var urls: [URL] = []
    let lock = NSLock()
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        group.enter()
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            defer { group.leave() }
            var u: URL? = nil
            if let data = item as? Data { u = URL(dataRepresentation: data, relativeTo: nil) }
            else if let url = item as? URL { u = url }
            if let u { lock.lock(); urls.append(u); lock.unlock() }
        }
    }
    group.notify(queue: .main) { completion(urls) }
}

/// 在 Finder 中显示
func revealInFinder(_ url: URL) {
    NSWorkspace.shared.activateFileViewerSelecting([url])
}

/// 给(从不可信归档解压出的)文件打隔离标记,使系统按"网络下载"对待:
/// 双击未签名 .app / 脚本时 Gatekeeper 会拦截或警告,而非静默执行。
func markQuarantine(_ url: URL) {
    let props: [String: Any] = [
        kLSQuarantineAgentNameKey as String: "ZipBox",
        kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
    ]
    try? (url as NSURL).setResourceValue(props, forKey: .quarantinePropertiesKey)
}

/// 线程安全取消标志
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}

/// 跨窗口桥:AppDelegate 收到 Finder 的"打开文件"请求后,借最近注册的 openWindow 开新窗
@MainActor
final class OpenWindowBridge {
    static let shared = OpenWindowBridge()
    var openArchive: ((URL) -> Void)?
    var pendingCreateItems: [URL]? = nil
}
