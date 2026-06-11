# ZipBox

本地离线归档管理器(macOS),功能对标 BetterZip 的核心三件套:**浏览、压缩/解压、加密/解密**。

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

## 构建

```bash
./scripts/build-app.sh     # 产出 ZipBox.app(含无网络门禁 + ad-hoc 签名)
./scripts/smoke.sh         # 引擎冒烟矩阵(39 项)
```

依赖:macOS 14+、Command Line Tools、`brew install libarchive sevenzip unar`。
