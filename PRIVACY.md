# Privacy

[简体中文](#隐私说明)

PhonoCove has no accounts, analytics or crash reporting service. By default, it stores library data on this Mac in `~/Library/Application Support/留声湾/`. If this folder is absent after an upgrade, the player uses your existing library in its original location. Stored data includes file paths and tags, artwork, edits, ratings, analysis, playlists, category rules, browsing positions, history, playback progress, device identifiers, output settings and network share details. macOS stores the interface language in the app’s preferences. Select **System Default** to remove that override.

PhonoCove contacts the servers you select to connect, scan, play or analyze music. Automatic reconnect and background analysis are off by default. macOS handles SMB sign-in. PhonoCove does not save SMB passwords. For media keys and Now Playing, it shares track and playback information with macOS.

**Library backups are unencrypted.** They can include listening history, folder paths, category rules, artwork and edits. Playlists can contain file paths. Back up your audio files separately. Before removing local data, quit PhonoCove, save anything you want to keep and move the relevant data directory aside. Debug and test builds use separate directories.

Building from source may download FFmpeg from its official site. The [build guide](README.md#build-and-run) explains how to supply a local copy. The bundled helpers are built without network protocols.

For bug reports, use the demo tracks and redact personal paths, usernames, addresses, credentials, device IDs and serial numbers. Review screenshots, logs and Git metadata manually. The [source manifest](Scripts/public-files.txt) limits exports to reviewed files, and the automatic checks catch only some types of private information.

### Optional listening history, AI and MCP

- **Listening Journal** is off by default. When enabled, the local file `Listening.sqlite` keeps up to 32,768 play summaries with a recording UUID when available, timestamps, playback source, seconds played, seek and pause counts, and how playback ended. The journal skips A/B comparisons and is separate from ordinary recent items and play counts. Clearing it discards pending entries. A crash or a busy disk can lose recent optional entries.
- **For You** starts with no provider selected. It uses an installed CLI with its own login, service policy and usage charges. Manual requests show a preview. If you opt into automatic updates, the selected CLI can receive the same kinds of data without another preview, at most once per 24 hours. Artist, album and genre labels, plays, likes, ratings, listening summaries, inferred preferences and any notes you enter may reach the service. Do not put sensitive information in notes or requests. The app does not send audio, images, folder paths or hardware IDs as input fields. Third-party tools can keep their own logs and history.
- **Local recommendation storage** includes identifiers that can contain paths, station prompts, reasons, inferred preferences and your corrections. The journal and recommendation cache are unencrypted, stay outside normal library backups and can be removed independently. Deleting local entries cannot erase copies held by another service.
- **MCP** sharing is separately opt-in for one session. The copied configuration includes the executable location and temporary local access information. Paste it only into a trusted local client. While active, a client with this configuration can read paginated library metadata, existing audio metrics and inferred artist and genre preferences. The client may transmit results elsewhere. Stop sharing in For You or quit to revoke the configuration.

- **Curation Center** has its own temporary MCP session. Either scope can read permitted edition and track tags, artist names, issues and curation rules, including your extra instruction. Proposal scope adds pending values and submission for local review. No tool applies changes or writes files. Closing the window, stopping sharing or changing rules revokes this grant. Only give the configuration to a trusted client. Its use of AI and external sources can send data to other services, even if source links are disabled in PhonoCove.
- **Curation storage** includes local rules and locks in settings, edition fingerprints and issue codes in `CurationAudit.json`, and a local undo file for the latest approved batch. The undo file may contain paths, local corrections, explanations, links and grouping rules. These files are unencrypted. Pending proposals stay in memory. Approved corrections enter normal library backups. PhonoCove does not retrieve external URLs.

## 隐私说明

## 播放器会保存什么

留声湾无需账号。当前源码没有集成使用统计或崩溃上报服务。曲库数据默认保存在本机的 `~/Library/Application Support/留声湾/`。升级时，如果默认目录尚不存在，留声湾会沿用已有的曲库目录。

| 用途 | 可能保存的内容 |
| --- | --- |
| 建立索引 | 音乐目录与文件路径、文件标签、专辑和艺人信息、缩略图、用户添加的图片与图册资料 |
| 恢复播放 | 播放队列、曲目进度、收听历史、播放次数、设备名称与标识、音量和输出偏好 |
| 整理收藏 | 歌单、分类规则和浏览位置、评分、喜欢、手动修正、音频分析结果与摘要 |
| 访问共享 | 所选服务器、协议、共享和挂载路径、刷新与重连选项 |

界面语言由 macOS 保存在留声湾的应用偏好中，选择「跟随系统」可清除单独设置的语言。

调试版和测试版默认使用独立目录。开发时不要把测试数据目录指向真实曲库。需要移除本机资料时，请先退出留声湾，备份想保留的记录，再移走对应应用的数据目录。删除前请确认其中没有自己另存的文件。

## 何时会访问其他位置

- 打开或扫描已挂载的共享、连接 SMB、播放网络文件以及分析歌曲时，Mac 会访问所选的服务器。空闲自动重连和空闲自动分析默认关闭。SMB 登录由 macOS 处理，留声湾不保存登录账号和密码。
- 为支持系统媒体键与「正在播放」，应用向 macOS 提供当前曲名、艺人、专辑、时长、进度和播放状态。共享屏幕前请检查这些信息是否可见。
- 导出的播放列表可包含文件路径。曲库备份还可能含有收听记录、分类规则、目录路径、图片和资料修正，**备份没有加密**。留声湾不会替你备份音乐文件本身。
- 从源码构建时，若缺少所需缓存，脚本会从 FFmpeg 官网获取源码。可以按 [README](README.zh-CN.md) 指定本地源码包。应用内的两个 FFmpeg 辅助程序编译时关闭了网络协议。

## 可选功能与本机数据

### 可选的收听记录、AI 与 MCP

收听详情和推荐缓存不加密，不进入常规曲库备份。

- 「收听记录」默认关闭。开启后，`Listening.sqlite` 在本机保留最近 32,768 次播放的曲目标识（如有）、开始时间、来源、实际时长、定位与暂停次数及结束原因，跳过 A/B 对比。关闭详情不影响原有最近播放和播放计数。清除操作也会丢弃待写记录。异常退出或磁盘繁忙时可能丢失最近记录。
- 「为你推荐」默认不选择 AI 服务。手动生成前可预览请求。单独开启自动更新后，每 24 小时最多自动请求一次，不再逐次预览。官方 CLI 使用自己的登录状态和计费规则，可能将作品、艺人、流派、收藏、评分、播放摘要、推断的偏好和你填写的要求发送给服务商。请勿在要求中输入隐私信息。留声湾不会将音频、图片、目录路径或硬件标识作为请求字段。第三方工具可保留自己的日志与会话。
- `Recommendations.json` 在本机保存推荐理由、电台要求、偏好、用户修正和可能含路径的曲目标识。清除本机数据无法删除服务商可能保留的副本。
- MCP 共享需在每次启动后单独授权。复制的配置含程序位置和临时访问凭据，仅粘贴给信任的本机客户端。持有配置的本机程序可以分页查询曲库元数据、现有音频测量、推断的艺人及流派偏好。客户端可能将结果发给其他服务。在「为你推荐」中停止共享或退出应用即可撤销。
- 「整理中心」单独授权临时 MCP 会话。两种权限都可查询开放的版本和曲目标签、艺人、问题及整理规则（含补充要求）。提案权限还可查看待审核的建议值并提交建议。工具不能应用更改或写文件。停止共享、更改规则、关闭窗口均会撤销授权。第三方客户端使用 AI 和外部资料时可能把信息传给服务商。留声湾的来源开关不会限制客户端本身的联网能力。
- 整理规则和字段锁随设置保存在本机。`CurationAudit.json` 保存版本指纹和问题类型。最近一批获准修改的撤销文件可能包含本机路径、修正内容、理由、链接及归组规则。这些文件不加密。待审核建议只存在内存中，已应用的资料修正纳入普通曲库备份。留声湾不会自行访问外部来源链接。

## 对外分享之前

尽量用内置试听曲复现。检查截图、终端输出和错误堆栈中是否包含用户名、主目录、真实曲目、NAS 地址、设备 UID、序列号或访问凭据。不要上传完整数据目录、播放列表、数据库、备份或私人音频。

项目用[公开文件清单](Scripts/public-files.txt)限制源码包的内容。导出工具会检查常见敏感文本并核对项目素材的校验值。它无法识别所有个人信息，也不会清理 Git 提交作者、签名或历史。提交前请按[贡献指南](CONTRIBUTING.md)人工复核。
