# ZipBox

本地离线归档管理器(macOS),功能对标 BetterZip 的核心三件套:**浏览、压缩/解压、加密/解密**。

> 仅支持 Apple Silicon(M 系)Mac,macOS 14+。

![ZipBox 界面](docs/screenshot.png)

## 下载安装

到 [Releases](../../releases) 下载最新的 `ZipBox.app.zip`,解压后把 `ZipBox.app` 拖进
「应用程序」或放桌面即可。app 自包含,**无需安装 Homebrew 或任何依赖**。

首次打开会被 macOS Gatekeeper 拦(应用未做苹果公证):**右键 app → 打开**,
或到「系统设置 → 隐私与安全性」点「仍要打开」,之后正常双击。

## 硬性安全承诺:零联网

- 全部代码不含任何网络 API;构建脚本内置「无网络门禁」(`scripts/check-no-network.sh`),
  扫描二进制符号表,出现任何网络调用(URLSession/socket/connect 等)构建直接失败
- 无更新检查、无统计上报;密码只存内存,退出即失,不写盘不进钥匙串
- 随时可自行验证:app 运行中执行 `lsof -i -a -p $(pgrep -x ZipBox)`,应无任何输出

## 功能

| 能力 | 格式 |
|---|---|
| 浏览(不解压看内容、进出子目录、搜索、排序) | zip / 7z / rar / tar 系 / iso / cab 等 libarchive 全家 |
| 解压(整包 / 选中项,双击文件直接预览) | 同上 |
| 创建 | zip / 7z / tar.gz / tar.xz / tar.zst / tar |
| 加密创建 | zip(AES-256)、7z(连文件名一起加密) |
| 解密 | 加密 zip / 加密 7z / 加密 rar(含文件名加密) |
| 中文文件名 | GBK/CP437 乱码自动修复 |
| 完整性测试 | 工具栏「测试」 |
| 安全 | zip-slip 路径穿越防护 |

rar 为只读(专有格式无法创建)。

## 架构

- `Sources/ZipBoxCore` —— 引擎:libarchive(Homebrew)Swift 封装 + 外挂路由
  - 加密 7z 读写 → `7zz`(brew install sevenzip)
  - 加密 rar 解压 → `unar`/`lsar`(brew install unar)
  - 两个外挂同样是纯本地命令行工具
- `Sources/ZipBox` —— SwiftUI 界面
- `Sources/zbcli` —— 引擎命令行测试工具(list/extract/create/test)

## 自包含分发

构建产物 ZipBox.app **内嵌全部运行时**(libarchive 系 5 个 dylib 进 `Contents/Frameworks`,
7zz/unar/lsar 进 `Contents/Helpers`),目标机器**不需要 Homebrew、不需要装任何东西**。
构建脚本自检:bundle 内出现任何 `/opt/homebrew` 残留引用即失败;内嵌二进制逐个过无网络门禁。
已用 sandbox-exec 屏蔽 /opt/homebrew 实测:app 正常启动、引擎正常工作。

发给朋友时注意:
- 仅支持 Apple Silicon(M 系芯片)Mac,macOS 14+
- app 是 ad-hoc 签名(没花 99 美元/年买 Apple 开发者证书做公证),对方首次打开会被
  Gatekeeper 拦:**右键 app → 打开**,或到「系统设置 → 隐私与安全性」点「仍要打开」
- 7-Zip(LGPL)与 The Unarchiver/unar(LGPL)以独立可执行文件形式内嵌,符合其开源许可

## 构建(开发机)

```bash
./scripts/build-app.sh     # 产出自包含 ZipBox.app(门禁 + 内嵌 + 签名)
./scripts/smoke.sh         # 引擎冒烟矩阵(39 项)
```

开发依赖:macOS 14+、Command Line Tools、`brew install libarchive sevenzip unar`(仅构建机需要)。

## 许可证

ZipBox 自身源代码:**MIT**(见 `LICENSE`)。

发布的 `ZipBox.app` 内嵌的第三方组件(libarchive / 7-Zip / The Unarchiver)
各自遵循其原始许可证(BSD / LGPL),署名与义务见 `THIRD-PARTY-NOTICES.md`。
