# 参与听屿

欢迎提交可复现的问题、文档修正和小范围的功能改进。请遵守[社区行为准则](CODE_OF_CONDUCT.md)。安全问题请按[安全报告说明](SECURITY.md)私下反馈。

## 反馈问题

先搜索现有 Issue。尽量用三首试听曲或合成文件复现，说明应用和 macOS 版本、芯片架构、操作步骤、期望和实际结果。音频问题可附加文件格式、采样率、输出模式及连接类型。请勿上传原始日志、个人音乐、备份、地址或设备标识。

## 修改代码

1. 从最新主分支创建工作分支，一次处理一个问题。较大的格式变更或音频行为调整建议先讨论。
2. 阅读[开发指南](docs/开发指南.md)，用 `./build.sh debug` 开发。沿用所在文件的风格，参考 `.editorconfig` 和 `.swift-format`，避免无关的整文件重排。
3. 使用合成数据补充回归测试。保持实时音频回调无阻塞，改变持久化数据时验证旧版本迁移与还原。
4. 同步使用指南或更新记录。PR 里写明改动原因、验证结果和未覆盖范围，明确区分模拟与实机测试。

## 检查公开内容

[公开文件清单](Scripts/public-files.txt)每行由类型、一个空格和仓库相对路径组成。新增、移动或删除文件时同步维护清单。

- 文本使用 `text`，可执行文本脚本使用 `exec`。二进制素材需要先人工核对内容、元数据、使用授权和公开范围，再用 `shasum -a 256` 的结果作为类型。
- 请逐项暂存准备提交的文件，复核差异与提交身份。提交作者和邮箱可能随历史公开，可参考 [GitHub 提交邮箱设置](https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address)。
- 不要添加用户资料、密钥、签名证书、程序包、第三方缓存或真实设备输出。请查看[隐私说明](PRIVACY.md)。

在公开源码仓库中暂存完成后运行以下检查。

```bash
git diff --cached --check
python3 Scripts/public_source.py --tracked
python3 Tests/Privacy/test.py
./Scripts/test.sh
./build.sh release
```

`--tracked` 会比对清单、工作文件与 Git 暂存区的路径、内容和执行权限。仅解压源码时请省略该选项。提交前仍需阅读差异，自动检查只能发现部分敏感信息。

提交原创代码和文档时，请确认可以按项目的 [MIT 许可证](LICENSE)提供这些内容。引入外部作品时请标明出处和相应许可。
