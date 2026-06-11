import AppKit
import SwiftUI
import ZipBoxCore

/// 浏览列表里的一行
struct Row: Identifiable, Hashable {
    let id: String          // 归档内完整路径
    let name: String        // 当前层显示名(搜索模式下为完整路径)
    let isDir: Bool
    let isSymlink: Bool
    let size: Int64
    let mtime: Date?
    let encrypted: Bool

    var mtimeStamp: Double { mtime?.timeIntervalSince1970 ?? 0 }
}

struct PasswordPrompt: Identifiable {
    let id = UUID()
    let message: String
    let onSubmit: (String) -> Void
}

struct ProgressState {
    var title: String
    var done: Int64 = 0
    var total: Int64 = 0
    var file: String = ""
}

struct CreateRequest: Identifiable {
    let id = UUID()
    var items: [URL]
}

@MainActor
final class ArchiveModel: ObservableObject {
    @Published var url: URL?
    @Published var listing: ZBListing?
    @Published var currentDir = ""            // "" = 根
    @Published var selection = Set<String>()
    @Published var search = ""

    @Published var passwordPrompt: PasswordPrompt?
    @Published var progress: ProgressState?
    @Published var alertMessage: String?
    @Published var createRequest: CreateRequest?

    /// 当前归档密码,仅保存在内存,退出即失
    private var password: String?
    /// 当前进行中操作的取消标志;每次操作独立 new 一个,杜绝"取消上一次误杀下一次"
    private var currentCancelFlag: CancelFlag?
    /// 打开代际:每次 open() 自增。异步列目录回调回来时若代际已变(用户切了归档),
    /// 丢弃陈旧结果,避免覆盖新归档的状态。
    private var openGeneration = 0

    private var dirIndex: [String: [Row]] = [:]
    private var dirSizes: [String: Int64] = [:]

    // MARK: - 打开 / 列目录

    func open(_ archiveURL: URL) {
        openGeneration += 1
        url = archiveURL
        password = nil
        currentDir = ""
        selection = []
        search = ""
        listing = nil
        reload()
    }

    func reload() {
        guard let url else { return }
        let gen = openGeneration
        perform(title: "正在读取归档…", showProgress: false) { pwd, _ in
            try ArchiveService.list(url: url, password: pwd)
        } done: { [weak self] listing in
            guard let self, self.openGeneration == gen else { return }  // 已切归档,丢弃陈旧结果
            self.listing = listing
            self.rebuildIndex(listing)
        }
    }

    // MARK: - 行数据

    func rows() -> [Row] {
        if !search.isEmpty {
            let q = search.lowercased()
            return (listing?.entries ?? [])
                .filter { $0.path.lowercased().contains(q) }
                .map { e in
                    Row(id: e.path, name: e.path, isDir: e.isDirectory, isSymlink: e.isSymlink,
                        size: e.isDirectory ? (dirSizes[e.path] ?? 0) : e.size,
                        mtime: e.mtime, encrypted: e.encrypted)
                }
        }
        return dirIndex[currentDir] ?? []
    }

    var totalEntryCount: Int { listing?.entries.count ?? 0 }

    var selectionSize: Int64 {
        guard let listing else { return 0 }
        let sel = selection
        return listing.entries
            .filter { e in sel.contains(e.path) || sel.contains(where: { e.path.hasPrefix($0 + "/") }) }
            .reduce(0) { $0 + $1.size }
    }

    private func rebuildIndex(_ listing: ZBListing) {
        var dirs: [String: [String: Row]] = ["": [:]]
        var sizes: [String: Int64] = [:]

        for e in listing.entries {
            let comps = e.path.split(separator: "/").map(String.init)
            guard !comps.isEmpty else { continue }
            var parent = ""
            for (i, c) in comps.enumerated() {
                let full = parent.isEmpty ? c : parent + "/" + c
                let isLeaf = i == comps.count - 1
                if isLeaf && !e.isDirectory {
                    dirs[parent, default: [:]][full] = Row(
                        id: full, name: c, isDir: false, isSymlink: e.isSymlink,
                        size: e.size, mtime: e.mtime, encrypted: e.encrypted)
                } else {
                    // 目录:可能是显式条目,也可能从文件路径隐式推出
                    let existing = dirs[parent]?[full]
                    if existing == nil || isLeaf {
                        dirs[parent, default: [:]][full] = Row(
                            id: full, name: c, isDir: true, isSymlink: false,
                            size: 0, mtime: isLeaf ? e.mtime : existing?.mtime,
                            encrypted: isLeaf ? e.encrypted : (existing?.encrypted ?? false))
                    }
                    if dirs[full] == nil { dirs[full] = [:] }
                }
                if !e.isDirectory && !isLeaf { sizes[full, default: 0] += e.size }
                parent = full
            }
        }
        dirSizes = sizes
        dirIndex = dirs.mapValues { m in
            m.values.map { r in
                r.isDir ? Row(id: r.id, name: r.name, isDir: true, isSymlink: r.isSymlink,
                              size: sizes[r.id] ?? 0, mtime: r.mtime, encrypted: r.encrypted) : r
            }
        }
    }

    // MARK: - 导航

    var breadcrumb: [(name: String, dir: String)] {
        var out: [(String, String)] = [(url?.lastPathComponent ?? "归档", "")]
        var acc = ""
        for c in currentDir.split(separator: "/") {
            acc = acc.isEmpty ? String(c) : acc + "/" + c
            out.append((String(c), acc))
        }
        return out
    }

    func enter(_ dir: String) {
        currentDir = dir
        selection = []
        search = ""
    }

    // MARK: - 解压

    func extractAll() { extract(include: nil) }

    func extractSelection() {
        guard !selection.isEmpty else { return }
        extract(include: selection)
    }

    private func extract(include: Set<String>?) {
        guard let url else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = url.deletingLastPathComponent()
        panel.prompt = "解压到此处"
        panel.message = include == nil ? "选择「\(url.lastPathComponent)」的解压位置" : "选择所选 \(include!.count) 项的解压位置"
        guard panel.runModal() == .OK, let chosen = panel.url else { return }

        // 归档根部不止一个条目时,自动套一层同名文件夹,避免散落
        var dest = chosen
        if include == nil, (dirIndex[""]?.count ?? 0) > 1 {
            dest = chosen.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
        }
        let destination = dest

        perform(title: "正在解压…", showProgress: true) { pwd, cb in
            try ArchiveService.extract(url: url, password: pwd, include: include,
                                       destination: destination, progress: cb)
        } done: { _ in
            revealInFinder(destination)
        }
    }

    /// 双击文件:解压到临时目录并用默认应用打开
    func openEntry(_ path: String) {
        guard let url else { return }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZipBox-preview-\(ProcessInfo.processInfo.processIdentifier)")
            .appendingPathComponent(UUID().uuidString)
        perform(title: "正在准备预览…", showProgress: true) { pwd, cb in
            try ArchiveService.extract(url: url, password: pwd, include: [path],
                                       destination: tmp, progress: cb)
        } done: { _ in
            let f = tmp.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: f.path) {
                // 不可信来源:打隔离标记后再交给系统打开,恢复 Gatekeeper 防护
                markQuarantine(f)
                NSWorkspace.shared.open(f)
            }
        }
    }

    // MARK: - 测试

    func testArchive() {
        guard let url else { return }
        perform(title: "正在测试归档…", showProgress: false) { pwd, _ in
            try ArchiveService.test(url: url, password: pwd)
        } done: { [weak self] n in
            self?.alertMessage = "测试通过:\(n) 个条目均完好。"
        }
    }

    // MARK: - 创建

    func runCreate(items: [URL], destination: URL, format: ZBFormat,
                   level: Int, password: String?) {
        perform(title: "正在压缩…", showProgress: true) { _, cb in
            try ArchiveService.create(at: destination, format: format, items: items,
                                      password: password, level: level, progress: cb)
        } done: { [weak self] _ in
            revealInFinder(destination)
            // 顺手在本窗口打开刚创建的归档
            self?.password = password
            self?.open(destination)
        }
    }

    func cancelCurrent() { currentCancelFlag?.value = true }

    // MARK: - 通用执行器(后台线程 + 密码重试循环)

    private func perform<T>(title: String, showProgress: Bool,
                            work: @escaping (String?, ZBProgress?) throws -> T,
                            done: @escaping (T) -> Void) {
        if showProgress { progress = ProgressState(title: title) }
        let pwd = password
        let flag = CancelFlag()   // 本次操作专属
        currentCancelFlag = flag

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var lastPct = -1
            var lastFile = ""
            let cb: ZBProgress = { d, t, f in
                let pct = t > 0 ? Int(d * 100 / max(t, 1)) : -1
                if pct != lastPct || f != lastFile {
                    lastPct = pct; lastFile = f
                    DispatchQueue.main.async {
                        self?.progress = ProgressState(title: title, done: d, total: t, file: f)
                    }
                }
                return !flag.value
            }
            do {
                let result = try work(pwd, cb)
                DispatchQueue.main.async {
                    self?.progress = nil
                    done(result)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.handleError(error, title: title, showProgress: showProgress,
                                      work: work, done: done)
                }
            }
        }
    }

    private func handleError<T>(_ error: Error, title: String, showProgress: Bool,
                                work: @escaping (String?, ZBProgress?) throws -> T,
                                done: @escaping (T) -> Void) {
        progress = nil
        guard let zb = error as? ZBError else {
            alertMessage = "\(error)"
            return
        }
        switch zb {
        case .passwordRequired, .wrongPassword:
            let msg: String
            if case .wrongPassword = zb { msg = "密码错误,请重新输入" }
            else { msg = "「\(url?.lastPathComponent ?? "归档")」已加密,请输入密码" }
            passwordPrompt = PasswordPrompt(message: msg) { [weak self] p in
                self?.password = p
                self?.perform(title: title, showProgress: showProgress, work: work, done: done)
            }
        case .cancelled:
            break
        default:
            alertMessage = zb.errorDescription ?? "操作失败"
        }
    }
}
