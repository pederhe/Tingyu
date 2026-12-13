# 听屿 1.7

macOS 原生本地播放器。主界面为 AppKit，自定义列表按可见范围绘制。索引、网络文件读取、封面处理和解码都在后台运行。最低编译目标为 macOS 14。主力目标为 Apple 芯片 Mac，发行包同时包含 arm64 和 x86_64。

## 构建

在含双架构 macOS SDK 的 Mac 上安装 Apple Command Line Tools。克隆仓库或解压源码后，在项目根目录运行以下命令。

```bash
./build.sh
```

生成的应用位于 `build/听屿.app`。脚本对两个架构分别优化编译，合并并做本地临时签名和完整性校验。未采用 Developer ID 签名或 Apple 公证。单架构调试可用 `./build.sh debug`。

首次使用可参考[使用指南](docs/使用指南.md)。DSD 直通默认关闭。独占输出和采样率跟随可以单独使用，开启这两项时仍可能将 DSD 转为 PCM。使用 DoP 前请先调低耳放音量。

## 组成

- Source/main.swift 和 Player.swift 管理窗口、键盘、媒体键、后台检索、队列和状态。
- Browse.swift、Drawing.swift、Transport.swift、Menus.swift、Outputs.swift 实现浏览、播放控件及设备选择。
- Library.swift 使用 SQLite 保存元数据并处理 CUE、增量扫描和本地缩略图。NAS.swift 识别 storage 的顶层共享 `smb://storage.example/music`，仅在用户主动添加 NAS、重试或启用自动重连时发起挂载。识别时核对服务器和完整共享路径，同名子目录不会被当作该共享。
- Audio.c 的 PCM 路径使用 AUHAL，DoP 路径使用独占 AudioDeviceIOProc 和非混音整数格式。Audio.swift 管理播放会话、缓冲和设备恢复。Extra.swift 驱动独立的 PCM 解码进程。
- DoP.swift 读取双声道未压缩 DSF 和 DSDIFF，处理位序、分块、尾部填充和定位。直通模式只向明确选中的 USB DX5 II 输出，支持 DSD64、128、256。C 回调为每帧添加交替标记，预热和缓冲不足时使用 DSD 空闲码。直通绕过软件音量，标记和载荷依据 [DoP 1.1 标准](https://dsd-guide.com/sites/default/files/white-papers/DoP_openStandard_1v1.pdf#page=2)。
- Resources 包含封面、图标和三首合成的短样曲。运行 `swift Tools/Icon.swift input.png Resources/Mist.icns` 可重新打包「A1 雾蓝」图标。边栏使用与应用相同的图标。
- Helpers 含两个已编译的 FFmpeg 组件。ThirdParty 包含对应原版源码、许可和重建脚本。可先运行 ./ThirdParty/build-codecs.sh 重新构建，再运行 ./build.sh 重新打包。
- Albums.swift 为多碟专辑和发行版本提供展示分组、独立封面与本地覆盖设置。
- NetworkMenu.swift 和 NAS.swift 负责已授权共享的校验、可选的静默重连和按时刷新。Audio.swift 在文件读取线程测量延迟并调整目标缓冲。实时回调不访问网络。
- OutputPath.swift 根据已启动的设备会话显示实际处理过程，并为 DSD 文件提供只读预检。
- SearchIndex.swift 按不同汉字预计算简繁、拼音和首字母，并维护常见艺人别名。Smart.swift 在后台计算音质筛选及智能歌单的结果。
- ArtistIndex.swift 统一艺人标识和搜索别名。Artists.swift、ArtistView.swift 和 ArtistEdit.swift 负责艺人归组、详情导航、照片、合并与拆分。手动的专辑例外优先于署名映射和自动匹配。
- PlayCounts.swift 根据已渲染的进度统计播放次数，同一次播放跨定位、暂停和重启继续累计。
- Backup.swift 保存歌单、喜欢、历史、隐藏、专辑与艺人整理、图片和播放次数。v2 备份保留校验与回滚机制，可载入 v1 备份并保留本机艺人设置和统计。

## 验证

Tests/PlayCounts/run.sh 用模拟进度验证播放计数、暂停、定位、恢复、循环和无缝切歌。

Tests/Search/run.sh 验证艺人分组、合唱、重名拆分、简繁、全拼、首字母、中英文艺人别名、跨字段多词、子集和文件夹搜索，并报告模拟索引耗时。

`Tests/Network/run.sh` 使用模拟挂载表测试离线恢复、重试退避和同名宗卷，不会真正挂载目录。

`Tests/Albums/run.sh` 使用合成目录验证封面优先级和旧索引兼容性。

依次运行 `Tests/DoP/run.sh`、`Tests/DoPHAL/run.sh`、`Tests/DoPPlayback/run.sh` 可在离线环境验证文件解析、传输标记、异常恢复和播放会话。以上三个脚本不向音频设备发送数据。

`Tests/DoPDevice/run.sh` 默认只检查 DX5 II 的能力并生成临时静音文件。只有明确追加 `--isolated-silence` 才会启动三次短时直通测试。实测前请先关掉耳放，断开耳机与扬声器并确保 DAC 空闲。测试会短时独占设备，检查当前物理及虚拟输出格式，并验证停止后恢复的格式。通过主机检查仍需另行核实 DAC 面板。

Tests/Bench/run.sh 会在新的临时目录编译优化测试版，检查离屏界面、试听曲导入、艺人详情与合并撤销、音质筛选、收藏、智能歌单、备份还原与损坏检测、退出恢复、5 万条模拟索引的搜索及长列表滚动。需要 Python 3，界面快照和测试用索引会保留在脚本打印的位置。此测试不会播放音乐。

Tests/Bench/run.sh silent 另外以空闲的 DX5 II 和全零 FLAC 做短时 CPU 及物理内存采样。Tests/Audio/run.sh 会在空闲的 DX5 II 上短时取得独占并切换采样率，验证完成后释放。仅在愿意让测试访问这台 USB 设备时运行带设备的测试。

应用的正常设置、队列、曲库和封面位于用户的“资源库/Application Support/听屿”。测试模式只使用脚本提供的独立目录。软件不保存 NAS 密码。
