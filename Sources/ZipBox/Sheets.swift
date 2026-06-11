import SwiftUI
import ZipBoxCore

// MARK: - 密码输入

struct PasswordSheet: View {
    let prompt: PasswordPrompt
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var show = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(prompt.message, systemImage: "lock.fill")
                .font(.headline)
            HStack {
                Group {
                    if show {
                        TextField("密码", text: $password)
                    } else {
                        SecureField("密码", text: $password)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
                Toggle("显示", isOn: $show).toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确定", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submit() {
        guard !password.isEmpty else { return }
        dismiss()
        prompt.onSubmit(password)
    }
}

// MARK: - 进度

struct ProgressSheet: View {
    let state: ProgressState
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(state.title).font(.headline)
            if state.total > 0 {
                ProgressView(value: Double(state.done), total: Double(max(state.total, 1)))
                HStack {
                    Text(state.file.isEmpty ? " " : state.file)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Text("\(Int(Double(state.done) * 100 / Double(max(state.total, 1))))%")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                Text(state.file.isEmpty ? "处理中…" : state.file)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

// MARK: - 新建归档

struct CreateSheet: View {
    @ObservedObject var model: ArchiveModel
    let request: CreateRequest
    @Environment(\.dismiss) private var dismiss

    @State private var fileName = "归档"
    @State private var format: ZBFormat = .zip
    @State private var level = 6.0
    @State private var encrypt = false
    @State private var password = ""
    @State private var password2 = ""
    @State private var destDir: URL = FileManager.default.homeDirectoryForCurrentUser

    private var passwordsMismatch: Bool { encrypt && password != password2 }
    private var canCreate: Bool {
        !fileName.isEmpty && (!encrypt || (!password.isEmpty && password == password2))
    }
    private var levelLabel: String {
        switch Int(level) {
        case 0: return "仅存储"
        case 1...3: return "快速"
        case 4...6: return "标准"
        case 7...8: return "较高"
        default: return "最高"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建归档").font(.headline)
            Text(itemsSummary).font(.caption).foregroundStyle(.secondary)

            Form {
                TextField("文件名:", text: $fileName)
                Picker("格式:", selection: $format) {
                    ForEach(ZBFormat.allCases, id: \.self) { f in
                        Text(f.displayName).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Slider(value: $level, in: 0...9, step: 1) {
                        Text("压缩级别:")
                    }
                    Text(levelLabel).frame(width: 50, alignment: .trailing)
                        .font(.callout).foregroundStyle(.secondary)
                }
                Toggle("加密(设置密码)", isOn: $encrypt)
                    .disabled(!format.supportsEncryption)
                if encrypt && format.supportsEncryption {
                    SecureField("密码:", text: $password)
                    SecureField("确认密码:", text: $password2)
                    if passwordsMismatch && !password2.isEmpty {
                        Text("两次输入的密码不一致").font(.caption).foregroundStyle(.red)
                    }
                    if format == .sevenZ {
                        Text("7z 加密会同时隐藏文件名(由本机 7zz 完成,离线)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                LabeledContent("保存到:") {
                    HStack {
                        Text(destDir.path)
                            .lineLimit(1).truncationMode(.middle)
                            .font(.callout).foregroundStyle(.secondary)
                        Button("选择…") { pickDest() }
                    }
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear { initDefaults() }
        .onChange(of: format) { _, f in
            if !f.supportsEncryption { encrypt = false }
        }
    }

    private var itemsSummary: String {
        let names = request.items.prefix(3).map(\.lastPathComponent).joined(separator: "、")
        let more = request.items.count > 3 ? " 等 \(request.items.count) 项" : ""
        return "压缩:\(names)\(more)"
    }

    private func initDefaults() {
        if let first = request.items.first {
            destDir = first.deletingLastPathComponent()
            fileName = request.items.count == 1
                ? first.deletingPathExtension().lastPathComponent
                : "归档"
        }
    }

    private func pickDest() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = destDir
        panel.prompt = "保存到此处"
        if panel.runModal() == .OK, let u = panel.url { destDir = u }
    }

    private func create() {
        let dest = destDir.appendingPathComponent(fileName + "." + format.fileExtension)
        if FileManager.default.fileExists(atPath: dest.path) {
            let alert = NSAlert()
            alert.messageText = "「\(dest.lastPathComponent)」已存在"
            alert.informativeText = "要替换它吗?"
            alert.addButton(withTitle: "替换")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        dismiss()
        model.runCreate(items: request.items, destination: dest, format: format,
                        level: Int(level), password: encrypt ? password : nil)
    }
}
