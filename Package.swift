// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ZipBox",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "CArchive"),
        // 引擎:libarchive 封装 + 7zz/unar 外挂路由(零联网)
        .target(
            name: "ZipBoxCore",
            dependencies: ["CArchive"],
            linkerSettings: [
                .unsafeFlags(["-L/opt/homebrew/opt/libarchive/lib"])
            ]
        ),
        // GUI app
        .executableTarget(name: "ZipBox", dependencies: ["ZipBoxCore"]),
        // 命令行冒烟测试工具
        .executableTarget(name: "zbcli", dependencies: ["ZipBoxCore"]),
    ]
)
