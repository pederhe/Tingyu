# 听屿 2.1.1

macOS 原生本地播放器。主界面为 AppKit，自定义列表按可见范围绘制。索引、网络文件读取、封面处理和解码都在后台运行。最低编译目标为 macOS 14。主力目标为 Apple 芯片 Mac，发行包同时包含 arm64 和 x86_64。

## 1.8 至 2.1.1

| 版本 | 入口 | 主要功能 |
| --- | --- | --- |
| 1.8 | 曲库 → 曲库工具 | 健康检查、批量修正、曲号、原发行年与版本年份、独立歌曲身份 |
| 1.9 | 歌曲列表、播放队列 | 多选拖动、待播顺序、随机循环、M3U 和 M3U8 |
| 2.0 | 播放 → 专业音频 | 可选整数 PCM、内存预读、ReplayGain、实时诊断 |
| 2.1 | 曲库工具、专辑和歌曲菜单 | 评分、专辑收藏、图册、指纹关联、音频分析、等响对比、进阶智能歌单 |
| 2.1.1 | 播放栏、边栏 | 点喇叭弹出竖向音量条，支持滚轮微调和静音恢复。NAS 和齿轮菜单根据屏幕空间选择展开方向 |

**原精度输出和 DoP 均会绕过听屿音量。** 开启前请摘下耳机并调低外置耳放。自动分析默认关闭，曲库修正仅在本机生效。

## 构建

在含双架构 macOS SDK 的 Mac 上安装 Apple Command Line Tools。克隆仓库或解压源码后，在项目根目录运行以下命令。

```bash
./build.sh
```

通常生成 `build/听屿.app`。脚本对两个架构分别优化编译，合并并做本地临时签名和完整性校验。未采用 Developer ID 签名或 Apple 公证。

- `./build.sh install` 将通过校验的正式版安装到 `/Applications/听屿.app`。更新时会检查应用标识、版本及运行状态，避免覆盖其他应用、降级或打断播放。
- 若本地存在 `build/.install-to-applications` 标记文件，直接运行 `./build.sh` 会更新「应用程序」里的副本，项目内只保留编译中间文件。显式运行 `./build.sh release` 或指定 `BUILD_DIR` 仍可单独生成分发副本。
- `./build.sh debug` 和 `./build.sh test` 使用独立的应用名称和标识，产物分别位于构建目录的 `.debug.noindex` 和 `.test.noindex`。离屏集成测试结束后会清理临时应用，保留截图和测试数据。

首次使用可参考[使用指南](docs/使用指南.md)。DSD 直通默认关闭。独占输出和采样率跟随可以单独使用，开启这两项时仍可能将 DSD 转为 PCM。使用 DoP 前请先调低耳放音量。

## 组成

- Source/main.swift 和 Player.swift 管理窗口、键盘、媒体键、后台检索、队列和状态。
- Browse.swift、Drawing.swift、Transport.swift、Volume.swift、Menus.swift、Outputs.swift 实现浏览、播放控件及设备选择。
- Library.swift 使用 SQLite 保存元数据并处理 CUE、增量扫描和本地缩略图。用户可以通过 SMB 地址连接 NAS，或直接选择已挂载共享中的任意文件夹。曲库按实际选择的路径扫描，支持多个服务器和共享。
- Audio.c 的 PCM 路径使用 AUHAL，DoP 路径使用独占 AudioDeviceIOProc 和非混音整数格式。Audio.swift 管理播放会话、缓冲和设备恢复。Extra.swift 驱动独立的 PCM 解码进程。
- DoP.swift 读取双声道未压缩 DSF 和 DSDIFF，处理位序、分块、尾部填充和定位。直通模式只向明确选中的 USB DX5 II 输出，支持 DSD64、128、256。C 回调为每帧添加交替标记，预热和缓冲不足时使用 DSD 空闲码。直通绕过软件音量，标记和载荷依据 [DoP 1.1 标准](https://dsd-guide.com/sites/default/files/white-papers/DoP_openStandard_1v1.pdf#page=2)。
- Resources 包含封面、图标和三首合成的短样曲。运行 `swift Tools/Icon.swift input.png Resources/Mist.icns` 可重新打包「A1 雾蓝」图标。边栏使用与应用相同的图标。
- Helpers 含两个已编译的 FFmpeg 组件。ThirdParty 包含对应原版源码、许可和重建脚本。可先运行 ./ThirdParty/build-codecs.sh 重新构建，再运行 ./build.sh 重新打包。
- Albums.swift 为多碟专辑和发行版本提供展示分组、独立封面与本地覆盖设置。
- NetworkMenu.swift 和 NAS.swift 按协议、服务器、完整共享路径和挂载位置核对来源，支持 SMB 静默重连。已挂载的 NFS、WebDAV 和 AFP 共享由系统负责连接。Audio.swift 在文件读取线程测量延迟并调整目标缓冲。实时回调不访问网络。
- OutputPath.swift 根据已启动的设备会话显示实际处理过程，并为 DSD 文件提供只读预检。
- SearchIndex.swift 按不同汉字预计算简繁、拼音和首字母，并维护常见艺人别名。Smart.swift 在后台计算音质筛选及智能歌单的结果。
- ArtistIndex.swift 统一艺人标识和搜索别名。Artists.swift、ArtistView.swift 和 ArtistEdit.swift 负责艺人归组、详情导航、照片、合并与拆分。手动的专辑例外优先于署名映射和自动匹配。
- PlayCounts.swift 根据已渲染的进度统计播放次数，同一次播放跨定位、暂停和重启继续累计。
- Collection.swift、LibraryTools.swift、Relink.swift 和 RecordStore.swift 分别管理本地修正、检查清单、迁移和独立存储。播放进度的常规写入复用已保存的身份与分析快照。
- Queue.swift 用队列位置区分重复条目，并处理拖动排序及播放列表交换。ProAudio.swift 管理原精度、预读、响度和诊断。
- Analysis.swift 在空闲时分块计算文件与音频摘要。Meter.c 参考 [ITU-R BS.1770-5](https://www.itu.int/dms_pubrec/itu-r/rec/bs/R-REC-BS.1770-5-202311-I%21%21PDF-E.pdf#page=8) 使用双声道 K 加权、400 毫秒区块和门限，按 0.1 LU 分箱。真峰值采用四倍插值估算。所有数值供版本比较参考。
- Backup.swift 的 v3 备份包含歌单、喜欢、历史、隐藏、专辑与艺人整理、图片、播放次数、曲库修正、评分、唱片资料和分析结果。保留校验和回滚，可读取 v1 和 v2。

## 验证

\`Tests/Precision/run.sh\` 生成合成音频，逐样本检查整数 WAV、FLAC、ALAC 和定位。运行 \`TINGYU_STRESS_HOURS=24 Tests/DoPHAL/run.sh\` 可在模拟设备上加速校验相当于 24 小时的整数样本流。两项均不打开实际音频设备。

Tests/PlayCounts/run.sh 用模拟进度验证播放计数、暂停、定位、恢复、循环和无缝切歌。

Tests/Search/run.sh 验证艺人分组、合唱、重名拆分、简繁、全拼、首字母、中英文艺人别名、跨字段多词、子集和文件夹搜索，并报告模拟索引耗时。

`Tests/Network/run.sh` 使用模拟挂载表测试地址解析、多共享、子目录、旧配置迁移、离线恢复、重试退避和同名宗卷，不会真正挂载目录。

`Tests/Albums/run.sh` 使用合成目录验证封面优先级和旧索引兼容性。

依次运行 `Tests/DoP/run.sh`、`Tests/DoPHAL/run.sh`、`Tests/DoPPlayback/run.sh` 可在离线环境验证文件解析、传输标记、异常恢复和播放会话。以上三个脚本不向音频设备发送数据。

`Tests/DoPDevice/run.sh` 默认只检查 DX5 II 的能力并生成临时静音文件。只有明确追加 `--isolated-silence` 才会启动三次短时直通测试。实测前请先关掉耳放，断开耳机与扬声器并确保 DAC 空闲。测试会短时独占设备，检查当前物理及虚拟输出格式，并验证停止后恢复的格式。通过主机检查仍需另行核实 DAC 面板。

Tests/Bench/run.sh 会在新的临时目录编译优化测试版，检查离屏界面、试听曲导入、艺人详情与合并撤销、音质筛选、收藏、智能歌单、备份还原与损坏检测、退出恢复、5 万条模拟索引的搜索及长列表滚动。需要 Python 3，界面快照和测试用索引会保留在脚本打印的位置。此测试不会播放音乐。

Tests/Bench/run.sh silent 另外以空闲的 DX5 II 和全零 FLAC 做短时 CPU 及物理内存采样。Tests/Audio/run.sh 会在空闲的 DX5 II 上短时取得独占并切换采样率，验证完成后释放。仅在愿意让测试访问这台 USB 设备时运行带设备的测试。

应用的正常设置、队列、曲库和封面位于用户的“资源库/Application Support/听屿”。测试模式只使用脚本提供的独立目录。软件不保存 NAS 账号或密码。
