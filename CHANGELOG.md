# Changelog · 更新记录

## 3.1.0 — AI Recommendations and Open MCP

- Tingyu is now PhonoCove (留声湾). The repository is `pederhe/phonocove`. Existing libraries, playlists and backups remain usable.
- **AI recommendations**. Pick albums and tracks with Codex, Antigravity (agy) or Claude Code. Generate a batch in the background and switch between cached picks without another AI call. Save personal stations and optionally record listening history.
- **Open MCP tools**. Give a trusted client temporary read access or let it propose metadata corrections, artist merges, edition groups and multi-disc sets for review.
- **Curation Center**. Check new or changed editions, preview local title cleanup, protect fields and undo the last batch. Only your approval applies corrections in PhonoCove. Original files stay intact.
- Select and copy album titles and details from the album page.

AI and MCP are off by default. External clients may transmit metadata and use your plan allowance. See [For You](https://github.com/pederhe/phonocove/blob/main/docs/Getting-Started.md#listening-journal-and-for-you), [Curation Center](https://github.com/pederhe/phonocove/blob/main/docs/Curation.md) and [privacy](https://github.com/pederhe/phonocove/blob/main/PRIVACY.md).

### 简体中文

- 听屿更名为留声湾（PhonoCove），仓库改为 `pederhe/phonocove`。保留已有曲库、歌单和备份兼容性。
- **AI 推荐**。使用已登录的 Codex、Antigravity（agy）或 Claude Code 在后台选曲，切换缓存推荐无需再次调用 AI。支持私人电台和可选的收听记录。
- **开放 MCP 接口**。临时授权你信任的客户端只读查询曲库，或允许它提交资料修正、艺人合并、版本归组和多碟整理建议。
- **整理中心**。按版本检查新增或变动的专辑资料，预览标题清理，锁定字段或整批撤销。修改由你确认后在留声湾中生效，原始文件保持不变。
- 支持在专辑详情页选中并复制标题和专辑信息。

AI 和 MCP 默认关闭。外部工具可能将资料发送给服务商并消耗额度。详见[为你推荐](https://github.com/pederhe/phonocove/blob/main/docs/Getting-Started.zh-CN.md#收听记录与为你推荐)、[整理中心](https://github.com/pederhe/phonocove/blob/main/docs/Curation.zh-CN.md)和[隐私说明](https://github.com/pederhe/phonocove/blob/main/PRIVACY.md#隐私说明)。

## 2.4.0 — Surprise Me

- Start an album or a song from your library, category or folder. Rediscover older plays and try unplayed albums. Skip offline sources and return to your previous queue and position.

### 简体中文

- 新增「随便听听」，支持随机专辑、遗忘的唱片、未拆封和单曲漫游。可以从全库、分类或文件夹中抽取，跳过离线来源，并随时恢复原队列与进度。

## 2.3.0 — Library Categories and Folder Browsing

- Browse cover grids by folder, genre, decade, region, language, composer or tags. Pin folders and save categories that combine paths and metadata across sources. Search, filter and play music within each category.
- The app now uses the filename `Tingyu.app` in every language. The display name remains “Tingyu” in English and “听屿” in Simplified Chinese.
- `./build.sh install` upgrades an existing `听屿.app` in place. For a [manual update](docs/Getting-Started.md#install-or-update), quit Tingyu and move the old app out of Applications first. Your library and settings stay in place.

### 简体中文

- 新增「分类」，按文件夹、流派、发行年代、地区、语言、作曲或个人标签浏览封面。在文件夹中可切换专辑、艺人、歌曲和子目录。支持固定目录、跨来源自定义分类，以及分类内搜索、筛选和连续播放。
- 应用文件名统一为 `Tingyu.app`，简体中文仍显示「听屿」，英文显示「Tingyu」。
- `./build.sh install` 会自动升级旧版 `听屿.app`。[手动升级](docs/Getting-Started.zh-CN.md#安装与升级)时请先退出听屿并将旧应用移出「应用程序」。曲库和设置会保留。

## 2.2.1 — Bit-Perfect Status and Live Output Formats

- The Bit-Perfect row in Audio Output now distinguishes “Verified on this Mac”, “Original sample rate” and “Audio processed”. It explains when resampling, gain adjustments or DSD conversion affect playback. Verification covers the signal path on your Mac.
- Open **Playback → Playback Diagnostics** to compare the Core Audio virtual format with the device’s physical format. Both show sample rate, bit depth, sample type and channel count when available.
- Improved offline playback tests for network interruptions and delayed callbacks. Failures now include the test case, source line and simulated device state.

### 简体中文

- 「音频输出」的 Bit-Perfect 一栏现在区分「主机端已校验」「原始采样率输出」和「音频已处理」，并说明重采样、增益调整或 DSD 转 PCM 等处理原因。校验范围仅限 Mac 端的信号路径。
- 打开「播放 → 实时播放诊断」，可对照 Core Audio 的虚拟格式与设备的物理格式，查看采样率、位深、整数或浮点类型及声道数。驱动未提供的格式会标为「未获取」。
- 改进断网重试和异步回调的离线播放测试。测试失败时会记录用例、源码行号和模拟设备状态。

## 2.2.0 — English Language Support

- Choose English or Simplified Chinese in the app menu. Unsupported languages default to English.
- Added an English home page, quick start, developer guide and translation guide. The Chinese README and user guide are still available.
- Adjusted the playback bar, signal path, sorting controls and editors to accommodate longer labels.
- New libraries start on the system audio output. Existing device preferences are preserved. Debug and test builds have separate data directories.
- Added verified FFmpeg builds, off-screen tests, offline checks, a source manifest and contribution templates.

### 简体中文

- 新增英文界面，支持跟随系统或在应用菜单中选择简体中文和英文。未支持的语言使用英文。
- 英文 README 作为项目首页，保留中文版和中文使用指南，新增英文快速入门。
- 调整播放栏、信号路径、排序、资料编辑和智能歌单窗口，适应不同长度的文案。
- 首次启动使用系统默认输出，保留已有配置中的设备选择。调试版与测试版默认使用各自的数据目录。
- 分离播放器、离屏测试和构建产物。构建时从校验过的 FFmpeg 源码生成两个辅助程序。
- 增加离线测试入口、公开文件清单、源码导出检查及 GitHub 协作模板。

## 2.1.2

- DSD 直通支持按所选 USB 设备的输出能力检查 DoP，移除 DX5 II 型号限制。
- 在歌曲菜单中预检 DSD64、DSD128 和 DSD256 的载波要求。开启直通后遇到不支持的格式会停止并提示。
- 补充模拟 USB 设备的播放与拒绝路径测试。

## 2.1.1

- 点击喇叭弹出竖向音量条，支持滚轮微调和静音恢复。
- NAS 和设置菜单会根据屏幕可用空间选择展开方向。

## 2.1

增加评分、专辑收藏、图册、指纹关联、音频分析、等响对比和进阶智能歌单。

## 2.0

增加整数 PCM 原精度输出、内存预读、ReplayGain 和实时诊断。

## 1.9

增加多选拖动、待播顺序、随机循环及 M3U 和 M3U8 播放列表。

## 1.8

增加曲库健康检查、批量修正、曲号和年份整理及独立歌曲身份记录。
