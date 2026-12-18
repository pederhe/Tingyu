# Privacy

[简体中文](#隐私说明)

Tingyu has no accounts, analytics or crash reporting service. The release app stores its library under `~/Library/Application Support/听屿/`. This includes file paths and tags, artwork, edits, ratings, analysis, playlists, category rules, browsing positions, history, playback progress, device identifiers, output settings and network share details. macOS stores the interface language in the app’s preferences. Select **System Default** to remove that override.

Tingyu contacts the servers you select to connect, scan, play or analyze music. Automatic reconnect and background analysis are off by default. macOS handles SMB sign-in. Tingyu does not save SMB passwords. For media keys and Now Playing, it shares track and playback information with macOS.

**Library backups are unencrypted.** They can include listening history, folder paths, category rules, artwork and edits. Playlists can contain file paths. Back up your audio files separately. Before removing local data, quit Tingyu, save anything you want to keep and move the relevant data directory aside. Debug and test builds use separate directories.

Building from source may download FFmpeg from its official site. The [build guide](README.md#build-and-run) explains how to supply a local copy. The bundled helpers are built without network protocols.

For bug reports, use the demo tracks and redact personal paths, usernames, addresses, credentials, device IDs and serial numbers. Review screenshots, logs and Git metadata manually. The [source manifest](Scripts/public-files.txt) limits exports to reviewed files, and the automatic checks catch only some types of private information.

## 隐私说明

## 播放器会保存什么

听屿无需账号。当前源码没有集成使用统计或崩溃上报服务。正式版将数据保存在本机的 `~/Library/Application Support/听屿/`。

| 用途 | 可能保存的内容 |
| --- | --- |
| 建立索引 | 音乐目录与文件路径、文件标签、专辑和艺人信息、缩略图、用户添加的图片与图册资料 |
| 恢复播放 | 播放队列、曲目进度、收听历史、播放次数、设备名称与标识、音量和输出偏好 |
| 整理收藏 | 歌单、分类规则和浏览位置、评分、喜欢、手动修正、音频分析结果与摘要 |
| 访问共享 | 所选服务器、协议、共享和挂载路径、刷新与重连选项 |

界面语言由 macOS 保存在听屿的应用偏好中，选择「跟随系统」可清除单独设置的语言。

调试版和测试版默认使用独立目录。开发时不要把测试数据目录指向真实曲库。需要移除本机资料时，请先退出听屿，备份想保留的记录，再移走对应应用的数据目录。删除前请确认其中没有自己另存的文件。

## 何时会访问其他位置

- 打开或扫描已挂载的共享、连接 SMB、播放网络文件以及分析歌曲时，Mac 会访问所选的服务器。空闲自动重连和空闲自动分析默认关闭。SMB 登录由 macOS 处理，听屿不保存登录账号和密码。
- 为支持系统媒体键与「正在播放」，应用向 macOS 提供当前曲名、艺人、专辑、时长、进度和播放状态。共享屏幕前请检查这些信息是否可见。
- 导出的播放列表可包含文件路径。曲库备份还可能含有收听记录、分类规则、目录路径、图片和资料修正，**备份没有加密**。听屿不会替你备份音乐文件本身。
- 从源码构建时，若缺少所需缓存，脚本会从 FFmpeg 官网获取源码。可以按 [README](README.zh-CN.md) 指定本地源码包。应用内的两个 FFmpeg 辅助程序编译时关闭了网络协议。

## 对外分享之前

尽量用内置试听曲复现。检查截图、终端输出和错误堆栈中是否包含用户名、主目录、真实曲目、NAS 地址、设备 UID、序列号或访问凭据。不要上传完整数据目录、播放列表、数据库、备份或私人音频。

项目用[公开文件清单](Scripts/public-files.txt)限制源码包的内容。导出工具会检查常见敏感文本并核对项目素材的校验值。它无法识别所有个人信息，也不会清理 Git 提交作者、签名或历史。提交前请按[贡献指南](CONTRIBUTING.md)人工复核。
