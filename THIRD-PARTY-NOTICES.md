# 第三方组件声明 / Third-Party Notices

ZipBox 自身的源代码以 MIT 许可证发布(见 `LICENSE`)。
发布的应用包 `ZipBox.app` 内嵌了以下第三方组件,各自遵循其原始许可证。
ZipBox 以**独立动态库 / 独立可执行文件**的形式打包它们,未修改其源码。

The ZipBox source code is released under the MIT License (see `LICENSE`).
The distributed `ZipBox.app` bundle embeds the third-party components listed
below, each under its own license. They are bundled as **unmodified, separate
dynamic libraries / standalone executables**.

---

## libarchive

- 用途:核心归档读写引擎(zip / tar / 7z 等)
- 位置:`ZipBox.app/Contents/Frameworks/libarchive.13.dylib` 及其依赖
  `liblzma`、`libzstd`、`liblz4`、`libb2`
- 许可证:BSD 2-Clause
- 主页:https://github.com/libarchive/libarchive

```
Copyright (c) 2003-2024 <libarchive contributors>
Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:
1. Redistributions of source code must retain the above copyright notice,
   this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.
THIS SOFTWARE IS PROVIDED "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES ...
```

依赖的压缩库(liblzma 公有领域/0BSD、libzstd BSD/GPLv2 双许可的 BSD 部分、
liblz4 BSD 2-Clause、libb2 公有领域/CC0)均为宽松许可,详见各自项目。

---

## 7-Zip (7zz)

- 用途:加密 7z 归档的读写(libarchive 不支持的加密场景)
- 位置:`ZipBox.app/Contents/Helpers/7zz`
- 作者:Igor Pavlov
- 许可证:GNU LGPL v2.1 及以上;部分代码 BSD 3-Clause;其中 unRAR 解码部分
  受 **unRAR license** 限制(不得用于逆向 RAR 压缩算法,ZipBox 仅用其解压能力)
- 主页:https://7-zip.org
- 源码获取:https://7-zip.org/download.html

依据 LGPL:7zz 以未修改的独立可执行文件形式分发,使用者有权获取其源码
(见上方官网),并可用兼容版本自行替换 `Contents/Helpers/7zz`。

---

## unar / lsar (The Unarchiver · XADMaster)

- 用途:加密 RAR(含文件名加密)的解压与列举
- 位置:`ZipBox.app/Contents/Helpers/unar`、`ZipBox.app/Contents/Helpers/lsar`
- 许可证:GNU LGPL v2.1
- 主页:https://theunarchiver.com/command-line
- 源码:https://github.com/MacPaw/XADMaster

依据 LGPL:unar/lsar 以未修改的独立可执行文件形式分发,使用者有权获取其源码
(见上方仓库),并可用兼容版本自行替换 `Contents/Helpers/` 下对应文件。

---

完整许可证全文请参见各项目主页。如需某组件的本地许可证副本或对应源码归档,
可在本仓库 issue 中索取。
