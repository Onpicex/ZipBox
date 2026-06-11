import AppKit
import SwiftUI
import ZipBoxCore

@main
struct ZipBoxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup(id: "main", for: URL.self) { $url in
            ContentView(initialURL: url)
        }
        .defaultSize(width: 920, height: 560)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建窗口") { OpenWindowBridge.shared.openArchive?(URL(fileURLWithPath: "/dev/null")) }
                    .hidden()
                Button("打开归档…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = true
                    panel.canChooseDirectories = false
                    panel.allowsMultipleSelection = true
                    panel.message = "选择要打开的归档文件"
                    if panel.runModal() == .OK {
                        for u in panel.urls { OpenWindowBridge.shared.openArchive?(u) }
                    }
                }
                .keyboardShortcut("o")
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for u in urls { OpenWindowBridge.shared.openArchive?(u) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 清理双击预览的临时解压目录
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZipBox-preview-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(at: tmp)
    }
}

struct ContentView: View {
    let initialURL: URL?
    @StateObject private var model = ArchiveModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.url != nil {
                BrowserView(model: model)
            } else {
                WelcomeView(model: model)
            }
        }
        .onAppear {
            OpenWindowBridge.shared.openArchive = { openWindow(value: $0) }
            if let u = initialURL, u.path != "/dev/null" {
                model.open(u)
            }
        }
        .sheet(item: $model.passwordPrompt) { prompt in
            PasswordSheet(prompt: prompt)
        }
        .sheet(item: $model.createRequest) { req in
            CreateSheet(model: model, request: req)
        }
        .sheet(isPresented: Binding(get: { model.progress != nil }, set: { _ in })) {
            if let p = model.progress {
                ProgressSheet(state: p) { model.cancelCurrent() }
            }
        }
        .alert("ZipBox", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } })) {
            Button("好") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }
}
