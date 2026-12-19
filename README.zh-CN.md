# 听屿 Tingyu

[English](README.md) · **简体中文**

**对音质有讲究，对配置不挑剔。**

听屿是一款轻量而专业的 macOS 原生音乐播放器。即使在配置较低的老款 Intel Mac 上，你也能流畅地浏览曲库、搜索歌曲、播放音乐。

- **轻量高效** — 采用 Swift、AppKit 和 Core Audio 原生开发，保持较低的系统资源占用。
- **专业音频** — 支持独占输出、采样率自动跟随、整数 PCM 原精度输出和 DSD 直通（DoP）。
- **专注本地** — 统一管理本机、外接硬盘和 NAS 上的音乐收藏。
- **纯粹听歌** — 无需登录，打开即听。

**macOS 14 及以上** · **Apple 芯片与 Intel** · [免费开源（MIT）](LICENSE)

![听屿正在播放内置试听曲](docs/images/now-playing.png)

[使用指南](docs/Getting-Started.zh-CN.md) · [更新记录](CHANGELOG.md) · [开发指南](docs/Development.zh-CN.md) · [隐私说明](PRIVACY.md) · [贡献指南](CONTRIBUTING.md)

## 界面语言

听屿 2.4.0 支持简体中文和英文。首次启动跟随系统的首选语言，未支持的语言默认显示英文。在「听屿 → 语言」选择「跟随系统」、English 或简体中文，重新打开应用即可切换。切换语言不会改动曲库、原始标签或播放记录。

## 可以做什么

| 场景 | 功能 |
| --- | --- |
| 浏览收藏 | 按专辑、艺人、[分类和文件夹](docs/Getting-Started.zh-CN.md#分类与文件夹)浏览，归组多碟专辑和多个发行版本，按简繁、全拼或首字母搜索 |
| [随便听听](docs/Getting-Started.zh-CN.md#随便听听) | 从全库、分类或文件夹抽取随机专辑、遗忘的唱片、未拆封专辑或单曲，随时恢复原队列 |
| 整理曲库 | 评分、收藏、封面和图册、本地资料修正、智能歌单、M3U 与 M3U8、备份与迁移 |
| 添加音乐 | 读取本地和已挂载目录，通过 SMB 连接 NAS，保留离线索引，可选空闲重连 |
| 播放与比较 | FLAC、ALAC、WAV、AIFF、MP3、AAC、APE、DSF、DFF 和 CUE 分轨，支持 ReplayGain、响度分析与等响对比 |
| 选择输出 | 内建扬声器、USB 小尾巴或台式 DAC，可选独占、采样率跟随、整数 PCM 原精度输出与 DoP |
| 查看信号路径 | 从源文件到输出设备，查看音源规格、处理方式和实际传输格式 |

首次启动使用系统默认输出。点「添加三首试听曲」即可体验 44.1、48 和 96 kHz 的合成 FLAC 样曲。按 ⌘O 选择自己的音乐目录。

**原精度输出和 DoP 会绕过听屿音量。** 开启前先摘下耳机，调低小尾巴或耳放音量。DSD 默认转为 PCM。直通需要手动选定支持 DoP 的 USB 设备，并确认对应载波可用。详见[使用指南中的设备设置与限制](docs/Getting-Started.zh-CN.md)。

## 下载与安装

打开 GitHub 仓库的 **Releases**，下载文件名以 `-macOS-universal.zip` 结尾的通用包。解压后把应用拖入「应用程序」。Apple 芯片与 Intel Mac 使用同一份安装包。每个版本都附有 SHA-256 校验文件、听屿源码和对应的 FFmpeg 源码。

**从 `听屿.app` 升级到 `Tingyu.app` 时**，请先退出听屿，将旧应用移出「应用程序」，再拖入新版。曲库、歌单和设置会保留。访达中两者都可能显示为「听屿」，请先[核对实际文件名](docs/Getting-Started.zh-CN.md#安装与升级)。

应用使用本地临时签名，未经 Apple 公证，首次打开时 macOS 可能显示验证提示。

## 从源码运行

在 Mac 上安装带 macOS SDK 的 Xcode Command Line Tools 或 Xcode。克隆仓库或解压源码，在项目根目录执行以下命令。

```bash
./build.sh release
open build/.release.noindex/Tingyu.app
```

首次构建会从 [FFmpeg 官网](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz) 下载 9.1 源码，核对 SHA-256 后编译。已有同一份源码包时可以离线构建。

```bash
FFMPEG_ARCHIVE="$HOME/Downloads/ffmpeg-9.1.tar.xz" ./build.sh release
```

本地构建目录已排除在 Spotlight 搜索之外。要在 Spotlight 中找到听屿，请先退出应用，再运行 `./build.sh install` 安装到「应用程序」。正式版沿用本机已有的曲库。只想试改代码时，可用 `./build.sh debug` 生成数据独立的调试版。

## 开发与测试

源代码按应用、音频、曲库、播放队列和界面划分，见 [Sources](Sources)。[开发指南](docs/Development.zh-CN.md) 包含目录说明、构建选项、离屏测试和分发检查。

```bash
./Scripts/test.sh
./Tests/Localization/run.sh
python3 Tests/Privacy/test.py
python3 Scripts/public_source.py
```

以上命令使用离线数据，不连接真实共享或播放音频。欢迎按[贡献指南](CONTRIBUTING.md)提交问题与改动。漏洞请按[安全报告说明](SECURITY.md)私下反馈。

## 许可

听屿的原创代码与文档采用 [MIT 许可证](LICENSE)，版权归 Tingyu contributors。应用另行调用独立的 ffmpeg 和 ffprobe 程序，它们按 LGPL 2.1 或后续版本分发。构建参数、源码校验值和分发说明见[第三方声明](ThirdParty/NOTICE.txt)与[构建脚本](ThirdParty/build-codecs.sh)。
