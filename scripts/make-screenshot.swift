// 独立文档工具(不属于 app):离屏渲染 ZipBox 欢迎界面为 PNG,供 README 用。
// 用法: swiftc scripts/make-screenshot.swift -o /tmp/zbshot && /tmp/zbshot docs/screenshot.png
// 不需要屏幕录制权限;界面与 Sources/ZipBox/WelcomeView.swift 保持一致(改 UI 时同步)。
import AppKit
import SwiftUI

struct Welcome: View {
    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "shippingbox")
                .font(.system(size: 64, weight: .thin))
                .foregroundStyle(.secondary)
            VStack(spacing: 6) {
                Text("把文件拖到这里").font(.title2.weight(.medium))
                Text("拖入归档即打开浏览;拖入普通文件/文件夹即新建压缩包")
                    .font(.callout).foregroundStyle(.secondary)
                Text("本应用完全离线运行,不含任何联网代码")
                    .font(.caption).foregroundStyle(.tertiary).padding(.top, 2)
            }
            HStack(spacing: 12) {
                Button("打开归档…") {}
                Button("新建归档…") {}
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8]))
                .foregroundStyle(Color.secondary.opacity(0.3))
                .padding(20)
        )
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct Chrome<C: View>: View {
    let content: C
    init(@ViewBuilder _ c: () -> C) { content = c() }
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Rectangle().fill(Color(nsColor: NSColor(white: 0.17, alpha: 1)))
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1, green: 0.37, blue: 0.35)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.24, green: 0.79, blue: 0.33)).frame(width: 12, height: 12)
                    Spacer()
                }.padding(.horizontal, 14)
                Text("ZipBox").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }.frame(height: 38)
            Divider()
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.12)))
    }
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "screenshot.png"
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.appearance = NSAppearance(named: .darkAqua)   // 深色模式,匹配真实运行外观

MainActor.assumeIsolated {
    let view = Chrome { Welcome().frame(width: 900, height: 540) }
        .frame(width: 900, height: 578)
        .environment(\.colorScheme, .dark)
    let r = ImageRenderer(content: view)
    r.scale = 2
    guard let img = r.nsImage,
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("渲染失败\n".utf8)); exit(2)
    }
    do { try png.write(to: URL(fileURLWithPath: out)); print("已写入 \(out)") }
    catch { FileHandle.standardError.write(Data("写入失败 \(error)\n".utf8)); exit(3) }
}
