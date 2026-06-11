import SwiftUI
import UniformTypeIdentifiers

struct WelcomeView: View {
    @ObservedObject var model: ArchiveModel
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "shippingbox")
                .font(.system(size: 64, weight: .thin))
                .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
            VStack(spacing: 6) {
                Text("把文件拖到这里")
                    .font(.title2.weight(.medium))
                Text("拖入归档即打开浏览;拖入普通文件/文件夹即新建压缩包")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("本应用完全离线运行,不含任何联网代码")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 2)
            }
            HStack(spacing: 12) {
                Button("打开归档…") { openArchivePanel() }
                Button("新建归档…") { pickItemsPanel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8]))
                .foregroundStyle(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.25))
                .padding(20)
        )
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadFileURLs(from: providers) { urls in
                handleDrop(urls)
            }
            return true
        }
    }

    private func handleDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, isArchiveFile(urls[0]) {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: urls[0].path, isDirectory: &isDir)
            if !isDir.boolValue {
                model.open(urls[0])
                return
            }
        }
        model.createRequest = CreateRequest(items: urls)
    }

    private func openArchivePanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要打开的归档文件"
        if panel.runModal() == .OK, let u = panel.url {
            model.open(u)
        }
    }

    private func pickItemsPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "选择要压缩的文件或文件夹"
        panel.prompt = "选好了"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            model.createRequest = CreateRequest(items: panel.urls)
        }
    }
}
